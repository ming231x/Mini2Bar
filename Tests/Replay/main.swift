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
enum Consumer {case idle,weType,other,unknown}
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
    var tracking=false, text="", detail="", flash=0.0, flashes=[String]()
    func update(paused:Bool,locked:Bool,leased:Bool){}
    func status(_ a:String,_ b:String,_ c:String,flash:Double,color:NSColor){
        text=a;detail=b;self.flash=flash
        if flash != 0 {flashes.append(a)}
    }
}
enum Action{case start,stop,confirm}
class Target {
    static var leftClicks:UInt32=1
    static var chat=false
    private static var composerClick=ComposerClick()
    private static var clickedAt = -Double.infinity
    static func clickComposer(){
        leftClicks+=1
        clickedAt=elapsed
    }
    let manualOnly=Target.chat
    static var created=0
    var revision=0,valid=true
    let original=TextState(value:"",caret:0,selection:0,marked:false)
    init?(benchOnly:Bool){
        // Exercise the production one-click-per-session guard with synthetic
        // window coordinates. No message contents or delivery state are used.
        if manualOnly {
            guard Self.composerClick.claim(serial:Self.leftClicks,age:elapsed-Self.clickedAt,
                window:CGRect(x:0,y:0,width:960,height:720),pointer:CGPoint(x:700,y:630)) else{return nil}
        }
        Self.created+=1
    }
    func matches()->Bool{valid}
    func snapshot()->TextState?{TextState(value:"x",caret:1,selection:0,marked:false)}
    func press(_ a:Action,expected:TextState?=nil,expires:Double)->Bool{
        guard valid,elapsed<=expires else{return false}
        keys.append(a);return true
    }
}
func check(_ test:Bool,_ title:String){print(test ? "PASS":"FAIL",title);fflush(stdout);precondition(test,title)}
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
let beforeFirstHUD=ctl.display.flashes.count
hit(7)
check(ctl.phase == .opening && !ctl.pcm && ctl.display.text=="正在准备" && ctl.display.flash==0,"silent preparation does not claim that audio is live")
HAL.reader = .weType;tick(7.2);tick(7.61)
check(ctl.phase == .recording && ctl.pcm && ctl.display.text=="收音中" && ctl.display.flash==0,"normal listening status is menu-only once audio starts")
check(ctl.display.flashes.count==beforeFirstHUD,"no transient popup on first press")
hit(8.2);HAL.reader = .idle
tick(8.41);tick(10.1);tick(11.28)
check(!ctl.pcm && ctl.phase == .ready && ctl.visibleAt.isFinite,"review is ready without a popup")
ctl.activeTarget!.valid=false
tick(11.5)
check(ctl.phase == .idle && ctl.latch.locked,"focus change locks the controller")
check(ctl.display.text=="待恢复" && ctl.display.flash>0 && ctl.display.detail.contains("焦点变化"),"the interrupted session identifies the cause")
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
check(!ctl.display.detail.contains("焦点变化") && ctl.display.flash==0,"recovery clears the reason without a popup")
let beforeNormalHUD=ctl.display.flashes.count
ready(33)
check(ctl.display.text=="确认文字" && ctl.display.flash==0,"stable review is in the menu bar only")
hit(37.7);hit(38.9)
check(ctl.display.text=="已按回车" && ctl.display.flash==0,"Return status is retained only in the menu bar")
check(ctl.display.flashes.count==beforeNormalHUD,"no HUD during an uninterrupted three-press cycle")
tick(39.5)
check(ctl.display.text=="就绪" && ctl.display.flash==0,"Return status expires silently")
check(keys == [.start,.stop,.start,.stop,.confirm],"one Return, no duplicate or immediate restart")
// A change racing an actual Return press must still trip the hard guard.
ready(42);tick(46.95);ctl.activeTarget!.revision+=1;elapsed=47;ctl.report(1,elapsed)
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
ctl.display.resume?(); Target.chat=true
Target.clickComposer()
let beforeChatHUD=ctl.display.flashes.count
capture(72)
check(ctl.display.text=="收音中" && ctl.display.flash==0,"WeChat shows the active mic in the menu only")
hit(73.2)
check(ctl.display.text=="正在转写" && ctl.display.flash==0 && !ctl.pcm,"WeChat stop stays silent even before reader stops")
HAL.reader = .idle;tick(73.42);tick(73.89)
check(ctl.display.text=="已停止" && ctl.display.flash==0,"WeChat manual-send reminder stays in the menu")
check(ctl.display.flashes.count==beforeChatHUD,"no HUD during a normal WeChat cycle")
check(ctl.phase == .idle && ctl.confirm==nil && events.contains("manual_finish"),"two presses finish without arming Return")
let afterChatStop=keys.count
hit(75)
check(keys.count==afterChatStop,"a tap during the cooldown cannot start a new chat session")
check(ctl.phase == .idle && keys.last == .stop && keys.filter{$0 == .confirm}.count==1,"extra press in WeChat cooldown never sends")
tick(77)
check(ctl.display.text=="就绪" && ctl.display.flash==0,"WeChat menu status expires silently")
hit(77.05)
check(ctl.phase == .idle && !ctl.latch.locked && keys.count==afterChatStop,"after cooldown the old click cannot start or send")
Target.clickComposer()
capture(78.15)
check(Array(keys.dropFirst(afterChatStop))==[.start],"a fresh chat click starts another dictation with no intervening Return")
ctl.activeTarget!.valid=false;tick(78.99)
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

// A healthy idle link must not time out or flash a HUD, even on reconnect.
ctl.lease.switched=false
ctl.display.flip?()
tick(129);tick(135);tick(735)
check(ctl.phase == .idle && !ctl.latch.locked && ctl.display.text=="就绪","ten minutes idle stays ready")
check(ctl.display.flashes.filter{$0=="就绪"}.isEmpty,"successful recoveries and reconnections never flash")

ready(740)
let beforeTimeout=keys.count
tick(763.2)
check(!ctl.latch.locked && ctl.phase == .idle && ctl.confirm==nil && ctl.activeTarget==nil,"review timeout drops the candidate without a lock")
check(ctl.display.text=="就绪" && ctl.display.flash==0,"review timer returns to standby quietly")
for t in [763.4,766.1,770.2,774.0] {hit(t)}
check(keys.count==beforeTimeout && ctl.phase == .idle,"late third press and repeated taps cannot send or restart")
check(ctl.display.text=="请点输入框" && ctl.display.flash==0,"blocked late press only shows a menu hint")
Target.leftClicks+=1
ready(776)
ctl.activeTarget!.revision+=1
tick(780.7)
check(!ctl.latch.locked && ctl.phase == .idle && ctl.display.flash==0,"editing one's own draft ends review silently")
let afterEdit=keys.count
hit(784)
check(keys.count==afterEdit,"edit does not turn a late confirmation into another start")
Target.leftClicks+=1
ready(788)
let deadlineKeys=keys.count
// Simulate a press exactly at expiry before the next controller tick.
tick(811.05);elapsed=811.11;ctl.report(1,elapsed)
check(ctl.phase == .idle && !ctl.latch.locked && keys.count==deadlineKeys,"deadline press cannot send or cause a lock")

Target.leftClicks+=1
capture(815);hit(816.2)
check(ctl.display.text=="正在转写" && ctl.display.flash==0 && !ctl.pcm,"normal stop changes only the menu status")
HAL.reader = .idle;tick(816.5)
tick(831.4)
check(ctl.phase == .idle && !ctl.latch.locked && ctl.confirm==nil,"idle transcript timeout discards any pending confirmation")
Target.chat=true;Target.clickComposer();capture(835);hit(836.2)
let chatKeys=keys.count
HAL.reader = .idle;ctl.activeTarget!.valid=false;tick(836.4)
check(ctl.phase == .idle && !ctl.latch.locked && ctl.display.flash==0 && keys.count==chatKeys,"clicking away after a stopped WeChat session is a silent finish")
Target.clickComposer();capture(841);hit(842.2)
ctl.activeTarget!.valid=false;tick(842.4)
check(ctl.latch.locked && !ctl.pcm && keys.last == .stop,"unresolved microphone after WeChat focus loss stays protected")
HAL.reader = .idle;ctl.display.resume?()
check(ctl.display.text=="就绪" && ctl.display.flash==0,"manual recovery removes the interrupt HUD without showing another")
Target.chat=false
ready(846)
HAL.reader = .other;tick(869.2)
check(ctl.latch.locked && keys.last == .stop,"busy microphone at expiry never bypasses the guard")
HAL.reader = .idle;ctl.display.resume?()
ready(874);hit(878.7)
check(keys.filter{$0 == .confirm}.count==3,"uninterrupted third press still works; expired drafts never send")

ready(884);HAL.reader = .unknown;tick(907.2)
check(ctl.latch.locked && !ctl.pcm,"unknown microphone state at deadline requires explicit recovery")
ctl.display.resume?()
check(ctl.latch.locked,"unknown microphone cannot be cleared by menu")
HAL.reader = .idle;ctl.display.resume?()
ready(912);ctl.serial!.faults+=1;tick(935.2)
check(ctl.latch.locked && !ctl.pcm,"serial error takes priority over quiet expiry")
HAL.reader = .idle;ctl.display.resume?()
ready(940);ctl.activeTarget!.valid=false;tick(963.2)
check(ctl.latch.locked && keys.last == .stop,"focus loss still protects an expired Return session")
