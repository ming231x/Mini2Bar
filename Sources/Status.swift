// Independent streaming implementation of the Mini 2 status format documented by
// conradwhitmore/DJI-Mic-Bridge (MIC-MINI-2-KEY-EVENTS.md, sections 2 and 8).
import Darwin
// Keep at most one packet until the closing sentinel validates. No payload logging.
struct StatusExtractor {
    private var pos = -1, word = 0, end = 0, count = 0
    private var blockOK = false, expected = 0, sum = 0
    private var tag:UInt8=0, side:UInt8=0, seq:UInt8=0
    private var pending:[(UInt8,UInt8,UInt8,Bool,[UInt8])] = []
    private var payload=[UInt8]()
    private var status:[UInt8]=[]
    private var last:UInt8?, lastSide:UInt8?
    private(set) var bytes=0, packets=0, badPackets=0, blocks=0, badBlocks=0, gaps=0, repeats=0, reports=0, badChecks=0
    static func check(_ payload:ArraySlice<UInt8>)->UInt8 {
        var c:UInt8=0x77
        for b in payload {
            c ^= b
            for _ in 0..<8 {c=(c>>1) ^ ((c & 1)==1 ? 0x8c:0)}
        }
        return c
    }
    private mutating func push(_ kind:UInt8,_ b:UInt8,_ sequence:UInt8,_ ok:Bool,_ payload:[UInt8],_ stamp:UInt64)->UInt8? {
        blocks+=1
        guard ok else {badBlocks+=1;status.removeAll();last=nil;return nil}
        if kind==0x10 {
            if sequence==last && b==lastSide {repeats+=1;return nil}
            if let old=last,sequence != old &+ 1 {gaps+=1;status.removeAll()}
            last=sequence;lastSide=b
            if payload.count==111 {payload.withUnsafeBufferPointer {LabDecode($0.baseAddress,stamp)}}
        }
        status.append(b)
        while !status.isEmpty && status[0] != 0x55 {status.removeFirst()}
        guard status.count==22 else {return nil}
        let f=status
        guard f[1]==22,f[2]==5,f[4]==25,f[5]==0,f[6]==0,f[7]==1,
              Int(f[3]) == (f[4...].reduce(0){$0+Int($1)} & 63),
              Self.check(f[10...])==f[9],f[12]<=1 else {
            badChecks+=1;status.removeFirst();return nil
        }
        reports+=1;status.removeAll(keepingCapacity:true)
        return f[12]
    }
    mutating func consume(_ data:UnsafeRawBufferPointer, receive:(UInt8)->Void) {
        let stamp=mach_absolute_time()
        bytes+=data.count
        for b in data {
            if pos == -1 {if b==0xaa {pos=0};continue}
            if pos==0 {word=Int(b)<<8;pos=1;continue}
            if pos==1 {
                word+=Int(b);count=word>>10;end=2+count*125+(word&1023)
                if count>8 {badPackets+=1;pos = -1;status.removeAll();last=nil;continue}
                pos=2;pending.removeAll(keepingCapacity:true);continue
            }
            if pos==end {
                pos = -1
                if b==0xa5 {
                    packets+=1
                    for (k,x,n,v,pcm) in pending {
                        if let capture=push(k,x,n,v,pcm,stamp) {receive(capture)}
                    }
                } else {badPackets+=1;status.removeAll();last=nil}
                pending.removeAll(keepingCapacity:true)
                continue
            }
            if pos<2+125*count {
                let off=(pos-2)%125
                // Include each byte in the outer 6-bit sum before committing a frame.
                if off>=10 {sum=(sum+Int(b))&63}
                switch off {
                case 6: blockOK=b==0x55
                case 7: blockOK=blockOK && b==0x77
                case 8: blockOK=blockOK && b==5
                case 9: sum=0;expected=Int(b&63);blockOK=blockOK && b>>6==1
                case 10: tag=b;blockOK=blockOK && (b==0x10 || b==0x20)
                case 11: side=b
                case 12: seq=b;payload=[]
                case 13...123: payload.append(b)
                case 124: pending.append((tag,side,seq,blockOK && expected==sum,payload));payload=[]
                default: break
                }
            }
            pos+=1
        }
    }
    var summary:[String:Int] {
        ["bytes":bytes,"packets":packets,"badPackets":badPackets,"blocks":blocks,"badBlocks":badBlocks,
         "sequenceGaps":gaps,"duplicates":repeats,"reports":reports,"badStatus":badChecks]
    }
}
