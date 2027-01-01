import AppKit
import CoreBluetooth

enum Phase:String {case idle,opening,recording,settling,ready}
final class Control {
    let display=Indicator()
    let lease=OutputLease()
    var route:Route?
    var serial:Serial?
    var virtual:UInt32=0
    var paused=false, leaving=false, connected=false, suspended=false
    var nextConnect=0.0, lastPulse=0.0, nextMonitor=0.0, nextPoll=0.0, blockedUntil=0.0
    var activeTarget:Target?
    var phase:Phase = .idle
    var confirm:Confirmation?
    var filter=PulseFilter()
    var latch=SafetyLatch()
    // An abandoned review must never turn the next stale confirmation into a start.
    private var finishedAtClick:UInt32?
    private var continuous:Bool {display.mode == .continuous}
    // Re-use the original focus guards, never a fresh window selected by a stale pulse.
    private var continuation:(target:Target,click:UInt32,keys:UInt32?)?
    private func discardContinuation(){
        guard let old=continuation else{return}
        finishedAtClick=old.click
        continuation=nil
    }
    private func checkContinuation(){
        guard let old=continuation else{return}
        if !continuous || old.target.invalid || old.click != Target.leftClicks ||
           old.keys.map({$0 != Target.keyDowns}) == true ||
           !connected || serial?.faults != faults || elapsed-lastPulse>=0.85 {
            discardContinuation()
        }
    }
    private func finishSegment(_ dst:Target){
        // Called only after stop, with the original focus and an idle virtual input.
        continuation=(dst,Target.leftClicks,dst.manualOnly ? Target.keyDowns:nil)
        reset(cooldown:0)
        logEvent("segment_finished")
        showStandby()
    }
    private var holdReason=""  // fixed UI string; cleared on recovery
    var faults=0, revision=0
    var pcm=false
    var visibleAt=Double.infinity, entered=0.0, lastMeter=0.0, lastAudio=0.0
    var total=0, errors=0
    var listeners=[NSObjectProtocol]()
    var benchOnly=CommandLine.arguments.contains("--bench")
    var info="",noticeUntil=0.0
    var utility: NSObjectProtocol?
    init(){
        display.flip={ [weak self] in self?.toggle() }
        display.retry={ [weak self] in self?.reconnect() }
        display.resume={ [weak self] in self?.resumeAfterCancellation() }
        display.modeChanged={ [weak self] in
            guard let s=self else{return}
            s.discardContinuation()
            if s.phase != .idle {s.abort("听写模式已切换");return}
            s.blockedUntil=max(s.blockedUntil,elapsed+1)
            if s.connected {s.showStandby()}
        }
        display.opened={ [weak self] in
            guard let s=self else{return}
            s.discardContinuation()
            s.blockedUntil=max(s.blockedUntil,elapsed+1)
            if s.phase != .idle {s.abort("已打开菜单")}
            s.updateMenu()
        }
        let center=NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didActivateApplicationNotification,NSWorkspace.activeSpaceDidChangeNotification,NSWorkspace.willSleepNotification,NSWorkspace.didWakeNotification,NSWorkspace.sessionDidResignActiveNotification,NSWorkspace.sessionDidBecomeActiveNotification,NSWorkspace.screensDidSleepNotification,NSWorkspace.screensDidWakeNotification] {
            let token=center.addObserver(forName:event,object:nil,queue:.main){[weak self] n in
                guard let s=self else{return}
                s.discardContinuation()
                s.blockedUntil=max(s.blockedUntil,elapsed+0.65)
                if s.phase != .idle {s.abort("应用或桌面已切换",stopKey:false)}
                if [NSWorkspace.willSleepNotification,NSWorkspace.screensDidSleepNotification,NSWorkspace.sessionDidResignActiveNotification].contains(n.name){
                    s.suspended=true;s.closeLink("sleep");s.lease.restore();s.info=""
                } else if [NSWorkspace.didWakeNotification,NSWorkspace.screensDidWakeNotification,NSWorkspace.sessionDidBecomeActiveNotification].contains(n.name){
                    s.suspended=false;s.nextConnect=elapsed+2
                }
            }
            listeners.append(token)
        }
        updateMenu()
    }
    func updateMenu(){display.update(paused:paused,locked:latch.locked,leased:lease.changed)}
    func message(_ value:String,_ detail:String,_ icon:String="mic",_ time:Double=0,_ color:NSColor = .systemMint){
        let id=value+detail
        if id==info && time==0 {return}
        info=id;noticeUntil=time>0 ? elapsed+time:0
        display.status(value,detail,icon,flash:time,color:color)
        updateMenu()
    }
    // All normal dictation states are menu-only. A completed state
    // can still stay in the menu bar briefly before returning to standby.
    private func menuStatus(_ title:String,_ detail:String,_ icon:String,hold:Double=0) {
        message(title,detail,icon)
        if hold>0 {noticeUntil=elapsed+hold}
    }
    func idleStatus(){
        if paused {message("已暂停","点击菜单继续","pause.circle");return}
        if connected && elapsed>noticeUntil && phase == .idle {
            showStandby()
        }
    }
    // Silent menu updates also dismiss any previous, persistent session HUD.
    func showStandby(){
        if latch.locked {showLock(0);return}
        if continuation != nil {
            message("可继续","等文字出现，再按一下接着说 · 手动发送","waveform")
        } else {
            message("就绪",continuous ? "连续听写 · 点击输入框，按一下开始":"点击输入框，按一下开始","waveform")
        }
    }
    func closeLink(_ reason:String){
        discardContinuation()
        connected=false
        if phase != .idle {abort("连接已停止",stopKey:false)}
        serial?.stop(reason)
    }
    func toggle(){
        paused.toggle()
        logEvent("paused",["value":paused])
        if paused {
            abort("手动暂停");closeLink("pause")
            lease.restore();route=nil
            idleStatus()
        }else{nextConnect=0;message("正在连接","检查蓝牙和音频路由","arrow.triangle.2.circlepath")}
    }
    func reconnect(){
        if phase != .idle {abort("手动重连")}
        closeLink("manual");paused=false
        route=nil;nextConnect=elapsed+1
        message("正在连接","重新检查蓝牙串口","arrow.triangle.2.circlepath")
    }
    func terminate(){
        leaving=true
        if phase != .idle {abort("退出")}
        closeLink("quit");stopFeed()
        lease.restore();logEvent("terminated")
    }
    func prepare(){
        guard !paused,!suspended,!leaving,serial==nil,elapsed>=nextConnect else{return}
        nextConnect=elapsed+2
        guard authorized() else{lease.restore();message("需授权","请检查蓝牙和系统控制权限","lock");return}
        virtual=CheckVirtual()
        guard virtual != 0 else{lease.restore();message("缺少驱动","未找到 Mini2 Lab Input","exclamationmark.triangle");return}
        guard let r=Route(),r.ok else{
            lease.restore();route=nil;message("等待 DJI","请连接 Mini 2 并设为默认输入","mic.slash");return
        }
        if r.state()["in.runningSomewhere"] != "0" {
            message("输入占用","请先关闭使用 DJI 原生收音的应用","pause.circle");return
        }
        if lease.targetsDJI(r) {
            if lease.changed {
                lease.restore();paused=true;message("已暂停","检测到手动切回 DJI 输出","pause.circle");return
            }
            guard lease.acquire(r) else{message("输出占用","请手动选择其他声音输出","speaker.wave.2");return}
            nextConnect=elapsed+4.6
            message("切换输出","暂用 Mac 扬声器，暂停或退出恢复","speaker.wave.2",3.5)
            return
        }
        route=r
        filter=PulseFilter()
        message("正在连接","正在验证 Mini 2 状态","antenna.radiowaves.left.and.right")
        let s=Serial(r,ready:{[weak self] in
            guard let s=self,!s.paused,!s.leaving else{return}
            s.connected=true;s.blockedUntil=max(s.blockedUntil,elapsed+0.8);s.lastPulse=elapsed
            s.showStandby()
        },end:{[weak self] reason in
            guard let s=self else{return}
            s.discardContinuation()
            s.connected=false;s.serial=nil
            if s.phase != .idle {s.abort("蓝牙已断开",stopKey:false)}
            if !s.paused && !s.leaving && !s.suspended {
                s.nextConnect=elapsed+(reason=="manual" ? 1:5)
                s.message("等待重连","请检查发射器与蓝牙连接","antenna.radiowaves.left.and.right.slash")
            }
        })
        s.statusSink={ [weak self] flag,t in self?.report(flag,t) }
        serial=s;s.start()
    }
    func reset(cooldown:Double=2.5){
        activeTarget=nil;confirm=nil;phase = .idle;blockedUntil=elapsed+cooldown;updateMenu()
        if let x=utility {ProcessInfo.processInfo.endActivity(x);utility=nil}
    }
    func showLock(_ duration:Double){
        message("待恢复","\(holdReason) · 停止听写后点「恢复使用」","pause.circle",duration,.systemOrange)
    }
    func resumeAfterCancellation(){
        guard phase == .idle,latch.locked else{return}
        guard latch.resume(idle:virtual != 0 && CheckVirtual()==virtual && HAL.consumer(virtual) == .idle) else{
            message("待恢复","请先结束听写，再点「恢复使用」","pause.circle",3,.systemOrange);return
        }
        holdReason="";filter=PulseFilter();blockedUntil=elapsed+1
        logEvent("unlocked")
        info="";noticeUntil=0;updateMenu()
        if paused {toggle()}
        else if connected {showStandby()}
        else {message("正在连接","正在连接麦克风","arrow.triangle.2.circlepath")}
    }
    // This is only for a finished, silent session. Keep the hard latch on
    // interruption, unknown microphone state or a live recording.
    private func finishDraft(_ reason:String) {
        guard (phase == .settling || phase == .ready), !pcm, virtual != 0,
              CheckVirtual()==virtual, HAL.consumer(virtual) == .idle else {
            abort("未能确认听写结束",stopKey:false);return
        }
        finishedAtClick=Target.leftClicks
        logEvent("draft_kept",["reason":reason])
        reset()
        showStandby()
    }
    func abort(_ reason:String,stopKey:Bool=true){
        guard phase != .idle else{return}
        let was=phase
        holdReason=reason
        latch.trip()
        phase = .idle
        stopFeed()
        var needsStop=false
        if (was == .recording || was == .opening) && virtual != 0 && CheckVirtual()==virtual && HAL.consumer(virtual) == .weType {
            needsStop = !(stopKey && activeTarget?.press(.stop,expires:elapsed+0.24)==true)
        }
        logEvent("cancel",["reason":reason,"stage":was.rawValue])
        reset()
        logEvent("locked")
        if needsStop {message("待恢复","请先手动结束听写，再点「恢复使用」","pause.circle",4,.systemOrange)}
        else {showLock(4)}
    }
    func measure(){
        let m=LabSnapshot()
        total+=Int(m.ok);errors+=Int(m.invalid+m.submitErrors)
        lastMeter=elapsed
        if m.ok>0 {lastAudio=elapsed}
    }
    func stopFeed(){
        guard pcm else{return}
        LabStop();pcm=false;measure()
        logEvent("pcm_off",["frames":total,"errors":errors])
    }
    // Revalidate before acting on a pulse, even between periodic checks.
    // A HAL restart can replace a device while the Bluetooth link stays up.
    func verifyLink()->Bool {
        guard authorized(),virtual != 0,CheckVirtual()==virtual else {
            closeLink("permission_or_driver");lease.restore();return false
        }
        guard let r=route,r.ok else {
            closeLink("route_changed");lease.restore();return false
        }
        if lease.targetsDJI(r) {toggle();return false}
        guard r.state()["in.runningSomewhere"] == "0" else {
            closeLink("input_active");return false
        }
        return true
    }
    func linkHealthy()->Bool{
        guard connected,let r=route,r.ok,serial?.faults==faults,
              elapsed-lastPulse<0.85,!paused,!suspended,!leaving,
              r.state()["in.runningSomewhere"]=="0" else{return false}
        return true
    }
    func valid()->Bool{linkHealthy() && activeTarget?.matches()==true}
    func report(_ b:UInt8,_ t:Double){
        let previous=lastPulse;lastPulse=t
        guard connected,!paused,!leaving,!suspended else{return}
        if t-previous>=0.85 || elapsed-t>0.4 {
            discardContinuation()
            if phase != .idle {abort("状态延迟");return}
        }
        guard filter.receive(b,t,now:elapsed),!display.tracking else{return}
        guard !latch.locked else{logEvent("blocked_locked");showLock(3);return}
        guard t>=blockedUntil,verifyLink() else{return}
        logEvent("short_press",["stage":phase.rawValue])
        // A pulse can arrive between timer ticks. Never enqueue it for later.
        if continuous && phase == .settling {
            guard elapsed-entered<15,elapsed-entered>=0.45,
                  HAL.consumer(virtual) == .idle,valid(),let dst=activeTarget else{return}
            finishSegment(dst)
        }
        switch phase {
        case .idle:
            checkContinuation()
            guard authorized(),route?.ok==true,virtual != 0 else {
                message("设备未就绪","请检查蓝牙和系统权限","mic.slash",3,.systemOrange);return
            }
            guard HAL.consumer(virtual) == .idle else{
                discardContinuation()
                logEvent("rejected",["guard":"mic_busy"])
                message("麦克风被占用","请先结束已有的语音输入","mic.slash",3,.systemOrange);return
            }
            if let click=finishedAtClick,click==Target.leftClicks {
                logEvent("blocked_retry")
                message("请点输入框","上次听写已结束，点一下输入框再开始","cursorarrow.click")
                noticeUntil=elapsed+1.8
                return
            }
            let bound:Target
            let baseline:TextState
            if let old=continuation {
                guard old.target.matches(),old.target.mode == .continuous else {
                    discardContinuation();showStandby();return
                }
                bound=old.target
                if bound.manualOnly {baseline=bound.original}
                else {
                    guard let s=bound.snapshot(),s.safe else {
                        discardContinuation();showStandby();return
                    }
                    baseline=s
                }
                continuation=nil
            } else if let fresh=Target(benchOnly:benchOnly,mode:display.mode) {
                bound=fresh;baseline=fresh.original
                faults=serial?.faults ?? -1
            } else{
                if isWeChatBundle(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "") {
                    message("请先点击输入框","鼠标留在微信输入区，再按一下","cursorarrow.click",3.2,.systemOrange);return
                }
                message("未启动","请点一下普通输入框再试","exclamationmark.circle",2.6,.systemOrange);return
            }
            finishedAtClick=nil
            activeTarget=bound
            confirm=display.mode.allowsReturn(inChat:bound.manualOnly) ? Confirmation(base:baseline):nil
            if continuous {bound.forgetBaseline()}
            phase = .opening;entered=elapsed;total=0;errors=0
            utility=ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,reason:"用户主动语音输入")
            guard valid(),bound.press(.start,expected:baseline,expires:t+0.37) else{abort("输入框或快捷键不可用",stopKey:false);return}
            logEvent("start_key");menuStatus("正在准备","等菜单栏显示「收音中」再开口","mic")
        case .recording:
            guard valid(),HAL.consumer(virtual) == .weType,elapsed-lastAudio<0.7 else{abort("焦点或收音变化");return}
            stopFeed()
            guard total>30,errors==0,activeTarget?.press(.stop,expires:t+0.37)==true else{abort("未完成收音");return}
            logEvent("stop_key")
            phase = .settling;entered=elapsed
            if continuous {
                menuStatus("正在转写","等文字出现和「可继续」，再按一下接着说","ellipsis.bubble")
                return
            }
            menuStatus("正在转写",activeTarget?.manualOnly==true ? "微信请核对文字后手动发送":"请等菜单栏显示「确认文字」","ellipsis.bubble")
        case .ready:
            if elapsed-entered>=20,valid() {finishDraft("review_timeout");return}
            guard !continuous,activeTarget?.manualOnly==false, t>=visibleAt,valid(),let dst=activeTarget,revision==dst.revision,let current=dst.snapshot(),
                  confirm?.consume(current,stamp:t,now:elapsed,idle:HAL.consumer(virtual) == .idle,focus:dst.matches())==true,
                  dst.revision==revision,serial?.faults==faults,
                  dst.press(.confirm,expected:current,expires:t+0.38) else{abort("内容变化或确认过早");return}
            logEvent("return_key");reset()
            menuStatus("已按回车","本次输入完成","checkmark.circle",hold:1.6)
        case .opening where continuous: abort("启动期间再次按键")
        case .settling where activeTarget?.manualOnly==true: return
        case .opening,.settling:abort("确认过早")
        }
    }
    func tick(){
        if leaving{return}
        serial?.tick()
        if paused || suspended{return}
        if serial==nil {prepare();return}
        if elapsed>=nextMonitor {
            nextMonitor=elapsed+0.8
            guard verifyLink() else{return}
            // No polling of window contents or high-frequency Core Audio scans
            // between segments. Full identity is rechecked on the next press.
            checkContinuation()
            if continuation != nil && HAL.consumer(virtual) != .idle {discardContinuation()}
        }
        guard phase != .idle else{idleStatus();return}
        if elapsed<nextPoll {return};nextPoll=elapsed+0.085
        guard linkHealthy(),let dst=activeTarget else {abort("连接变化");return}
        guard dst.matches() else {
            // Manual sending has no pending Return. Finish quietly only if
            // the virtual input can also be confirmed idle.
            if phase == .settling && (continuous || dst.manualOnly) {finishDraft("focus_after_stop")}
            else {abort("焦点变化",stopKey:false)}
            return
        }
        let reader=HAL.consumer(virtual),age=elapsed-entered
        switch phase {
        case .opening:
            if reader == .weType {
                guard CheckVirtual()==virtual,LabStart(virtual)==1 else{abort("虚拟设备不可用");return}
                pcm=true;lastMeter=elapsed;lastAudio=elapsed
                phase = .recording;entered=elapsed
                logEvent("pcm_on",["WeType":true])
                menuStatus("收音中","再次短按对频键可停止收音","waveform.circle.fill")
            }else if reader == .other || age>4.5 {abort("请检查输入法麦克风设置")}
        case .recording:
            if reader != .weType || age>120 {abort("收音已结束或超时");return}
            if elapsed-lastMeter>0.24 {measure()}
            if errors>0 || elapsed-lastAudio>0.85 {abort("音频异常")}
        case .settling:
            if age>15 && reader == .idle {finishDraft("transcript_timeout");return}
            if age>15 || reader == .other {abort("未取得稳定转写");return}
            if continuous {
                if reader == .idle && age>=0.45 && elapsed-filter.accepted>=0.9 {
                    finishSegment(dst)
                }
                return
            }
            if dst.manualOnly {
                if reader == .idle && age>=0.45 {
                    logEvent("manual_finish");reset()
                    menuStatus("已停止","请在微信核对文字，手动发送","checkmark.circle",hold:3)
                }
                return
            }
            guard let current=dst.snapshot() else {abort("输入框不可读取");return}
            if confirm?.observe(current,at:elapsed,idle:reader == .idle)==true {
                visibleAt=Double.infinity;revision=dst.revision;phase = .ready;entered=elapsed
                logEvent("review")
            }
        case .ready:
            guard reader == .idle else{abort("麦克风状态变化");return}
            if age>=20 {finishDraft("review_timeout");return}
            guard let current=dst.snapshot() else {abort("输入框不可读取");return}
            if revision != dst.revision || current != confirm?.candidate {
                finishDraft("draft_edited");return
            }
            if age>=1.10 && !visibleAt.isFinite {
                visibleAt=elapsed;logEvent("can_return")
                menuStatus("确认文字","核对文字后可再按一下回车","return")
            }
        case .idle:break
        }
    }
}
