import AppKit
import CoreBluetooth
import ApplicationServices
let args=Set(CommandLine.arguments)
let diagnostics=args.contains("--diagnostics")
let app=NSApplication.shared
let epoch=origin
app.setActivationPolicy(.accessory)
signal(SIGPIPE,SIG_IGN)

func authorized()->Bool {
    CBManager.authorization == .allowedAlways && AXIsProcessTrusted() && CGPreflightPostEventAccess()
}
final class Grant:NSObject,CBCentralManagerDelegate {
    var central:CBCentralManager?
    var requested=false
    func request(){
        requested=false
        if CBManager.authorization == .allowedAlways {askControl();return}
        central=CBCentralManager(delegate:self,queue:.main,options:[CBCentralManagerOptionShowPowerAlertKey:false])
    }
    func centralManagerDidUpdateState(_ c:CBCentralManager) {
        if c.state == .resetting || c.state == .unknown {return}
        if CBManager.authorization == .allowedAlways {askControl()}
    }
    func askControl(){
        guard !requested,!authorized() else{return}
        requested=true
        var options:[String:Any]=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true]
        if #available(macOS 27.3,*) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String]=kAXTrustedCheckTargetAllApplications as String
        }
        _=AXIsProcessTrustedWithOptions(options as CFDictionary)
        logEvent("permissions_requested")
    }
}
let grant=Grant()
func requestPermissions(){grant.request()}
// A probe must never fall through to permission prompts or the resident app.
if args.contains("--check") {
    let driver=CheckVirtual() != 0
    let bt=CBManager.authorization
    let ax=AXIsProcessTrusted(),post=CGPreflightPostEventAccess()
    let perm=bt == .allowedAlways && ax && post
    let route=Route()
    let inputOK=route?.ok==true
    let idle=route?.state()["in.runningSomewhere"]=="0"
    let clear=route.map { !OutputLease().targetsDJI($0) } ?? false
    let fields:[String:Any]=["bt":bt.rawValue,"ax":ax,"post":post,"driver":driver,
        "mode":DictationMode.load().rawValue,"djiInput":inputOK,"inputIdle":idle,"outputClear":clear]
    let data=try JSONSerialization.data(withJSONObject:fields,options:.sortedKeys)
    print(String(decoding:data,as:UTF8.self))
    exit(!perm ? 2 : !driver ? 3 : !(inputOK && idle && clear) ? 4 : 0)
}
if args.contains("--authorize"){
    requestPermissions()
    var prev=""
    let poll=Timer(timeInterval:0.5,repeats:true){_ in
        let status="\(CBManager.authorization.rawValue) \(AXIsProcessTrusted()) \(CGPreflightPostEventAccess())"
        if prev != status {logEvent("permission",["bt":CBManager.authorization.rawValue,"ax":AXIsProcessTrusted(),"post":CGPreflightPostEventAccess(),"driver":CheckVirtual() != 0]);prev=status}
        if authorized() || elapsed>150{exit(authorized() ? 0:2)}
    }
    RunLoop.main.add(poll,forMode:.common);app.run();exit(0)
}
guard let bid=Bundle.main.bundleIdentifier,
      !NSRunningApplication.runningApplications(withBundleIdentifier:bid).contains(where:{$0.processIdentifier != getpid() && !$0.isTerminated}) else{logEvent("another_copy");exit(2)}
final class Agent:NSObject,NSApplicationDelegate {
    var control:Control?
    var loop:Timer?
    func applicationDidFinishLaunching(_ notification:Notification){
        let c=Control();control=c
        logEvent("launch",["bench":c.benchOnly,"mode":c.display.mode.rawValue])
        let t=Timer(timeInterval:0.05,repeats:true){_ in c.tick()}
        loop=t;RunLoop.main.add(t,forMode:.common)
        if !authorized(){requestPermissions()}
        c.tick()
    }
    func applicationWillTerminate(_ note:Notification){loop?.invalidate();control?.terminate()}
}
let delegate=Agent()
app.delegate=delegate
let sources=[SIGINT,SIGTERM,SIGHUP].map {n -> DispatchSourceSignal in
    signal(n,SIG_IGN)
    let src=DispatchSource.makeSignalSource(signal:n,queue:.main)
    src.setEventHandler {NSApp.terminate(nil)}
    src.resume()
    return src
}
app.run()
