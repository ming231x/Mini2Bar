// Execute the production Control and Rules code with a simulated clock, focus,
// serial port, input method, and output devices. No system key or device API.
import AppKit
var elapsed=0.0
var events=[String]()
var keys=[Action]()
func logEvent(_ kind:String,_ info:[String:Any]=[:]){events.append(kind)}
func authorized()->Bool{true}
var virtualID:UInt32=1
func CheckVirtual()->UInt32{virtualID}
func LabStart(_ device:UInt32)->Int{1}
func LabStop(){}
func LabSnapshot()->(ok:Int,invalid:Int,submitErrors:Int){(55,0,0)}
enum Consumer {case idle,weType,other}
enum HAL {static var reader=Consumer.idle;static func consumer(_ d:UInt32)->Consumer{reader}}
class Route {init?(){};var ok=true;func state()->[String:String]{["in.runningSomewhere":"0"]}}
class OutputLease {
    var changed=false
    var switched=false
    func targetsDJI(_ r:Route)->Bool{!changed || switched}
    func acquire(_ r:Route)->Bool{changed=true;return true}
    func restore(){changed=false}
}
class Serial {
    var statusSink:((UInt8,Double)->Void)?,faults=0
    var onReady:()->Void, onEnd:(String)->Void
    init(_ r:Route,ready:@escaping()->Void,end:@escaping(String)->Void){onReady=ready;onEnd=end}
    func start(){onReady()}
    func stop(_ why:String){onEnd(why)}
    func tick(){}
}
class Indicator {
    var flip:(()->Void)?,resume:(()->Void)?,opened:(()->Void)?,retry:(()->Void)?
    var tracking=false
    func update(paused:Bool,locked:Bool,leased:Bool){}
    func status(_ a:String,_ b:String,_ c:String,flash:Double,color:NSColor){}
}
enum Action{case start,stop,confirm}
class Target {
    static var chat=false
    let manualOnly=Target.chat
    static var created=0
    var revision=0,valid=true
    let original=TextState(value:"",caret:0,selection:0,marked:false)
    init?(benchOnly:Bool){Self.created+=1}
    func matches()->Bool{valid}
    func snapshot()->TextState?{TextState(value:"x",caret:1,selection:0,marked:false)}
    func press(_ a:Action,expected:TextState?=nil,expires:Double)->Bool{
        guard valid,elapsed<=expires else{return false}
        keys.append(a);return true
    }
}
func check(_ test:Bool,_ title:String){precondition(test,title);print("PASS",title)}
let ctl=Control()
func tick(_ t:Double) {
    // Reproduce the periodic low status reports between the three rising edges.
    while elapsed+0.15<t {elapsed+=0.15;ctl.report(0,elapsed)}
    elapsed=t
    ctl.report(0,t);ctl.tick()
}
func hit(_ t:Double) {
    tick(t-0.05)
    elapsed=t;ctl.report(1,t)
}
func capture(_ t:Double){
    hit(t)
    HAL.reader = .weType
    tick(t+0.2);tick(t+0.61)
    check(ctl.phase == .recording && ctl.pcm,"only deliver while listening")
}
func ready(_ t:Double){
    capture(t)
    hit(t+1.2)
    HAL.reader = .idle
    tick(t+1.41);tick(t+3.1);tick(t+4.28)
    check(!ctl.pcm && ctl.phase == .ready && ctl.visibleAt.isFinite,"stable text and stopped input")
}
tick(0);tick(5)
ready(7)
ctl.activeTarget!.valid=false
tick(11.5)
check(ctl.phase == .idle && ctl.latch.locked,"focus change locks the controller")
// Synthetic retry pulses exercise the actual controller without a device trace.
let stamps=[2500,7000,10300]
check(stamps.count==3,"three retry pulses after focus loss")
for offset in stamps {hit(11.5+Double(offset)/1000)}
check(keys == [.start,.stop] && Target.created==1 && events.filter{$0=="blocked_locked"}.count==3,"three retries, zero rebinds, zero keys")
ctl.display.flip?()
check(ctl.paused && !ctl.lease.changed,"pause releases simulated output lease")
ctl.display.flip?()
tick(23);tick(28);hit(30)
check(ctl.latch.locked && Target.created==1 && keys.count==2,"pause, resume and reconnect preserve lock")
HAL.reader = .weType;ctl.display.resume?()
check(ctl.latch.locked,"manual recovery denied while voice input is running")
HAL.reader = .idle;ctl.display.resume?()
check(!ctl.latch.locked,"explicit recovery")
ready(33);hit(37.7);hit(38.9)
check(keys == [.start,.stop,.start,.stop,.confirm],"one Return, no duplicate or immediate restart")
ready(42);ctl.activeTarget!.revision+=1;hit(47)
check(ctl.latch.locked && keys.last == .stop,"changed text blocks Return")
ctl.display.resume?()
capture(49);ctl.activeTarget!.valid=false;tick(49.8)
check(!ctl.pcm && ctl.latch.locked && keys.last == .start,"focus loss during speech stops audio, no stop key into new field")
HAL.reader = .idle;ctl.display.resume?()
ready(52);ctl.serial!.faults+=1;hit(57)
check(ctl.latch.locked && keys.last == .stop,"serial error blocks Return")
ctl.display.resume?()
ready(59);ctl.display.opened?();hit(65)
check(ctl.latch.locked && keys.last == .stop,"opening menu cancels and rejects another press")
ctl.display.resume?();capture(67);hit(68.2);HAL.reader = .idle;hit(69.5)
check(ctl.latch.locked && keys.last == .stop,"premature press fails closed")
check(keys.filter{$0 == .confirm}.count==1,"only the uninterrupted confirmed session generated a simulated Return")
ctl.display.resume?(); Target.chat=true;capture(72)
hit(73.2);HAL.reader = .idle;tick(73.42);tick(73.89)
check(ctl.phase == .idle && ctl.confirm==nil && events.contains("manual_finish"),"two presses finish without arming Return")
hit(75)
check(ctl.phase == .idle && keys.last == .stop && keys.filter{$0 == .confirm}.count==1,"extra press in WeChat cooldown never sends")
capture(78);ctl.activeTarget!.valid=false;tick(78.8)
check(!ctl.pcm && ctl.latch.locked && keys.last == .start,"interrupted manual session drops audio without a keystroke")


// The original controller cached the HAL ID and could send Fn+Space after
// the matching device disappeared. Change IDs without a Bluetooth disconnect.
HAL.reader = .idle;ctl.display.resume?();Target.chat=false
tick(82)
let keysBeforeReload=keys.count
virtualID=2
hit(82.2)
check(ctl.phase == .idle && keys.count==keysBeforeReload,"a changed virtual device blocks the start key")
tick(83.3)
check(!ctl.connected && !ctl.lease.changed,"driver replacement releases the link and audio routes")
tick(90);tick(96)
check(ctl.connected && ctl.virtual==2,"reconnect picks up the new device")
ready(98)
virtualID=3
hit(102.7)
check(ctl.latch.locked && keys.last == .stop,"an obsolete device cannot authorize Return")
tick(103.6);tick(110);tick(116)
ctl.display.resume?()
ready(119);hit(123.8)
let afterSend=keys.count
ctl.serial!.onReady()
hit(125.1)
check(keys.count==afterSend && ctl.phase == .idle,"ready callback never shortens post-Return protection")
ctl.lease.switched=true
hit(127)
check(keys.count==afterSend && ctl.paused,"manual switch to DJI output pauses before another start")
