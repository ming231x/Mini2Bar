import AppKit
final class Indicator:NSObject,NSMenuDelegate {
    let item=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    private let menu=NSMenu()
    private let state=NSMenuItem(title:"",action:nil,keyEquivalent:"")
    private let route=NSMenuItem(title:"",action:nil,keyEquivalent:"")
    private let toggle=NSMenuItem(title:"暂停监听",action:#selector(onToggle),keyEquivalent:"")
    private let unlock=NSMenuItem(title:"恢复使用",action:#selector(onResume),keyEquivalent:"")
    private let continuousItem=NSMenuItem(title:"连续听写（手动发送）",action:#selector(selectMode(_:)),keyEquivalent:"")
    private let reviewItem=NSMenuItem(title:"普通输入框第三按回车",action:#selector(selectMode(_:)),keyEquivalent:"")
    private(set) var mode=DictationMode.load()
    var modeChanged:(()->Void)?
    var tracking=false
    var flip:(()->Void)?,resume:(()->Void)?,retry:(()->Void)?,opened:(()->Void)?
    private let panel=NSPanel(contentRect:NSMakeRect(0,0,344,74),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    private let title=NSTextField(labelWithString:"")
    private let hint=NSTextField(labelWithString:"")
    private let mark=NSImageView()
    private var hide:DispatchWorkItem?
    override init(){
        super.init()
        menu.autoenablesItems=false;menu.delegate=self
        item.button?.imagePosition = .imageLeading
        item.button?.font = .systemFont(ofSize:12,weight:.medium)
        func line(_ name:String,_ action:Selector?=nil,_ symbol:String?=nil, in list:NSMenu?=nil) {
            let row=NSMenuItem(title:name,action:action,keyEquivalent:"")
            row.target=self;row.isEnabled=action != nil
            if let s=symbol {row.image=NSImage(systemSymbolName:s,accessibilityDescription:nil)}
            (list ?? menu).addItem(row)
        }
        let label=NSMenuItem(title:"Mini2Bar",action:nil,keyEquivalent:"")
        label.attributedTitle=NSAttributedString(string:"Mini2Bar  ·  微信语音输入",attributes:[.font:NSFont.systemFont(ofSize:14,weight:.semibold)])
        menu.addItem(label)
        for it in [state,route] {it.isEnabled=false;menu.addItem(it)}
        menu.addItem(.separator())
        let modes=NSMenu()
        let modeRow=NSMenuItem(title:"听写模式",action:nil,keyEquivalent:"")
        modeRow.image=NSImage(systemSymbolName:"waveform",accessibilityDescription:nil)
        menu.addItem(modeRow);modeRow.submenu=modes
        for it in [continuousItem,reviewItem] {it.target=self;modes.addItem(it)}
        modes.addItem(.separator())
        line("微信聊天始终手动发送",in:modes)
        showMode()
        for it in [unlock,toggle] {it.target=self;menu.addItem(it)}
        unlock.image=NSImage(systemSymbolName:"lock.open",accessibilityDescription:nil)
        let more=NSMenuItem(title:"更多",action:nil,keyEquivalent:"")
        more.image=NSImage(systemSymbolName:"ellipsis.circle",accessibilityDescription:nil)
        let submenu=NSMenu();submenu.autoenablesItems=false
        menu.addItem(more);more.submenu=submenu
        line("重新连接",#selector(onRetry),"arrow.clockwise",in:submenu)
        line("微信输入法设置…",#selector(settings),"slider.horizontal.3",in:submenu)
        line("检查授权…",#selector(request),"hand.raised",in:submenu)
        menu.addItem(.separator())
        line("退出",#selector(quit),"power")
        item.menu=menu
        panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=true
        panel.level = .floating;panel.hidesOnDeactivate=false;panel.ignoresMouseEvents=true
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.transient]
        let v=NSVisualEffectView(frame:NSMakeRect(0,0,344,74))
        v.material = .hudWindow;v.blendingMode = .behindWindow;v.state = .active
        v.wantsLayer=true;v.layer?.cornerRadius=18;v.layer?.masksToBounds=true
        v.appearance=NSAppearance(named:.darkAqua)
        panel.contentView=v
        title.font = .systemFont(ofSize:16,weight:.semibold);title.frame=NSMakeRect(62,38,270,23)
        hint.font = .systemFont(ofSize:13);hint.textColor = .secondaryLabelColor;hint.frame=NSMakeRect(62,15,270,20)
        mark.frame=NSMakeRect(17,22,30,30)
        mark.imageScaling = .scaleProportionallyUpOrDown
        for x in [title,hint,mark]{v.addSubview(x)}
    }
    func status(_ text:String,_ detail:String,_ icon:String="mic",flash:Double=0,color:NSColor = .systemMint){
        state.title=text+" · "+detail
        item.button?.title=" "+text
        item.button?.toolTip=detail
        item.button?.image=NSImage(systemSymbolName:icon,accessibilityDescription:text)
        hide?.cancel();hide=nil
        guard flash != 0 else {panel.orderOut(nil);return}
        mark.contentTintColor=color
        mark.image=NSImage(systemSymbolName:icon,accessibilityDescription:nil)?.withSymbolConfiguration(.init(pointSize:25,weight:.medium))
        title.stringValue=text;hint.stringValue=detail
        let screen=NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)} ?? NSScreen.main
        if let f=screen?.visibleFrame {panel.setFrameOrigin(NSPoint(x:f.midX-172,y:f.maxY-100))}
        panel.orderFrontRegardless()
        if flash>0 {
            let w=DispatchWorkItem{[weak self] in self?.panel.orderOut(nil)}
            hide=w;DispatchQueue.main.asyncAfter(deadline:.now()+flash,execute:w)
        }
    }
    func update(paused:Bool,locked:Bool,leased:Bool){
        toggle.title=paused ? "继续使用":"暂停使用"
        toggle.isHidden=paused && locked
        toggle.image=NSImage(systemSymbolName:paused ? "play.circle":"pause.circle",accessibilityDescription:nil)
        unlock.isHidden = !locked
        route.title="暂停或退出会恢复声音输出"
        route.isHidden = !leased
    }
    func menuWillOpen(_ menu:NSMenu){tracking=true;opened?()}
    func menuDidClose(_ menu:NSMenu){tracking=false}
    private func showMode(){
        continuousItem.state=mode == .continuous ? .on:.off
        reviewItem.state=mode == .review ? .on:.off
    }
    @objc private func selectMode(_ sender:NSMenuItem){
        let chosen:DictationMode = sender === reviewItem ? .review:.continuous
        guard mode != chosen else{return}
        mode=chosen;mode.save();showMode();modeChanged?()
    }
    @objc private func onToggle(){flip?()}
    @objc private func onResume(){resume?()}
    @objc private func onRetry(){retry?()}
    @objc private func request(){requestPermissions()}
    @objc private func settings(){
        let path="/Library/Input Methods/WeType.app/Contents/MacOS/WeTypeSettings.app"
        NSWorkspace.shared.openApplication(at:URL(fileURLWithPath:path),configuration:.init(),completionHandler:nil)
    }
    @objc private func quit(){NSApp.terminate(nil)}
}
