import Foundation
import CoreAudio
import ApplicationServices
import AppKit

enum Consumer:String { case idle, weType, other, unknown }
enum HAL {
    static func items(_ id:UInt32, _ selector:UInt32, _ scope:UInt32=kAudioObjectPropertyScopeGlobal)->[UInt32] {
        var a=AudioObjectPropertyAddress(mSelector:selector,mScope:scope,mElement:0)
        var n:UInt32=0
        guard AudioObjectGetPropertyDataSize(id,&a,0,nil,&n)==0,n>0,n%4==0 else{return []}
        var array=[UInt32](repeating:0,count:Int(n/4))
        guard AudioObjectGetPropertyData(id,&a,0,nil,&n,&array)==0 else {return []}
        return Array(array.prefix(Int(n/4)))
    }
    static func bundle(_ id:UInt32)->String? {
        var a=AudioObjectPropertyAddress(mSelector:kAudioProcessPropertyBundleID,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
        var b:Unmanaged<CFString>?
        var n=UInt32(MemoryLayout.size(ofValue:b))
        guard AudioObjectGetPropertyData(id,&a,0,nil,&n,&b)==0 else{return nil}
        return b?.takeRetainedValue() as String?
    }
    static func consumer(_ d:UInt32)->Consumer {
        guard let running=items(d,kAudioDevicePropertyDeviceIsRunningSomewhere).first else{return .unknown}
        guard running==1 else{return .idle}
        var found=false
        for p in items(UInt32(kAudioObjectSystemObject),kAudioHardwarePropertyProcessObjectList) {
            guard items(p,kAudioProcessPropertyIsRunningInput).first==1,
                  items(p,kAudioProcessPropertyDevices,kAudioObjectPropertyScopeInput).contains(d) else {continue}
            let id=bundle(p) ?? ""
            if id=="com.tencent.inputmethod.wetype" || id.hasPrefix("com.tencent.inputmethod.wetype.") {found=true;continue}
            if let raw=items(p,kAudioProcessPropertyPID).first,
               let url=NSRunningApplication(processIdentifier:pid_t(raw))?.executableURL,
               url.path.hasPrefix("/Library/Input Methods/WeType.app/Contents/") {found=true;continue}
            return .other
        }
        return found ? .weType:.unknown
    }
}
