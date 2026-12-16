import Foundation

// The remote legacy listener may be advertised, but is NEVER a valid adb target here.
// All remote bytes use one authenticated TLS pipe per connection, with a fresh loopback port.
final class SecureLink {
    static let shared = SecureLink()
    // Install and deliver on the main thread. Only a previously verified
    // endpoint can trigger this callback, once per tunnel.
    var onLoss: ((String) -> Void)?

    // Only background work takes operation. Never hold state while invoking
    // adb, resolving routes, waiting for the TLS handshake or delivering UI.
    private let operation = NSLock()
    private let state = NSLock()
    private var tunnel: SecurePipe?
    private var pending: SecurePipe?
    private var closed = false
    private var lastAttempt: TimeInterval = -.infinity
    private var failure = "尚未建立加密连接，请打开投屏重试"
    private let connected = "加密 Wi-Fi · TLS 1.3 · 双向验证"

    private func withState<T>(_ body: () -> T) -> T {
        state.lock(); defer { state.unlock() }
        return body()
    }
    private func report(_ text: String) {
        if defaults.string(forKey: "linkStatus") != text { defaults.set(text, forKey: "linkStatus") }
    }
    private func fail(_ message: String) -> String? {
        withState {
            if !closed { failure = message; report(message) }
        }
        return nil
    }
    func lastFailure() -> String { withState { failure } }

    func shutdown() {
        let current: SecurePipe? = withState {
            guard !closed else { return nil }
            closed = true
            // Shutdown takes ownership of the pending attempt's disconnect.
            let current = tunnel ?? pending
            tunnel = nil
            pending = nil
            report("加密连接已断开")
            return current
        }
        // Closing the loopback socket ends this transport even if the app
        // terminates before its best-effort adb cleanup has finished.
        if let current {
            current.stop()
            DispatchQueue.global(qos: .utility).async {
                run(adbURL.path, ["disconnect", current.endpoint], 2)
            }
        }
    }
    func ready(_ id: String) -> Bool {
        guard id.hasPrefix("127.0.0.1:"), let t = withState({ tunnel }),
              t.endpoint == id, t.active else { return false }
        return withState { tunnel === t }
    }

    // Called under operation by the close handler or by a failed health check.
    // Whichever gets here first removes the endpoint and reports the loss.
    private func release(_ old: SecurePipe, reason: String) {
        let removed = withState {
            guard tunnel === old, !closed else { return false }
            tunnel = nil
            failure = reason
            report(reason)
            return true
        }
        guard removed else { return }
        old.stop()
        let id = old.endpoint
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.withState({ self.closed }) else { return }
            self.onLoss?(id)
        }
        run(adbURL.path, ["disconnect", id], 2)
    }
    private func observe(_ t: SecurePipe) {
        t.onClose { [weak self, weak t] message in
            guard let self, let t else { return }
            self.operation.lock(); defer { self.operation.unlock() }
            self.release(t, reason: message)
        }
    }

    // A missing router digest can mean no route, a non-LAN interface or an
    // unidentifiable gateway. Never skip the digest check in any of these cases.
    private func routeProblem(_ ip: String) -> String {
        let route = run("/sbin/route", ["-n", "get", ip])
        guard let line = route.split(separator: "\n").first(where: { $0.contains("interface:") }),
              let name = line.split(whereSeparator: { $0.isWhitespace }).last else {
            return "未找到通往手机的路由，请检查 Mac 的网络连接"
        }
        if !name.hasPrefix("en") { return "手机地址未走支持的局域网接口，请检查 Wi-Fi 和 VPN 路由" }
        return "未能识别当前网关，请确认已连上可信 Wi-Fi 后重试"
    }

    // Synchronous worker API. Background calls are throttled and never queue
    // behind another attempt. An explicit user retry may bypass the cooldown.
    func open(preferredIP: String? = nil, explicit: Bool = false) -> String? {
        if explicit { operation.lock() }
        else if !operation.try() { return nil }
        defer { operation.unlock() }
        guard !withState({ closed }) else { return nil }
        if let t = withState({ tunnel }) {
            if t.active && matches(t.endpoint) && t.active {
                return withState {
                    guard tunnel === t else { return nil }
                    report(connected)
                    return t.endpoint
                }
            }
            release(t, reason: t.failure ?? "无法复核已连接的手机，请检查调试授权并重试")
        }
        let now = ProcessInfo.processInfo.systemUptime
        if !explicit && now - lastAttempt < 1 { return nil }
        lastAttempt = now
        guard let identity = TunnelTrust.identity(), let pin = TunnelTrust.phonePin() else {
            return fail("无法读取本机身份或手机证书记录，请检查配对文件和 USB 绑定")
        }
        guard let ip = preferredIP ?? advertisedIP() ?? defaults.string(forKey: "lastIPv4"),
              privateIP(ip) else { return fail("未找到手机 Wi-Fi 地址，请用 USB 刷新地址") }
        guard let net = router(ip) else { return fail(routeProblem(ip)) }
        guard net == networkHash || net == defaults.string(forKey: "trustedRouter") else {
            return fail("当前网关与已确认的网关不符，请切回可信 Wi-Fi")
        }
        guard withState({
            if closed { return false }
            report("正在连接手机并验证证书…")
            return true
        }) else { return nil }
        guard let t = SecurePipe(address: ip, identity: identity, phonePin: pin) else {
            return fail("本机加密通道初始化失败，请检查证书并重启 Mac 助手")
        }
        // Never submit a LAN endpoint, even if discovered by mDNS.
        let local = t.endpoint
        guard local.hasPrefix("127.0.0.1:") else {
            t.stop()
            return fail("已拒绝非本机调试端点，请检查 Mac 助手")
        }
        guard withState({
            if closed { return false }
            pending = t
            return true
        }) else {
            t.stop()
            return nil
        }
        var installed = false
        defer {
            if !installed {
                let needsDisconnect = withState {
                    pending = nil
                    return !closed
                }
                t.stop()
                if needsDisconnect { run(adbURL.path, ["disconnect", local], 2) }
            }
        }

        let deadline = ProcessInfo.processInfo.systemUptime + 8
        run(adbURL.path, ["connect", local], 5)
        while !withState({ closed }) {
            if let failure = t.failure { return fail(failure) }
            if t.active {
                let status = devices().first(where: { $0.0 == local })?.1
                if status == "unauthorized" {
                    return fail("ADB 报告未授权，请通过 USB 核对本机调试授权")
                }
                if status == "device" {
                    let serial = adb("-s", local, "shell", "getprop", "ro.serialno")
                    guard !serial.isEmpty, t.active else {
                        return fail(t.failure ?? "无法读取手机身份，请检查调试连接并重试")
                    }
                    guard digest(serial) == phoneHash else {
                        return fail("手机身份与绑定记录不符，已拒绝连接。请核对手机")
                    }
                    installed = withState {
                        guard !closed else { return false }
                        pending = nil
                        tunnel = t
                        defaults.set(ip, forKey: "lastIPv4")
                        report(connected)
                        return true
                    }
                    guard installed else { return nil }
                    observe(t)
                    return local
                }
            }
            if ProcessInfo.processInfo.systemUptime >= deadline { return fail(t.timeoutMessage) }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return nil
    }
}

func secureDevice(_ id:String) -> Bool {
    if id.hasPrefix("127.0.0.1:") {
        return SecureLink.shared.ready(id) && matches(id) && SecureLink.shared.ready(id)
    }
    return !id.contains(":") && verifiedCable() == id
}
