import AppKit
import ApplicationServices
import Carbon.HIToolbox

private func get(_ element:AXUIElement,_ name:String)->CFTypeRef? {
    var item:CFTypeRef?
    guard AXUIElementCopyAttributeValue(element,name as CFString,&item) == .success else{return nil}
    return item
}
private func child(_ element:AXUIElement,_ name:String)->AXUIElement? {
    guard let v=get(element,name),CFGetTypeID(v)==AXUIElementGetTypeID() else{return nil}
    return (v as! AXUIElement)
}
private func range(_ elem:AXUIElement,_ key:String)->CFRange? {
    guard let val=get(elem,key),CFGetTypeID(val)==AXValueGetTypeID() else{return nil}
    var r=CFRange()
    guard AXValueGetValue(val as! AXValue,.cfRange,&r) else{return nil}
    return r
}
private func plain(_ elem:AXUIElement)->Bool {
    guard let role=get(elem,"AXRole") as? String,["AXTextField","AXTextArea"].contains(role),
          (get(elem,"AXEnabled") as? Bool) != false,(get(elem,"AXEditable") as? Bool) != false,
          (get(elem,"AXProtectedContent") as? Bool) != true else{return false}
    let sub=(get(elem,"AXSubrole") as? String ?? "").lowercased()
    guard !["secure","password","search","url"].contains(where:{sub.contains($0)}) else{return false}
    var writable=DarwinBoolean(false)
    guard AXUIElementIsAttributeSettable(elem,kAXValueAttribute as CFString,&writable) == .success && writable.boolValue ||
        (get(elem,"AXEditable") as? Bool)==true else{return false}
    return true
}
private func text(_ field:AXUIElement)->TextState? {
    if let count=get(field,"AXNumberOfCharacters") as? Int,count>16384{return nil}
    guard let s=get(field,"AXValue") as? String,s.utf16.count<=16384,
          let r=range(field,"AXSelectedTextRange") else{return nil}
    let composing=(range(field,"AXMarkedTextRange")?.length ?? 0)>0
    return TextState(value:s,caret:r.location,selection:r.length,marked:composing)
}
private func owner(_ el:AXUIElement)->pid_t {
    var pid:pid_t=0
    guard AXUIElementGetPid(el,&pid) == .success else{return -1}
    return pid
}
private let watchCallback:AXObserverCallback={_,_,name,ptr in
    guard let ptr else{return}
    let t=Unmanaged<Target>.fromOpaque(ptr).takeUnretainedValue()
    let n=name as String
    if n=="AXValueChanged" || n=="AXSelectedTextChanged" {t.revision &+= 1}
    else {t.invalid=true}
}

final class Target {
    // Same anonymous counter as the existing WeChat composer guard.
    static var leftClicks:UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState,eventType:.leftMouseDown)
    }
    // Anonymous total only. No event tap, key codes, chat contents or input monitor.
    static var keyDowns:UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState,eventType:.keyDown)
    }
    let pid:pid_t
    let app:AXUIElement
    let window:AXUIElement
    let field:AXUIElement
    private(set) var original:TextState
    let mode:DictationMode
    func forgetBaseline(){
        original=TextState(value:"",caret:0,selection:0,marked:false)
    }
    private var composer:ChatWindow?
    var manualOnly:Bool {isWeChatBundle(bundle)}
    static var wechatOnly:Bool {CommandLine.arguments.contains("--wechat-only")}
    let bundle:String
    let windowTitle:String?
    let document:String?
    var invalid=false
    var revision=0
    var observer:AXObserver?
    static let benches=["io.github.ming231x.Mini2BenchA","io.github.ming231x.Mini2BenchB"]
    static let blocked=["com.apple.terminal","com.googlecode.iterm2","com.mitchellh.ghostty","dev.warp.warp-stable","org.alacritty","net.kovidgoyal.kitty","com.apple.keychainaccess","com.apple.passwords","com.apple.systempreferences","com.apple.loginwindow","com.apple.securityagent"]
    init?(benchOnly:Bool,mode:DictationMode){
        self.mode=mode
        guard !IsSecureEventInputEnabled(),let front=NSWorkspace.shared.frontmostApplication,
              let bid=front.bundleIdentifier,!Self.wechatOnly || isWeChatBundle(bid),front.processIdentifier != getpid(),front.activationPolicy == .regular,
              !Self.blocked.contains(bid.lowercased()),!benchOnly || Self.benches.contains(bid) else{
            logEvent("rejected",["guard":"application"]);return nil
        }
        bundle=bid;pid=front.processIdentifier
        app=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        if isWeChatBundle(bid) {
            // No chat title, text or history. Never construct a Return-capable target here.
            window=app;field=app;windowTitle=nil;document=nil
            original=TextState(value:"",caret:0,selection:0,marked:false)
            AXUIElementSetMessagingTimeout(app,0.045)
            if diagnostics {logEvent("wechat_control",inspectChat(app))}
            guard let cw=ChatWindow(pid,app:app) else {logEvent("rejected",["guard":"wechat_click"]);return nil}
            composer=cw
            guard matches() else{logEvent("rejected",["guard":"wechat_focus"]);return nil}
            logEvent("bound",["manualOnly":true])
            return
        }
        guard let win=child(app,"AXFocusedWindow"),let editor=child(app,"AXFocusedUIElement"),
              owner(editor)==pid,owner(win)==pid else{logEvent("rejected",["guard":"accessibility"]);return nil}
        window=win;field=editor
        AXUIElementSetMessagingTimeout(win,0.12)
        AXUIElementSetMessagingTimeout(editor,0.12)
        guard plain(editor) else{logEvent("rejected",["guard":"role_or_readonly"]);return nil}
        guard let state=text(editor),state.safe else{logEvent("rejected",["guard":"selection_or_text"]);return nil}
        original=state;windowTitle=get(win,"AXTitle") as? String;document=get(win,"AXDocument") as? String
        guard matches() else{logEvent("rejected",["guard":"focus_mismatch"]);return nil}
        var ref:AXObserver?
        if AXObserverCreate(pid,watchCallback,&ref) == .success,let o=ref {
            observer=o
            let ctx=Unmanaged.passUnretained(self).toOpaque()
            var count=0
            for (object,key) in [(app,"AXFocusedWindowChanged"),(app,"AXFocusedUIElementChanged"),(app,"AXApplicationDeactivated"),(window,"AXUIElementDestroyed"),(field,"AXUIElementDestroyed"),(field,"AXValueChanged"),(field,"AXSelectedTextChanged")] {
                if AXObserverAddNotification(o,object,key as CFString,ctx) == .success {count+=1}
            }
            CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(o),.commonModes)
            logEvent("watch",["subscriptions":count])
        }
        logEvent("bound",["bench":Self.benches.firstIndex(of:bid).map{$0+1} ?? 0,"nonempty":!state.value.isEmpty])
    }
    deinit {
        if let o=observer {CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(o),.commonModes)}
    }
    func matches()->Bool {
        if manualOnly {
            guard !invalid,!IsSecureEventInputEnabled(),NSWorkspace.shared.frontmostApplication?.processIdentifier==pid,
                  let cw=composer else{return false}
            return cw.current(app)
        }
        guard !invalid,!IsSecureEventInputEnabled(),NSWorkspace.shared.frontmostApplication?.processIdentifier==pid,
              let w=child(app,"AXFocusedWindow"),CFEqual(w,window),let f=child(app,"AXFocusedUIElement"),CFEqual(f,field),
              get(w,"AXTitle") as? String == windowTitle,get(w,"AXDocument") as? String == document,
              get(f,"AXFocused") as? Bool != false,plain(f) else{return false}
        return !invalid
    }
    func snapshot()->TextState? {
        guard !manualOnly,matches(),let s=text(field), !invalid else{return nil}
        return s
    }
    func press(_ action:Action, expected:TextState?=nil,expires:Double)->Bool {
        if action == .confirm && (!mode.allowsReturn(inChat:manualOnly) || Self.wechatOnly) {return false}
        guard AXIsProcessTrusted(),CGPreflightPostEventAccess(),matches(),let src=CGEventSource(stateID:.privateState) else{return false}
        var keys=[CGEvent]()
        func add(_ key:CGKeyCode, _ down:Bool,_ flags:CGEventFlags=[],_ modifier:Bool=false) {
            if let e=CGEvent(keyboardEventSource:src,virtualKey:key,keyDown:down) {
                if modifier {e.type = .flagsChanged}
                e.flags=flags;keys.append(e)
            }
        }
        if action == .start {
            add(63,true,.maskSecondaryFn,true);add(49,true,.maskSecondaryFn)
            add(49,false,.maskSecondaryFn);add(63,false,[],true)
        } else {
            let key:CGKeyCode=action == .confirm ? 36:49
            add(key,true);add(key,false)
        }
        guard keys.count == (action == .start ? 4:2),
              CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand,.maskAlternate,.maskShift,.maskControl,.maskSecondaryFn]).isEmpty,
              !CGEventSource.buttonState(.combinedSessionState,button:.left) else{return false}
        if !manualOnly,let expected, snapshot() != expected {return false}
        guard matches(),elapsed<=expires else{return false}
        for k in keys {
            if action == .confirm {k.postToPid(pid)}
            else {k.post(tap:.cghidEventTap)}
        }
        return true
    }
}
enum Action {case start,stop,confirm}

private func writable(_ element:AXUIElement,_ name:String)->Bool {
    var flag=DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(element,name as CFString,&flag) == .success && flag.boolValue
}

// Only use the focused edit control itself. Never enumerate chats or messages.

private func inspectChat(_ a:AXUIElement) -> [String:Any] {
    let f=child(a,"AXFocusedUIElement")
    var data:[String:Any]=["window":child(a,"AXFocusedWindow") != nil,"field":f != nil]
    guard let f else{return data}
    let role=get(f,"AXRole") as? String ?? ""
    data["role"]=["AXTextField","AXTextArea","AXGroup","AXWindow","AXWebArea","AXUnknown","AXScrollArea","AXButton"].contains(role) ? role:"other"
    data["focused"]=(get(f,"AXFocused") as? Bool).map(String.init) ?? "missing"
    data["editable"]=(get(f,"AXEditable") as? Bool).map(String.init) ?? "missing"
    data["canSetValue"]=writable(f,"AXValue")
    data["canSetSelection"]=writable(f,"AXSelectedTextRange")
    data["canSetText"]=writable(f,"AXSelectedText")
    data["range"]=range(f,"AXSelectedTextRange") != nil
    data["hasCharCount"]=get(f,"AXNumberOfCharacters") is Int
    data["normal"]=plain(f)
    return data
}

private struct ChatWindow {
    private static var click=ComposerClick()
    let pid:pid_t
    let number:UInt32
    let bounds:CGRect
    let mouse:[UInt32]
    let initialWindow:AXUIElement?
    let initialField:AXUIElement?
    // Only window geometry and ID. No images, names, text or logged coordinates.
    static func geometry(_ win:AXUIElement?)->CGRect? {
        guard let win,let p=get(win,"AXPosition"),let s=get(win,"AXSize"),
              CFGetTypeID(p)==AXValueGetTypeID(),CFGetTypeID(s)==AXValueGetTypeID() else {return nil}
        var pt=CGPoint.zero,sz=CGSize.zero
        guard AXValueGetValue(p as! AXValue,.cgPoint,&pt),
              AXValueGetValue(s as! AXValue,.cgSize,&sz),sz.width>0,sz.height>0 else{return nil}
        return CGRect(origin:pt,size:sz)
    }
    static func front(_ pid:pid_t,_ win:AXUIElement?)->(UInt32,CGRect)? {
        guard let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID)
                as? [[String:Any]] else{return nil}
        var panels=[ChatPanel]()
        for row in list {
            guard (row[kCGWindowOwnerPID as String] as? Int32)==pid,
                  (row[kCGWindowLayer as String] as? Int)==0,
                  let id=row[kCGWindowNumber as String] as? UInt32,
                  let rect=row[kCGWindowBounds as String] as? NSDictionary,
                  let r=CGRect(dictionaryRepresentation:rect as CFDictionary),
                  (row[kCGWindowAlpha as String] as? Double ?? 1)>0 else{continue}
            panels.append(ChatPanel(number:id,bounds:r))
        }
        let focus=geometry(win)
        guard let chosen=ChatPanel.match(panels,focus:focus) else{return nil}
        return (chosen.number,chosen.bounds)
    }
    static func clicks()->[UInt32] {
        [CGEventType.leftMouseDown,.rightMouseDown,.otherMouseDown].map {
            CGEventSource.counterForEventType(.combinedSessionState,eventType:$0)
        }
    }
    init?(_ pid:pid_t,app:AXUIElement) {
        let win=child(app,"AXFocusedWindow")
        guard let win,owner(win)==pid,
              NSRunningApplication(processIdentifier:pid)?.bundleURL?.standardizedFileURL.path=="/Applications/WeChat.app",
              let (id,rect)=Self.front(pid,win),let point=CGEvent(source:nil)?.location else{
            logEvent("wechat_block",["reason":"window"]);return nil
        }
        let clicks=Self.clicks()
        let age=CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.leftMouseDown)
        guard Self.click.claim(serial:clicks[0],age:age,window:rect,pointer:point) else {
            logEvent("wechat_block",["reason":"click_required","recent":age<=25,"inWindow":rect.contains(point)])
            return nil
        }
        self.pid=pid;number=id;bounds=rect;mouse=clicks
        initialWindow=win
        initialField=child(app,"AXFocusedUIElement")
        if let f=initialField {
            let role=get(f,"AXRole") as? String ?? ""
            let sub=(get(f,"AXSubrole") as? String ?? "").lowercased()
            guard owner(f)==pid,(get(f,"AXProtectedContent") as? Bool) != true,
                  !["secure","password","search","url"].contains(where:{sub.contains($0)}),
                  !["AXButton","AXMenuItem","AXSearchField","AXCheckBox","AXLink","AXRow"].contains(role),
                  (get(f,"AXEnabled") as? Bool) != false else{return nil}
        }
    }
    func current(_ a:AXUIElement)->Bool {
        guard Self.clicks()==mouse,let (id,rect)=Self.front(pid,initialWindow),id==number,rect==bounds else{return false}
        for (key,initial) in [("AXFocusedWindow",initialWindow),("AXFocusedUIElement",initialField)] {
            let now=child(a,key)
            if initial==nil && now==nil {continue}
            guard let first=initial,let current=now,CFEqual(first,current) else{return false}
        }
        return true
    }
}
