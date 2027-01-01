import Foundation
import AppKit
let a=Bundle.main.bundleIdentifier?.hasSuffix("BenchA")==true
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let benchWindow=NSWindow(contentRect:NSMakeRect(0,0,500,268),styleMask:[.titled,.closable],backing:.buffered,defer:false)
let line=NSTextField(frame:NSMakeRect(25,106,450,38))
let area=NSTextView(frame:NSMakeRect(25,93,450,68))

let status=NSTextField(labelWithString:"只在本机测试，不会发给别人")
let label=NSTextField(labelWithString:"语音输入测试")
let note=NSTextField(wrappingLabelWithString:"按一下开始说话，说完再按一下。\n连续听写显示「可继续」后，下一按开始新一段。")
let dst:NSView=a ? line:area

var count=0
func report(_ event:String,_ which:Bool=false){
    let d:[String:Any]=["utc":ISO8601DateFormatter().string(from:Date()),"event":event,"count":count,"mainField":which,"test":a ? "A":"B"]
    var data=try! JSONSerialization.data(withJSONObject:d,options:[.sortedKeys])
    data.append(10);try? FileHandle.standardOutput.write(contentsOf:data)
}
func mainFocused()->Bool {
    guard let v=benchWindow.firstResponder as? NSTextView else{return false}
    return a ? v.delegate===line:v===area
}
final class Bench:NSObject,NSWindowDelegate,NSApplicationDelegate {
    var monitor:Any?
    func applicationDidFinishLaunching(_ notification:Notification){
        benchWindow.title=a ? "Mini2 测试 A":"Mini2 测试 B"
        benchWindow.isReleasedWhenClosed=false;benchWindow.delegate=self
        label.frame=NSMakeRect(25,209,450,40);label.font = .systemFont(ofSize:24,weight:.semibold)
        note.frame=NSMakeRect(25,155,450,60);note.font = .systemFont(ofSize:15)
        line.font = .systemFont(ofSize:18);line.placeholderString="按一下麦克风的对频键开始"
        area.isRichText=false;area.font = .systemFont(ofSize:18);area.textContainerInset=NSMakeSize(10,8)
        area.isAutomaticTextReplacementEnabled=false
        status.frame=NSMakeRect(25,31,450,26);status.font = .systemFont(ofSize:15,weight:.medium)
        for v in [dst,label,note,status]{benchWindow.contentView?.addSubview(v)}
        benchWindow.center()
        benchWindow.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true);benchWindow.makeFirstResponder(dst)
        monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){e in
            if e.keyCode==36 || e.keyCode==76 {
                let main=mainFocused()
                let value=main ? (a ? line.stringValue:area.string):""
                count+=1
                let nonempty = !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
                report(nonempty ? "return_with_text":"empty_return",main)
                status.textColor=nonempty && main ? .systemGreen:.systemRed
                status.stringValue=nonempty && main ? "已完成，不用再按了":"没有收到文字"
                return nil
            }
            return e
        }
        report("loaded",mainFocused())
    }
    func windowDidResignKey(_ n:Notification){report("resigned",mainFocused())}
    func windowDidBecomeKey(_ n:Notification){report("key",mainFocused())}
    func windowWillClose(_ n:Notification){report("closed");app.terminate(nil)}
}
let agent=Bench();app.delegate=agent;app.run()
