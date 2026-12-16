import Foundation
import CryptoKit

struct SetupError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// Keep signing independent of device enrollment. Generate each user's two
// keys once, even if installation or authorization is interrupted halfway.
struct ClientKeys {
    let tls: String
    let notify: String
    static func check(_ folder: URL) throws -> ClientKeys {
        let der = folder.appendingPathComponent("link-client.der")
        let pair = folder.appendingPathComponent("pair.p256")
        guard TunnelTrust.identity(at:folder) != nil,
              let attrs = try? FileManager.default.attributesOfItem(atPath:pair.path),
              let mode = attrs[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0,
              let data = try? Data(contentsOf:der),
              let bytes = try? Data(contentsOf:pair),
              let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation:bytes) else {
            throw SetupError("本机配对密钥不完整，未替换。请检查文件权限并从自己的备份恢复。")
        }
        return ClientKeys(tls:hexDigest(data),notify:key.publicKey.derRepresentation.base64EncodedString())
    }
    static func hexDigest(_ data: Data) -> String {
        SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }
    static func prepare(_ base: URL) throws -> ClientKeys {
        let fs = FileManager.default
        let folder = base.appendingPathComponent("identity",isDirectory:true)
        if fs.fileExists(atPath:folder.path) { return try check(folder) }
        guard !fs.fileExists(atPath:base.appendingPathComponent("binding.json").path) else {
            throw SetupError("本机缺少与原手机匹配的密钥，已停止。请先恢复配对资料。")
        }
        let temp = base.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fs.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fs.removeItem(at:temp) }
        func save(_ name:String, _ data:Data) throws {
            let url = temp.appendingPathComponent(name)
            try data.write(to:url,options:.withoutOverwriting)
            try fs.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        }
        try save("pair.p256",P256.KeyAgreement.PrivateKey().rawRepresentation)
        try save("link-client.pem",Data(P256.Signing.PrivateKey().pemRepresentation.utf8))
        let task = Process()
        task.executableURL = URL(fileURLWithPath:"/usr/bin/openssl")
        task.arguments = ["req","-x509","-new","-sha256","-days","1825","-key",
                          temp.appendingPathComponent("link-client.pem").path,
                          "-subj","/CN=Local Mirror Client","-outform","DER","-out",
                          temp.appendingPathComponent("link-client.der").path]
        task.environment = ["PATH":"/usr/bin:/bin","LC_ALL":"C"]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw SetupError("无法创建本机证书。请检查 macOS 系统工具与磁盘空间。") }
        let keys = try check(temp)
        try fs.moveItem(at:temp,to:folder)
        return keys
    }
}

struct Enrollment {
    let home: URL
    let resources: URL
    let command: ([String],Double) -> String
    let gateway: (String) -> String?
    let progress: (String) -> Void

    // Select one physical transport, then pin all installation and pairing
    // operations to its transport ID. Unplugging must not select another phone.
    static func cable(_ list:String) throws -> (String,String) {
        let usb = list.split(whereSeparator:{$0.isNewline}).map { $0.split(whereSeparator:{$0.isWhitespace}) }
            .filter { $0.dropFirst(2).contains(where:{$0.hasPrefix("usb:")}) }
        guard usb.count == 1, let parts = usb.first, parts[1] == "device",
              !parts[0].contains(":"), let field = parts.first(where:{$0.hasPrefix("transport_id:")}),
              let number = UInt64(field.dropFirst("transport_id:".count)), number > 0 else {
            throw SetupError("请用数据线只连接一部手机，开启 USB 调试并解锁。确认手机上的授权属于这台 Mac，再重试。")
        }
        return (String(parts[0]),String(number))
    }

    static func response(_ line:String) throws -> String {
        guard let last = line.split(whereSeparator:{$0.isNewline}).last else {
            throw SetupError("手机没有返回配对结果。请保持解锁并检查 USB 授权。")
        }
        if last.hasPrefix("Broadcast completed: result=3") {
            throw SetupError("请先在手机上解锁，保持亮屏再重试配对。")
        }
        if last.hasPrefix("Broadcast completed: result=2") {
            throw SetupError("月涵或月涵通知已绑定其他 Mac。未替换已有绑定，请检查原设备。")
        }
        let prefix = "Broadcast completed: result=-1, data=\""
        guard last.hasPrefix(prefix),last.hasSuffix("\"") else {
            throw SetupError("手机未确认配对。请确认两个组件均可运行，并检查系统调试权限。")
        }
        return String(last.dropFirst(prefix.count).dropLast())
    }

    func enroll() throws -> String {
        let fs = FileManager.default
        try fs.createDirectory(at:home,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try fs.setAttributes([.posixPermissions:0o700],ofItemAtPath:home.path)
        let record = home.appendingPathComponent("binding.json")
        let old = TunnelTrust.binding(in:home)
        if old == nil && fs.fileExists(atPath:record.path) {
            throw SetupError("已有配对记录无法验证，未覆盖。请先从本机备份恢复。")
        }
        progress("正在检查 USB 授权和当前网络…")
        let (serial,transport) = try Self.cable(command(["devices","-l"],12))
        func device(_ args:[String], _ seconds:Double = 8) -> String {
            command(["-t",transport] + args,seconds)
        }
        func checkDevice() throws {
            guard device(["get-serialno"]) == serial,
                  device(["shell","getprop","ro.serialno"]) == serial,
                  device(["shell","am","get-current-user"]) == "0" else {
                throw SetupError("无法核实这部手机或当前用户。请使用机主账户，保持 USB 连接。")
            }
        }
        try checkDevice()
        if let old, old.phone != digest(serial) {
            throw SetupError("连接的手机与本机已有绑定不符，未安装或更改配对。")
        }
        guard let api = Int(device(["shell","getprop","ro.build.version.sdk"])), api >= 29 else {
            throw SetupError("此手机未提供所需的 APK 兼容环境或调试接口（至少 API 29）。")
        }
        let items = device(["shell","ip","-o","-4","addr","show","wlan0"]).split(whereSeparator:{$0.isWhitespace})
        guard let idx = items.firstIndex(of:"inet"), idx+1 < items.count,
              let ip = items[idx+1].split(separator:"/").first.map(String.init), privateIP(ip),
              let net = gateway(ip), Binding.valid(net), old == nil || old?.router == net else {
            throw SetupError("未能确认可信网络。请把两端连回同一可信 Wi-Fi，检查本地网络权限和 VPN 路由，再重试。")
        }
        let keys = try ClientKeys.prepare(home)
        let packages = [("local.scrcpy.secure","Yuehan.apk","月涵"),
                        ("local.scrcpy.phone","Yuehan-Notifications.apk","月涵通知")]
        func verify(_ pkg:String, _ hash:String) -> Bool {
            let path = device(["shell","pm","path","--user","0",pkg])
            guard path.hasPrefix("package:/"), !path.contains("\n") else { return false }
            let file = String(path.dropFirst(8))
            guard file.hasSuffix("/base.apk"),
                  file.range(of:"^/[A-Za-z0-9_~+=./-]+$",options:.regularExpression) != nil else { return false }
            return device(["shell","sha256sum",file]).split(whereSeparator:{$0.isWhitespace}).first.map(String.init) == hash
        }
        for (pkg,name,title) in packages {
            let url = resources.appendingPathComponent(name)
            guard let data = try? Data(contentsOf:url), !data.isEmpty else {
                throw SetupError("缺少手机安装包。请从本项目的 Releases 重新下载完整的日曜。")
            }
            let hash = ClientKeys.hexDigest(data)
            if verify(pkg,hash) { continue }
            progress("正在安装" + title + "，请留意手机上的确认提示…")
            let result = device(["install","--no-incremental","-r","--user","0",url.path],120)
            guard result.split(whereSeparator:{$0.isNewline}).contains("Success"), verify(pkg,hash) else {
                throw SetupError(title + " 安装或校验失败。请检查手机提示、安装权限和版本。已有不同签名的版本请保留原版，勿卸载强行升级。也可手动安装同一发行版的两个 APK 后重试。")
            }
        }
        try checkDevice()
        progress("正在核对双方证书和通知公钥…")
        func request(_ pkg:String, _ name:String, _ value:String, _ check:Bool) throws -> String {
            var args = ["shell","am","broadcast","--user","0","--include-stopped-packages",
                        "-a",pkg + ".PAIR","-n",pkg + "/.PairReceiver","--es",name,value]
            if check { args += ["--ez","check","true"] }
            return try Self.response(device(args,20))
        }
        func pair(check:Bool, expected:String?) throws -> String {
            let hash = try request(packages[0].0,"tls",keys.tls,check)
            guard Binding.valid(hash), expected == nil || hash == expected else {
                throw SetupError("手机证书校验失败，已停止配对。请核实设备与原配对记录。")
            }
            guard try request(packages[1].0,"notify",keys.notify,check) == "paired" else {
                throw SetupError("月涵通知没有确认本机公钥。请检查组件版本并重试。")
            }
            return hash
        }
        let hash = try pair(check:true,expected:old?.certificate)
        try checkDevice()
        guard gateway(ip) == net else { throw SetupError("网络在配对时发生变化，已停止。") }
        _ = try pair(check:false,expected:hash)
        let binding = Binding(phone:digest(serial),router:net,certificate:hash)
        if old == nil {
            try JSONEncoder().encode(binding).write(to:record,options:.withoutOverwriting)
        }
        guard TunnelTrust.binding(in:home) == binding else { throw SetupError("配对记录验证失败，未启动连接。") }
        return ip
    }
}
