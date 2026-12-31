import Foundation

private let utc: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()
let origin = ProcessInfo.processInfo.systemUptime
var elapsed: Double {ProcessInfo.processInfo.systemUptime-origin}
func logEvent(_ kind:String, _ fields:[String:Any] = [:]) {
    guard kind != "status" else {return}
    if !diagnostics {
        guard args.contains("--startup-report"),elapsed<30,
              ["launch","output_lease","paired_target","opening","opened","ready","end"].contains(kind) else{return}
    }
    var row=fields
    row["event"]=kind
    row["ms"]=Int((elapsed*1000).rounded())
    row["utc"]=utc.string(from:Date())
    var data = try! JSONSerialization.data(withJSONObject:row, options:[.sortedKeys,.withoutEscapingSlashes])
    data.append(10)
    try? FileHandle.standardOutput.write(contentsOf:data)
}
