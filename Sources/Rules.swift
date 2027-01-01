import Foundation
import CoreGraphics

struct PulseFilter {
    var low=false, previous=0.0, accepted = -100.0
    mutating func receive(_ bit:UInt8,_ t:Double,now:Double)->Bool {
        let trigger=low && bit==1 && t>=previous && t-previous<0.6 && now>=t && now-t<0.32 && t-accepted>=0.9
        low=bit==0 && t>=previous;previous=t
        if trigger {accepted=t}
        return trigger
    }
}
struct TextState:Equatable {
    let value:String
    let caret:Int
    let selection:Int
    let marked:Bool
    var safe:Bool {
        let n=value.utf16.count
        return n<=16384 && caret>=0 && caret<=n && selection==0 && !marked
    }
    static func ==(a:Self,b:Self)->Bool {
        a.caret==b.caret && a.selection==b.selection && a.marked==b.marked && a.value.utf16.elementsEqual(b.value.utf16)
    }
    func isInsertion(over base:TextState)->Bool {
        guard base.safe,safe else{return false}
        let old=Array(base.value.utf16), new=Array(value.utf16)
        let length=new.count-old.count
        guard length>0,length<=4096,caret==base.caret+length,
            old[..<base.caret].elementsEqual(new[..<base.caret]),
            old[base.caret...].elementsEqual(new[caret...]) else{return false}
        let insert=String(decoding:new[base.caret..<caret],as:UTF16.self)
        return !insert.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
               insert.rangeOfCharacter(from:.controlCharacters)==nil &&
               !insert.contains("\u{2028}") && !insert.contains("\u{2029}")
    }
}

struct Confirmation {
    let base:TextState
    var candidate:TextState?
    var lastChange=0.0
    var allowedSince:Double?
    var sealed=false
    mutating func observe(_ s:TextState,at t:Double,idle:Bool)->Bool {
        guard !sealed,allowedSince==nil else{return false}
        guard idle,s.isInsertion(over:base) else {candidate=nil;lastChange=t;return false}
        if candidate != s {candidate=s;lastChange=t;return false}
        guard t-lastChange>=1.55 else{return false}
        allowedSince=t;return true
    }
    mutating func consume(_ s:TextState,stamp:Double,now:Double,idle:Bool,focus:Bool)->Bool {
        guard !sealed else{return false}
        sealed=true
        guard let a=allowedSince,focus,idle,stamp-a>=0.85,now-a<20,now>=stamp,now-stamp<0.38,
              candidate==s,s.isInsertion(over:base) else{return false}
        return true
    }
}

// After an interrupted session no new pulse can become a start or a Return.
// This lock survives reconnect, sleep and pause until a deliberate menu action.
struct SafetyLatch {
    private(set) var locked=false
    mutating func trip(){locked=true}
    mutating func resume(idle:Bool)->Bool {
        guard locked,idle else{return false}
        locked=false
        return true
    }
}

func isWeChatBundle(_ id:String)->Bool {
    id.caseInsensitiveCompare("com.tencent.xinWeChat") == .orderedSame
}

struct ChatPanel {
    let number:UInt32
    let bounds:CGRect
    static func match(_ list:[ChatPanel],focus:CGRect?)->ChatPanel? {
        let viable=list.filter { $0.bounds.width>=410 && $0.bounds.height>=320 }
        if let focus {
            guard focus.width>=410,focus.height>=320 else{return nil}
            let matches=viable.filter {
                abs($0.bounds.midX-focus.midX)<12 && abs($0.bounds.midY-focus.midY)<28 &&
                abs($0.bounds.width-focus.width)<24 && abs($0.bounds.height-focus.height)<56
            }
            // A contradictory focus is different from absent AX geometry.
            return matches.count==1 ? matches[0]:nil
        }
        // Only fall back to a unique large window if geometry was unavailable.
        return viable.count==1 ? viable.first:nil
    }
}

enum DictationMode:String {
    case continuous, review
    static let preference="dictationMode"
    static func load(_ defaults:UserDefaults = .standard)->Self {
        // Only an explicit choice can enable the legacy Return path.
        Self(rawValue:defaults.string(forKey:preference) ?? "") ?? .continuous
    }
    func save(_ defaults:UserDefaults = .standard) {
        defaults.set(rawValue,forKey:Self.preference)
    }
    func allowsReturn(inChat:Bool)->Bool { self == .review && !inChat }
}

// One click can bind one WeChat window. Only the existing validated binding
// can span multiple segments in continuous mode; it cannot be recreated.
struct ComposerClick {
    private(set) var previous:UInt32?
    mutating func claim(serial:UInt32,age:Double,window:CGRect,pointer:CGPoint)->Bool {
        guard previous != serial,age>=0,age<=25,window.width>=410,window.height>=320,
              window.contains(pointer),
              pointer.x >= window.minX+min(315,window.width*0.34),
              pointer.y >= window.maxY-min(285,window.height*0.41) else{return false}
        previous=serial
        return true
    }
}
