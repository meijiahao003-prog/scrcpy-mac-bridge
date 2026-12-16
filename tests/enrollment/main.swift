import Foundation
import CryptoKit

// Fixture-only dependencies. No ADB binary, network interface or personal home directory.
func digest(_ text:String) -> String { ClientKeys.hexDigest(Data(text.utf8)) }
let fixtureIP = ["192","168","4","7"].joined(separator:".")
func privateIP(_ text:String) -> Bool { text == fixtureIP }
let fs = FileManager.default
let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try fs.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
defer { try? fs.removeItem(at:root) }
let apk = ["Yuehan.apk","Yuehan-Notifications.apk"]
for name in apk { try Data(name.utf8).write(to:root.appendingPathComponent(name)) }
let deviceID = UUID().uuidString
let line = deviceID + " device usb:42 product:example transport_id:9"
let addr = "tcp:example device product:example transport_id:6"
func reject(_ code:() throws -> Void) {
    do { try code(); fatalError("Invalid setup accepted") } catch {}
}
for bad in ["",addr,line+"\n"+line,line.replacingOccurrences(of:"device ",with:"unauthorized ")] {
    reject { _ = try Enrollment.cable(bad) }
}
let chosen = try Enrollment.cable(line+"\n"+addr)
precondition(chosen.0 == deviceID && chosen.1 == "9")
for bad in ["Broadcast completed: result=0","Broadcast completed: result=3, data=\"locked\"",""] {
    reject { _ = try Enrollment.response(bad) }
}

let home = root.appendingPathComponent("new user")
var missing = Set(apk), installs = 0, writes = 0, verified = 0
var blocked = true, cut = false, corrupt = false, wrongDevice = false
var server = digest("example server")
var publicValues = Set<String>()
func simulate(_ args:[String], _ timeout:Double) -> String {
    if args == ["devices","-l"] { return line+"\n"+addr }
    precondition(Array(args.prefix(2)) == ["-t","9"])
    let cmd = Array(args.dropFirst(2))
    if cmd == ["get-serialno"] { return deviceID }
    if cmd == ["shell","getprop","ro.serialno"] { return wrongDevice ? "other" : deviceID }
    if cmd == ["shell","getprop","ro.build.version.sdk"] { return "31" }
    if cmd == ["shell","am","get-current-user"] { return "0" }
    if cmd == ["shell","ip","-o","-4","addr","show","wlan0"] { return "2: wlan0 inet " + fixtureIP + "/24" }
    if cmd.first == "install" {
        precondition(cmd.contains("-r") && !cmd.contains("-d"))
        installs += 1
        missing.remove(URL(fileURLWithPath:cmd.last!).lastPathComponent)
        return "Success"
    }
    if cmd.starts(with:["shell","pm","path"]) {
        let index = cmd.last == "local.scrcpy.secure" ? 0 : 1
        return missing.contains(apk[index]) ? "" : "package:/data/app/~~abc==/app-" + String(index) + "/base.apk"
    }
    if cmd.starts(with:["shell","sha256sum"]) {
        let index = cmd.last!.contains("app-0") ? 0 : 1
        return (corrupt ? digest("wrong") : digest(apk[index])) + "  /test"
    }
    precondition(cmd.starts(with:["shell","am","broadcast","--user","0","--include-stopped-packages"]))
    let idx = cmd.firstIndex(of:"--es")!
    let tls = cmd[idx+1] == "tls"
    let pkg = tls ? "local.scrcpy.secure" : "local.scrcpy.phone"
    precondition(cmd.contains(pkg+".PAIR") && cmd.contains(pkg+"/.PairReceiver"))
    if tls { precondition(Binding.valid(cmd[idx+2])) }
    else { precondition(Data(base64Encoded:cmd[idx+2])?.count == 91) }
    publicValues.insert(cmd[idx+2])
    if cmd.suffix(3) == ["--ez","check","true"] {
        verified += 1
        if !tls && blocked { return "Broadcast completed: result=2, data=\"conflict\"" }
    } else {
        precondition(verified >= 2)
        writes += 1
        if !tls && cut { return "" }
    }
    return "Broadcasting: Intent { ... }\nBroadcast completed: result=-1, data=\"" + (tls ? server : "paired") + "\""
}
let flow = Enrollment(home:home,resources:root,command:simulate,gateway:{_ in digest("gateway")},progress:{_ in})
wrongDevice = true
reject { _ = try flow.enroll() }
precondition(installs == 0)
wrongDevice = false
corrupt = true
reject { _ = try flow.enroll() }
precondition(writes == 0 && verified == 0)
corrupt = false
reject { _ = try flow.enroll() }
precondition(installs == 2 && verified == 2 && writes == 0 && TunnelTrust.binding(in:home) == nil)
blocked = false
cut = true
reject { _ = try flow.enroll() }
precondition(writes == 2 && TunnelTrust.binding(in:home) == nil)
cut = false
let ip = try flow.enroll()
let binding = TunnelTrust.binding(in:home)
precondition(ip == fixtureIP && binding?.certificate == server && binding?.phone == digest(deviceID))
_ = try flow.enroll()
precondition(installs == 2 && writes == 6 && publicValues.count == 2)
server = digest("changed")
reject { _ = try flow.enroll() }
precondition(writes == 6 && TunnelTrust.binding(in:home) == binding)
let another = root.appendingPathComponent("another user")
try fs.createDirectory(at:another,withIntermediateDirectories:false)
let fresh = try ClientKeys.prepare(another)
precondition(!publicValues.contains(fresh.notify) && !publicValues.contains(fresh.tls))
print("USB setup fixtures passed: identity separation, installation, digest checks, conflict, retry and certificate change")
