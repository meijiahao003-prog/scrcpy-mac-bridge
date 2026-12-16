import Foundation

// The remote legacy listener may be advertised, but is NEVER a valid adb target here.
// All remote bytes use one authenticated TLS pipe per connection, with a fresh loopback port.
final class SecureLink {
    static let shared = SecureLink()
    private let serial = NSLock()
    private var tunnel: SecurePipe?
    private var closed = false
    private var lastAttempt = Date.distantPast
    private var failure = "加密连接未建立"
    private func report(_ status:String) {
        if defaults.string(forKey:"linkStatus") != status { defaults.set(status,forKey:"linkStatus") }
    }
    private func release() {
        guard let old = tunnel else { return }
        tunnel = nil
        old.stop()
        run(adbURL.path,["disconnect",old.endpoint],2)
        report("加密连接已断开")
    }
    func shutdown() {
        serial.lock(); defer {serial.unlock()}
        closed = true
        release()
    }
    func ready(_ id:String) -> Bool {
        guard id.hasPrefix("127.0.0.1:") else { return false }
        serial.lock(); defer {serial.unlock()}
        guard !closed, let t=tunnel, t.endpoint==id, t.active else { return false }
        return true
    }
    func lastFailure() -> String {
        serial.lock(); defer {serial.unlock()}
        return failure
    }
    func open(preferredIP:String?=nil,explicit:Bool=false) -> String? {
        serial.lock(); defer {serial.unlock()}
        guard !closed else {return nil}
        if let t=tunnel {
            if t.active && matches(t.endpoint) && t.active { return t.endpoint }
            release()
        }
        func fail(_ message:String) -> String? {
            failure = message
            report(message)
            return nil
        }
        if !explicit && Date().timeIntervalSince(lastAttempt) < 3 {return nil}
        lastAttempt = Date()
        guard let identity=TunnelTrust.identity(), let pin=TunnelTrust.phonePin()
            else {return fail("请通过 USB 绑定加密证书")}
        guard let ip = preferredIP ?? advertisedIP() ?? defaults.string(forKey:"lastIPv4"),
              privateIP(ip) else {return fail("没有可用的手机 Wi-Fi 地址")}
        guard let net = router(ip), net == networkHash || net == defaults.string(forKey:"trustedRouter")
            else {return fail("请连接已确认的可信 Wi-Fi")}
        report("正在验证双方证书…")
        guard let t=SecurePipe(address:ip,identity:identity,phonePin:pin) else {return fail("无法建立本机加密通道")}
        // Never submit a LAN endpoint, even if discovered by mDNS.
        let local=t.endpoint
        guard local.hasPrefix("127.0.0.1:") else { t.stop(); return fail("已拒绝非本机调试端点") }
        run(adbURL.path,["connect",local],5)
        for _ in 0..<15 {
            if t.active && devices().contains(where:{$0.0 == local && $0.1 == "device"}) {
                if matches(local) && t.active {
                    tunnel = t
                    defaults.set(ip,forKey:"lastIPv4")
                    report("加密 Wi-Fi · TLS 1.3 · 双向验证")
                    return local
                }
                break
            }
            Thread.sleep(forTimeInterval:0.15)
        }
        t.stop()
        run(adbURL.path,["disconnect",local],2)
        return fail("未建立加密连接，请检查手机服务和 Wi-Fi")
    }
}

func secureDevice(_ id:String) -> Bool {
    if id.hasPrefix("127.0.0.1:") {
        return SecureLink.shared.ready(id) && matches(id) && SecureLink.shared.ready(id)
    }
    return !id.contains(":") && verifiedCable() == id
}

func backgroundDevice(_ preferred:String,allowUSB:Bool) -> String? {
    if preferred.hasPrefix("127.0.0.1:") {
        if let link=SecureLink.shared.open() { return link }
        // USB fallback is for notification sync only, never an active keyboard.
        return allowUSB ? verifiedCable() : nil
    }
    return verifiedCable() == preferred ? preferred : nil
}
