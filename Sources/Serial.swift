import Foundation
import CoreBluetooth
import IOBluetooth

final class Serial:NSObject,CBCentralManagerDelegate,IOBluetoothRFCOMMChannelDelegate {
    private var auth:CBCentralManager?
    private var device:IOBluetoothDevice?
    private var channel:IOBluetoothRFCOMMChannel?
    private let route:Route
    private var decoder=StatusExtractor()
    private var deadline=Double.infinity, lastReport=0.0
    private var closing=false, done=false, opened=false, queried=false, began=false, shown=false
    private let lock=NSLock()
    private var receiving=true
    private func endReception() {
        lock.lock();receiving=false;lock.unlock()
    }
    private var last:UInt8?
    private var index=0, high=0, rising=0
    private var result=""
    // Optional pilot hook. The transport remains read-only.
    var statusSink:((UInt8,Double)->Void)?
    var faults:Int {
        lock.lock();defer{lock.unlock()}
        return decoder.badBlocks+decoder.gaps+decoder.badPackets+decoder.badChecks
    }
    private let ready:()->Void, end:(String)->Void
    init(_ r:Route, ready:@escaping()->Void, end:@escaping(String)->Void) {
        self.route=r; self.ready=ready; self.end=end
        super.init()
    }
    func start() {
        deadline=elapsed+100
        auth=CBCentralManager(delegate:self,queue:.main,options:[CBCentralManagerOptionShowPowerAlertKey:false])
    }
    func centralManagerDidUpdateState(_ c:CBCentralManager) {
        logEvent("central",["state":c.state.rawValue,"auth":CBManager.authorization.rawValue])
        if c.state == .resetting || c.state == .unknown {return}
        guard c.state == .poweredOn,CBManager.authorization == .allowedAlways else {stop("bluetooth_unavailable");return}
        if began || closing || done {return}
        began=true
        let matches=(IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter{ d in
            guard d.name==route.name,d.isConnected(),d.isPaired(),let addr=d.addressString else {return false}
            let compact=addr.filter{$0.isHexDigit}.uppercased()
            return compact.count==12 && compact.hasSuffix(route.name.suffix(6).uppercased())
        }
        logEvent("paired_target",["matches":matches.count])
        guard matches.count==1,let match=matches.first,route.ok else {stop("no_unique_target");return}
        device=match
        selectPort()
    }
    func selectPort() {
        guard let d=device,route.ok,d.isConnected(),d.name==route.name,
              let uuid=IOBluetoothSDPUUID(uuid16:0x1101) else {stop("target_unavailable");return}
        let services=(d.services as? [IOBluetoothSDPServiceRecord] ?? []).filter{$0.hasService(from:[uuid])}
        var port:BluetoothRFCOMMChannelID=0
        let valid=services.count==1 && services[0].getRFCOMMChannelID(&port)==kIOReturnSuccess && port==12
        logEvent("service",["SPP_records":services.count,"channel":Int(port),"valid":valid,"refreshed":queried])
        if services.isEmpty && !queried {
            queried=true;deadline=elapsed+8
            let rc=d.performSDPQuery(nil)
            guard rc==kIOReturnSuccess else {stop("SDP_unavailable");return}
            DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in
                if let s=self,!s.closing,!s.done {s.selectPort()}
            }
            return
        }
        guard valid, route.ok else {stop("no_unique_standard_SPP12");return}
        guard route.state()["in.runningSomewhere"]=="0" else {stop("input_in_use");return}
        deadline=elapsed+10
        logEvent("opening",["port":12,"readOnly":true])
        var pending:IOBluetoothRFCOMMChannel?
        let rc=d.openRFCOMMChannelAsync(&pending,withChannelID:port,delegate:self)
        if channel==nil {channel=pending}
        if rc != kIOReturnSuccess {stop("open_rc_\(rc)")}
    }
    func rfcommChannelOpenComplete(_ port:IOBluetoothRFCOMMChannel!,status:IOReturn) {
        DispatchQueue.main.async { [self] in
            guard !closing,!done else {_ = port?.close();return}
            guard status==kIOReturnSuccess,let p=port else {stop("open_failed_\(status)");return}
            channel=p;opened=true
            deadline=elapsed+10
            logEvent("opened",["mtu":Int(p.getMTU())])
        }
    }
    func rfcommChannelData(_ port:IOBluetoothRFCOMMChannel!, data ptr:UnsafeMutableRawPointer!,length:Int) {
        guard let ptr,length>0,length<=65536 else {return}
        lock.lock();defer{lock.unlock()}
        // A late delegate callback must not decode into a later session.
        guard receiving else{return}
        // Process in place. Dispatch only the verified 0/1 status and time.
        let t=elapsed
        decoder.consume(UnsafeRawBufferPointer(start:ptr,count:length)) { [weak self] flag in
            DispatchQueue.main.async { [weak self] in self?.report(flag,t) }
        }
    }
    private func report(_ flag:UInt8,_ time:Double) {
        if closing || done {return}
        lock.lock();let live=receiving;lock.unlock()
        guard live else{return}
        index+=1
        let gap=time-lastReport
        if flag==1 {high+=1}
        if last==0 && flag==1 && gap<0.6 {rising+=1}
        logEvent("status",["n":index,"capture":Int(flag),"receivedMs":Int((time*1000).rounded())])
        last=flag;lastReport=time
        statusSink?(flag,time)
        if !shown && index>=8 && opened && flag==0 {
            shown=true
            logEvent("ready",["mode":"SPP12"])
            ready()
        }
    }
    func rfcommChannelClosed(_ port:IOBluetoothRFCOMMChannel!) {
        endReception()
        DispatchQueue.main.async { [self] in
            if !closing {result="channel_closed_early"}
            complete("closed_callback")
        }
    }
    func tick() {
        if done {return}
        if closing {if elapsed>deadline {complete("close_timeout")};return}
        if !route.ok {stop("route_changed");return}
        if shown {
            if elapsed-lastReport>3.5 {stop("stream_stalled")}
        } else if elapsed>=deadline {stop(opened ? "no_stable_valid_status":"timeout")}
    }
    func stop(_ why:String) {
        if done || closing {return}
        result=why;closing=true;endReception()
        guard let p=channel else {complete("no_channel");return}
        deadline=elapsed+6
        let rc=p.close()
        logEvent("closing",["rc":rc,"why":why])
        if !p.isOpen() {complete("closed_state")}
    }
    private func complete(_ how:String) {
        if done {return}
        done=true
        lock.lock();let stats=decoder.summary;lock.unlock()
        logEvent("end",["why":result,"cleanup":how,"opened":opened,"reportsDelivered":index,
            "highFrames":high,"rising":rising,"stats":stats,"originalInput":route.ok])
        end(result)
    }
}
