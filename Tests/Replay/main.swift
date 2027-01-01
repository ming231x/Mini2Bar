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
    var mode=DictationMode.review // legacy cases first
    var modeChanged:(()->Void)?
    func select(_ m:DictationMode){opened?();mode=m;modeChanged?()}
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
    static var leftClicks:UInt32=1, keyDowns:UInt32=0
    let mode:DictationMode
    var invalid=false
    var nextText=TextState(value:"x",caret:1,selection:0,marked:false)
    static var snapshots=0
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
    func forgetBaseline(){}
    init?(benchOnly:Bool,mode:DictationMode){
        self.mode=mode
        // Exercise the production one-click-per-session guard with synthetic
        // window coordinates. No message contents or delivery state are used.
        if manualOnly {
            guard Self.composerClick.claim(serial:Self.leftClicks,age:elapsed-Self.clickedAt,
                window:CGRect(x:0,y:0,width:960,height:720),pointer:CGPoint(x:700,y:630)) else{return nil}
        }
        Self.created+=1
    }
    func matches()->Bool{valid && !invalid}
    func snapshot()->TextState?{Self.snapshots+=1;return nextText}
    func press(_ a:Action,expected:TextState?=nil,expires:Double)->Bool{
        guard valid,elapsed<=expires else{return false}
        if a == .start && expected != original && expected != nextText {return false}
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

// The real controller with synthetic time, buttons, fields and a simulated HAL.
// No device, system key posting, network or live recognition in these cases.
HAL.reader = .idle;ctl.display.resume?()
ctl.display.select(.continuous)
let firstSegment=keys.count
let firstFlash=ctl.display.flashes.count
let firstCreated=Target.created
let firstSnapshot=Target.snapshots
Target.chat=true
Target.clickComposer()
func endSegment(_ t:Double){
    hit(t)
    check(ctl.phase == .settling && !ctl.pcm && ctl.confirm==nil && keys.last == .stop,"segment stops audio without arming Return")
    HAL.reader = .idle
    tick(t+1.02)
    check(ctl.phase == .idle && ctl.display.text=="可继续" && ctl.display.flash==0,"silent continuation once input and debounce are clear")
}
capture(970)
let chatBinding=ctl.activeTarget!
endSegment(971.2)
hit(972.4)
check(ctl.activeTarget === chatBinding && ctl.phase == .opening && !ctl.pcm && keys.last == .start,"third press with no click reuses WeChat binding and starts only")
HAL.reader = .weType;tick(972.6);tick(973.01)
endSegment(973.6)
check(Array(keys.dropFirst(firstSegment)) == [.start,.stop,.start,.stop] && Target.created==firstCreated+1,"four presses, one click, two segments, no Return")
check(ctl.display.flashes.count==firstFlash && Target.snapshots==firstSnapshot,"continuous WeChat needs no popup and no transcript reads")
capture(1030);endSegment(1031.2)
check(Target.created==firstCreated+1,"original click age does not expire an unchanged binding")
let silentAfterChat=keys.count
Target.keyDowns+=1
hit(1034)
check(keys.count==silentAfterChat && ctl.phase == .idle && !ctl.latch.locked,"possible keyboard chat switch drops continuation")
Target.clickComposer()
capture(1036)
let otherChat=ctl.activeTarget!
endSegment(1037.2)
otherChat.valid=false
let prevCount=keys.count
hit(1040);hit(1042)
check(keys.count==prevCount && ctl.phase == .idle,"window identity mismatch cannot start or retarget")
Target.clickComposer()
capture(1045);endSegment(1046.2)
let beforeFault=keys.count
ctl.serial!.faults+=1
hit(1049)
check(keys.count==beforeFault,"a serial fault between segments invalidates the binding")
Target.clickComposer()
capture(1051);endSegment(1052.2)
let afterMenu=keys.count
ctl.display.opened?()
hit(1055)
check(keys.count==afterMenu,"opening menu discards the previous chat")
Target.clickComposer()
capture(1057)
hit(1058.2)
hit(1058.5);hit(1059.6)
check(ctl.phase == .settling && keys.last == .stop && !ctl.pcm,"double taps and presses while previous input remains open are ignored")
HAL.reader = .idle;tick(1061);tick(1063)
check(ctl.phase == .idle && keys.last == .stop && !ctl.latch.locked,"early presses never queue a delayed start")
capture(1065);hit(1066.2)
tick(1067.21);HAL.reader = .idle;elapsed=1067.25;ctl.report(1,elapsed)
check(ctl.phase == .opening && ctl.confirm==nil && keys.last == .start,"a fresh press can restart when HAL closed between timer ticks")
HAL.reader = .weType;tick(1067.45);tick(1067.86);endSegment(1068.45)
let beforeBusy=keys.count
HAL.reader = .other;hit(1071);HAL.reader = .idle;hit(1073)
check(keys.count==beforeBusy,"busy reader does not start and needs a fresh binding")
Target.clickComposer()
capture(1075);endSegment(1076.2)
let beforeSleep=keys.count
NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
hit(1079)
check(keys.count==beforeSleep,"space change clears the continuation")
Target.clickComposer()
capture(1081);endSegment(1082.2)
let beforeDrop=keys.count
ctl.serial!.stop("test")
tick(1091);hit(1093)
check(ctl.connected && keys.count==beforeDrop,"reconnect cannot revive the old click")

Target.chat=false;Target.leftClicks+=1
let beforePlain=keys.count
capture(1096)
let oldField=ctl.activeTarget!
endSegment(1097.2)
oldField.nextText=TextState(value:"第一段",caret:3,selection:0,marked:false)
capture(1099)
check(ctl.activeTarget === oldField && ctl.confirm == nil,"same plain field can continue with a fresh baseline")
endSegment(1100.2)
check(Array(keys.dropFirst(beforePlain)) == [.start,.stop,.start,.stop],"ordinary field also stays entirely manual")
oldField.nextText=TextState(value:"第一段",caret:1,selection:1,marked:false)
hit(1103)
check(keys.count==beforePlain+4 && ctl.phase == .idle,"nonempty selection cannot be replaced by a restart")
Target.leftClicks+=1
capture(1105)
let movedField=ctl.activeTarget!
endSegment(1106.2)
movedField.invalid=true
let beforeMoved=keys.count
hit(1109)
check(keys.count==beforeMoved,"focus notification prevents a new segment in another editor")
Target.leftClicks+=1
capture(1111)
ctl.activeTarget!.valid=false;tick(1111.9)
check(ctl.latch.locked && !ctl.pcm && keys.last == .start,"continuous capture still fails closed during focus loss")
HAL.reader = .idle;ctl.display.resume?()
Target.leftClicks+=1
capture(1114);endSegment(1115.2)
let beforeSwitch=keys.count
ctl.display.select(.review)
hit(1118)
check(ctl.phase == .idle && keys.count==beforeSwitch,"mode switch cannot send or reuse the last segment")
Target.leftClicks+=1
ready(1121)
ctl.display.select(.continuous)
hit(1127)
check(ctl.latch.locked && ctl.confirm==nil && keys.last == .stop,"enabling continuous drops any pending legacy confirmation")
check(!keys.dropFirst(firstSegment).contains(.confirm),"zero simulated Returns throughout continuous scenarios")

HAL.reader = .idle;ctl.display.resume?()
Target.chat=true;Target.clickComposer()
let repetition=keys.count, binds=Target.created
for round in 0..<10 {
    let t=1130+Double(round)*3.0
    capture(t)
    endSegment(t+1.2)
}
check(Target.created==binds+1 && Array(keys.dropFirst(repetition))==Array(repeating:[Action.start,.stop],count:10).flatMap{$0},"one chat click survives ten segments with exactly twenty start/stop actions")
ctl.display.flip?();ctl.display.flip?()
tick(1161);tick(1167);hit(1169)
check(ctl.connected && keys.count==repetition+20,"pause cannot retain a continuation")
Target.clickComposer();hit(1171);hit(1172.1)
HAL.reader = .weType;tick(1172.5)
check(!ctl.pcm && ctl.latch.locked && ctl.phase == .idle,"stop during delayed opening prevents late audio delivery")
check(!keys.dropFirst(firstSegment).contains(.confirm),"no Return in long-run or interrupted sessions")
