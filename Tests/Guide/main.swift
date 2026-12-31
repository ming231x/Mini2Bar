import AppKit

// Temporary non-interactive guide for the two-press compatibility test.
// Uses only foreground identity, window dimensions and pointer position.
// No accessibility requests, content, screenshots, audio or key events.
let application=NSApplication.shared
application.setActivationPolicy(.accessory)
let box=NSPanel(contentRect:NSRect(x:0,y:0,width:324,height:42),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
box.isOpaque=false
box.hasShadow=true
box.ignoresMouseEvents=true
box.hidesOnDeactivate=false
box.level = .floating
box.backgroundColor = .clear
box.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.transient]
let view=NSView(frame:NSRect(x:0,y:0,width:324,height:42))
view.wantsLayer=true
view.layer?.cornerRadius=15
let title=NSTextField(labelWithString:"")
title.textColor = .white
title.frame=NSRect(x:6,y:9,width:312,height:24);title.alignment = .center
title.font = NSFont.systemFont(ofSize:16,weight:.semibold)
view.addSubview(title);box.contentView=view
let region=NSPanel(contentRect:NSRect(x:0,y:0,width:120,height:120),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
region.isOpaque=false;region.hasShadow=false;region.ignoresMouseEvents=true;region.hidesOnDeactivate=false
region.level = .floating;region.backgroundColor = .clear;region.collectionBehavior=box.collectionBehavior
let border=NSView(frame:region.contentView!.bounds)
border.wantsLayer=true; border.layer?.cornerRadius=14
border.layer?.borderWidth=3; border.layer?.borderColor=NSColor.systemBlue.cgColor
border.autoresizingMask=[.width,.height];region.contentView=border
let boot=ProcessInfo.processInfo.systemUptime
if CommandLine.arguments.count != 2 {exit(2)}
let file=URL(fileURLWithPath:CommandLine.arguments[1])
let start=(try? Data(contentsOf:file).count) ?? 0
let initialClick=CGEventSource.counterForEventType(.combinedSessionState,eventType:.leftMouseDown)
var hasClick:UInt32?
var saved=initialClick
var lastState=""
@MainActor func display(_ word:String, _ green:Bool,_ r:CGRect) {
    let y=CGDisplayBounds(CGMainDisplayID()).height-r.minY-94
    let x=r.midX-162
    if box.frame.origin != CGPoint(x:x,y:y){box.setFrameOrigin(CGPoint(x:x,y:y))}
    if word != lastState {
        region.contentView?.layer?.borderColor=(green ? NSColor.systemGreen:NSColor.systemBlue).cgColor
        view.layer?.backgroundColor=(green ? NSColor(srgbRed:0.02,green:0.42,blue:0.26,alpha:0.97) : NSColor(srgbRed:0.12,green:0.14,blue:0.18,alpha:0.96)).cgColor
        title.stringValue=word;lastState=word
    }
    if !box.isVisible {box.orderFrontRegardless()}
}
@MainActor func update() {
    if ProcessInfo.processInfo.systemUptime-boot>190 {exit(0)}
    if let data=try? Data(contentsOf:file),data.count>start {
        let part=String(decoding:data.dropFirst(start),as:UTF8.self)
        if ["start_key","cancel","end","closing","terminated"].contains(where:{part.contains("\"event\":\""+$0+"\"")}){exit(0)}
    }
    guard let front=NSWorkspace.shared.frontmostApplication,front.bundleIdentifier=="com.tencent.xinWeChat",let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]],let pt=CGEvent(source:nil)?.location else {region.orderOut(nil);box.orderOut(nil);return}
    var panels=[ChatPanel]()
    for row in rows {
        guard row[kCGWindowOwnerPID as String] as? Int32==front.processIdentifier, row[kCGWindowLayer as String] as? Int==0,
              let rect=row[kCGWindowBounds as String] as? NSDictionary, let r=CGRect(dictionaryRepresentation:rect as CFDictionary),
              (row[kCGWindowAlpha as String] as? Double ?? 1)>0 else{continue}
        panels.append(ChatPanel(number:UInt32(panels.count+1),bounds:r))
    }
    guard let panel=ChatPanel.match(panels,focus:nil) else{region.orderOut(nil);box.orderOut(nil);return}
    let rect=panel.bounds
    let w=rect.width-min(315,rect.width*0.34)-16
    let h=min(136,rect.height*0.24)
    let r=CGRect(x:rect.maxX-w-8,y:CGDisplayBounds(CGMainDisplayID()).height-rect.maxY+12,width:w,height:h)
    if region.frame != r {region.setFrame(r,display:true)}
    if !region.isVisible {region.orderFrontRegardless()}
    let serial=CGEventSource.counterForEventType(.combinedSessionState,eventType:.leftMouseDown)
    let age=CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.leftMouseDown)
    var check=ComposerClick()
    let ready=check.claim(serial:serial,age:age,window:rect,pointer:pt)
    if saved != serial {saved=serial;hasClick=ready && age<1.8 ? serial:nil}
    if ready && hasClick==serial && age>=0.95 && age<23 {
        display("确认光标在输入框，按一下对频键",true,rect)
    } else if ready && hasClick==serial && age<0.95 {
        display("请稍等，鼠标留在原处",false,rect)
    } else {
        display("请点击蓝框内的聊天打字区",false,rect)
    }
}
let timer=Timer(timeInterval:0.12,repeats:true){_ in MainActor.assumeIsolated {update()}}
RunLoop.main.add(timer,forMode:.common);application.run()
