// Synthetic blocks only. The sample sink never touches a decoder, device or app.
import Darwin

var payloads=0
func LabDecode(_ bytes:UnsafePointer<UInt8>?,_ stamp:UInt64) {payloads+=1}
func check(_ ok:Bool,_ label:String) {precondition(ok,label);print("PASS",label)}

func frame(_ bit:UInt8)->[UInt8] {
    var f:[UInt8]=[0x55,22,5,0,25,0,0,1,0,0,0,0,bit]
    f += Array(repeating:0,count:9)
    f[9]=StatusExtractor.check(f[10...])
    f[3]=UInt8(f[4...].reduce(0){$0+Int($1)} & 63)
    return f
}

func block(_ b:UInt8,_ seq:UInt8)->[UInt8] {
    var a=[UInt8](repeating:0,count:125)
    a[6]=0x55;a[7]=0x77;a[8]=5;a[10]=0x10;a[11]=b;a[12]=seq
    a[9]=0x40 | UInt8(a[10...].reduce(0){$0+Int($1)} & 63)
    return a
}

func packets(_ bytes:[UInt8],_ start:UInt8=0)->[UInt8] {
    var data=[UInt8]()
    for i in stride(from:0,to:bytes.count,by:5) {
        let n=min(5,bytes.count-i)
        data += [0xaa,UInt8(n<<2),0]
        for j in i..<(i+n) {
            data += block(bytes[j],start &+ UInt8(j))
        }
        data.append(0xa5)
    }
    return data
}

var decoder=StatusExtractor(),reported=[UInt8]()
func feed(_ input:[UInt8]){
    input.withUnsafeBytes { raw in decoder.consume(raw) {reported.append($0)} }
}
let pair=packets(frame(0)+frame(1),243)
for byte in pair {feed([byte])}
check(reported==[0,1] && decoder.gaps==0 && payloads==44,"fragmented status and sequence wrap")
decoder=StatusExtractor();reported=[];payloads=0
feed(Array(pair.prefix(628)))
check(reported.isEmpty && payloads==0,"no callback before closing sentinel")
feed([0])
check(decoder.badPackets==1 && payloads==0,"bad sentinel discards audio and status")
var bad=packets(frame(1))
bad[3+9] ^= 1
feed(bad)
check(reported.isEmpty && decoder.badBlocks==1,"corrupt block never reports a press")
decoder=StatusExtractor()
var badStatus=frame(1)
badStatus[9] ^= 1
badStatus[3]=UInt8(badStatus[4...].reduce(0){$0+Int($1)} & 63)
feed(packets(badStatus))
check(reported.isEmpty && decoder.badChecks==1,"status checksum rejected")
feed(packets(frame(2),22))
check(reported.isEmpty && decoder.badChecks==2,"invalid button value rejected")
feed(packets(frame(0),44))
check(reported==[0],"recover at next valid status")
decoder=StatusExtractor();reported=[]
feed(packets(Array(frame(1).prefix(10))))
feed(packets(Array(frame(1).suffix(12)),11))
check(reported.isEmpty && decoder.gaps==1,"gap cannot stitch an artificial press")
