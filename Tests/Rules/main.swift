import Foundation
func verify(_ ok:Bool,_ title:String){precondition(ok,title);print("PASS",title)}
func field(_ v:String,_ caret:Int?=nil, _ selected:Int=0, _ marked:Bool=false)->TextState {
    TextState(value:v,caret:caret ?? v.utf16.count,selection:selected,marked:marked)
}
let base=field("前🙂后",3)
let correct=field("前🙂测试后",5)
verify(correct.isInsertion(over:base),"preserve prefix and suffix, UTF-16 caret")
for (s,n) in [(field(""),"empty"),(field("前🙂测试后",4),"caret moved"),(field("前🙂测试后",5,1),"selection"),(field("前🙂测试后",5,0,true),"marked composition"),(field("前🙂测试改",5),"modified suffix"),(field("错🙂测试后",5),"modified prefix"),(field("前🙂  后",5),"whitespace only"),(field("前🙂\n字后",5),"newline"),(base,"unchanged")] {
    verify(!s.isInsertion(over:base),n)
}
var c=Confirmation(base:base)
verify(!c.observe(correct,at:1,idle:false),"no confirmation during capture")
verify(!c.observe(correct,at:2,idle:true),"must stabilize")
verify(!c.observe(correct,at:3.53,idle:true),"reject too soon")
verify(c.observe(correct,at:3.65,idle:true),"ready")
for (n,v,t,focus,idle) in [("early",correct,4.0,true,true),("modified",field("前🙂试验后",5),5.0,true,true),("expired",correct,25.0,true,true),("focus switch",correct,5.0,false,true),("input reopened",correct,5.0,true,false)] {
    var a=c;verify(!a.consume(v,stamp:t,now:t+0.05,idle:idle,focus:focus),n)
}
verify(c.consume(correct,stamp:5,now:5.07,idle:true,focus:true),"one Return")
verify(!c.consume(correct,stamp:6,now:6.05,idle:true,focus:true),"no repeats")
var f=PulseFilter()
_ = f.receive(0,1,now:1)
verify(f.receive(1,1.1,now:1.1),"rising edge")
verify(!f.receive(1,1.2,now:1.2),"hold")
_=f.receive(0,1.35,now:1.4)
verify(!f.receive(1,1.5,now:1.51),"bounce")
_=f.receive(0,2.1,now:2.1)
verify(!f.receive(1,3.2,now:3.2),"after gap")
_=f.receive(0,3.3,now:3.3)
verify(!f.receive(1,3.4,now:4.0),"late delivery")
var latch=SafetyLatch()
verify(!latch.locked,"unlocked at launch")
latch.trip()
verify(latch.locked,"cancel creates a lock")
verify(!latch.resume(idle:false) && latch.locked,"no unlock while voice input is active")
var replays=PulseFilter()
var rejected=0,accepted=0
for offset in [2.52,6.97,10.31,60.0,180.0] {
    _=replays.receive(0,offset-0.1,now:offset-0.1)
    if replays.receive(1,offset,now:offset){
        if latch.locked {rejected+=1} else {accepted+=1}
    }
}
verify(accepted==0 && rejected==5,"interrupted session, all five retries blocked")
verify(latch.resume(idle:true) && !latch.locked,"explicit unlock when idle")
verify(!latch.resume(idle:true),"unlock is not a toggle")
var area=ComposerClick()
let frame=CGRect(x:90,y:55,width:950,height:720)
let chatPointer=CGPoint(x:780,y:684)
verify(!area.claim(serial:1,age:0.4,window:frame,pointer:CGPoint(x:155,y:685)),"exclude WeChat sidebar")
verify(!area.claim(serial:1,age:0.4,window:frame,pointer:CGPoint(x:780,y:145)),"exclude header or search")
verify(!area.claim(serial:1,age:27,window:frame,pointer:chatPointer),"reject old click")
verify(area.claim(serial:1,age:2,window:frame,pointer:chatPointer),"fresh click")
verify(!area.claim(serial:1,age:5,window:frame,pointer:chatPointer),"reject repeated start without a fresh click")
verify(area.claim(serial:2,age:0.9,window:frame,pointer:chatPointer),"new click rearms")
let mini=ChatPanel(number:1,bounds:CGRect(x:123,y:200,width:50,height:90))
let large=ChatPanel(number:2,bounds:frame)
let another=ChatPanel(number:3,bounds:CGRect(x:490,y:22,width:876,height:646))
verify(ChatPanel.match([mini,large],focus:frame)?.number==2,"small auxiliary window ahead of editor")
verify(ChatPanel.match([mini,large],focus:nil)?.number==2,"unique large window if geometry unavailable")
verify(ChatPanel.match([mini,another,large],focus:frame)?.number==2,"focused window wins among large windows")
verify(ChatPanel.match([mini,another,large],focus:nil)==nil,"ambiguous window does not start")
verify(ChatPanel.match([mini],focus:nil)==nil,"no full-size window")
verify(ChatPanel.match([mini,large],focus:mini.bounds)==nil,"do not substitute a chat for a focused auxiliary panel")
verify(ChatPanel.match([large],focus:another.bounds)==nil,"known focus mismatch is not missing geometry")
verify(isWeChatBundle("com.tencent.xinwechat") && isWeChatBundle("com.tencent.xinWeChat"),"bundle case never enables Return for WeChat")
verify(!isWeChatBundle("com.tencent.xinWeChat.widget"),"only the exact chat identifier uses compatibility mode")

let suiteName="Mini2Bar.Tests."+UUID().uuidString
let suite=UserDefaults(suiteName:suiteName)!
verify(DictationMode.load(suite) == .continuous,"first launch defaults to manual sending")
DictationMode.review.save(suite)
verify(DictationMode.load(suite) == .review,"explicit review preference persists")
DictationMode.continuous.save(suite)
verify(DictationMode.load(suite) == .continuous,"continuous preference persists")
suite.set("unexpected",forKey:DictationMode.preference)
verify(DictationMode.load(suite) == .continuous,"unknown mode fails to manual send")
suite.removePersistentDomain(forName:suiteName)
verify(!DictationMode.continuous.allowsReturn(inChat:false) && !DictationMode.continuous.allowsReturn(inChat:true),"continuous targets never allow Return")
verify(!DictationMode.review.allowsReturn(inChat:true) && DictationMode.review.allowsReturn(inChat:false),"only ordinary review targets allow Return")
