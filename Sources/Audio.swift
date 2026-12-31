// Core Audio HAL metadata only. Never opens a stream or registers an IOProc.
import Foundation
import CoreAudio

private let glob = kAudioObjectPropertyScopeGlobal
private let systemObject = AudioObjectID(kAudioObjectSystemObject)
private func number<T: FixedWidthInteger>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope = glob, _ initial: T = UInt32(0)) -> T? {
    var key = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
    var result = initial
    var size = UInt32(MemoryLayout<T>.size)
    guard AudioObjectHasProperty(id, &key), AudioObjectGetPropertyData(id, &key, 0, nil, &size, &result) == noErr else {return nil}
    return result
}
private func device(_ input: Bool) -> UInt32 {
    number(systemObject, input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice) ?? 0
}
private func deviceName(_ id: UInt32) -> String? {
    var address = AudioObjectPropertyAddress(mSelector:kAudioObjectPropertyName, mScope:glob, mElement:0)
    var cf: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout.size(ofValue: cf))
    guard id != 0, AudioObjectGetPropertyData(id,&address,0,nil,&size,&cf) == noErr else { return nil }
    return cf?.takeRetainedValue() as String?
}
final class Route {
    let name: String
    let input: UInt32
    let output: UInt32?
    init?() {
        input = device(true)
        guard let label = deviceName(input), label.range(of:"^DJI Mic Mini 2-[0-9A-Fa-f]{6}$",options:.regularExpression) != nil,
              number(input,kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBluetooth else {return nil}
        name = label
        let out = device(false)
        output = deviceName(out) == label ? out : nil
    }
    var ok: Bool {
        device(true) == input && number(input,kAudioDevicePropertyDeviceIsAlive) == 1 && deviceName(input) == name
    }
    func state() -> [String:String] {
        var result = [String:String]()
        for (isInput, id) in [(true,Optional(input)),(false,output)] {
            guard let id = id else {continue}
            let key = isInput ? "in." : "out."
            let scope = isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
            result[key+"default"] = String(device(isInput) == id)
            result[key+"alive"] = number(id,kAudioDevicePropertyDeviceIsAlive).map {String($0)} ?? "n/a"
            result[key+"runningSomewhere"] = number(id,kAudioDevicePropertyDeviceIsRunningSomewhere).map {String($0)} ?? "n/a"
            result[key+"rate"] = number(id,kAudioDevicePropertyNominalSampleRate,glob,UInt64(0)).map {String(Double(bitPattern:$0))} ?? "n/a"
            result[key+"mute"] = number(id,kAudioDevicePropertyMute,scope).map {String($0)} ?? "n/a"
            result[key+"volume"] = number(id,kAudioDevicePropertyVolumeScalar,scope).map {String(Float(bitPattern:$0))} ?? "n/a"
        }
        return result
    }
}

// An output lease exists only for the routes this process moved away from DJI.
// A change made by the user takes priority over restoration.
final class OutputLease {
    private let scopes=[kAudioHardwarePropertyDefaultOutputDevice,kAudioHardwarePropertyDefaultSystemOutputDevice]
    private var saved=[UInt32:UInt32]()
    private var name=""
    private var speaker:UInt32=0
    var changed:Bool{!saved.isEmpty}
    func targetsDJI(_ r:Route)->Bool {scopes.contains{deviceName(number(systemObject,$0) ?? 0)==r.name}}
    private func set(_ selector:UInt32,_ id:UInt32)->Bool {
        guard scopes.contains(selector) else{return false}
        var prop=AudioObjectPropertyAddress(mSelector:selector,mScope:glob,mElement:0)
        var v=id
        return AudioObjectSetPropertyData(systemObject,&prop,0,nil,4,&v)==noErr
    }
    // Query device capabilities, independent of model and UI language.
    static func builtInOutputs()->[UInt32] {
        HAL.items(systemObject,kAudioHardwarePropertyDevices).filter { id in
            let out = kAudioObjectPropertyScopeOutput
            return number(id,kAudioDevicePropertyTransportType)==kAudioDeviceTransportTypeBuiltIn &&
                number(id,kAudioDevicePropertyDeviceIsAlive)==1 &&
                number(id,kAudioDevicePropertyDeviceCanBeDefaultDevice,out)==1 &&
                !HAL.items(id,kAudioDevicePropertyStreams,out).isEmpty
        }
    }
    func acquire(_ r:Route)->Bool {
        guard r.ok else{return false}
        if !targetsDJI(r){return true}
        if changed {return false}
        let choices=Self.builtInOutputs()
        guard choices.count==1 else{return false}
        name=r.name;speaker=choices[0]
        for scope in scopes {
            if let id=number(systemObject,scope),deviceName(id)==name {saved[scope]=id}
        }
        for scope in scopes {
            if let id=saved[scope],number(systemObject,scope)==id,!set(scope,speaker) {restore();return false}
        }
        logEvent("output_lease",["routes":saved.count])
        return true
    }
    func restore(){
        if !changed{return}
        let original=saved
        for _ in 0..<3 {
            for s in scopes {
                guard let old=original[s],number(systemObject,s)==speaker,deviceName(old)==name else{continue}
                _=set(s,old)
                Thread.sleep(forTimeInterval:0.1)
            }
            if original.allSatisfy({number(systemObject,$0.key) != speaker}) {break}
        }
        logEvent("output_restored",["verified":original.allSatisfy{number(systemObject,$0.key)==$0.value}])
        saved.removeAll()
    }
}
