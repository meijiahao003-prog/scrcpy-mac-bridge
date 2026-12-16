import Cocoa
import Network
import CryptoKit

let root = Bundle.main.bundleURL.appendingPathComponent("Contents")
let resources = root.appendingPathComponent("Resources")
let binary = MirrorRuntime.folder
let adbURL = binary.appendingPathComponent("adb")
let defaults = UserDefaults.standard
func digest(_ s: String) -> String {
    SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
}
var phoneHash: String { TunnelTrust.binding()?.phone ?? "" }
var networkHash: String { TunnelTrust.binding()?.router ?? "" }
func privateIP(_ s: String) -> Bool {
    let p = s.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
    guard p.count == 4, p.map({ String($0) }).joined(separator: ".") == s else { return false }
    return p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
}
func localEnv() -> [String:String] {
    var env = ProcessInfo.processInfo.environment
    for k in ["ANDROID_SERIAL","ADB_SERVER_SOCKET","ANDROID_ADB_SERVER_PORT","ANDROID_ADB_SERVER_ADDRESS"] {
        env.removeValue(forKey:k)
    }
    env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
    env["ADB"] = adbURL.path
    env["SCRCPY_SERVER_PATH"] = binary.appendingPathComponent("scrcpy-server").path
    env["SCRCPY_ICON_DIR"] = resources.path
    env["LC_ALL"] = "C"
    return env
}
// Run small, read-only probes or a single explicit adb operation, never a shell script.
@discardableResult
func run(_ exe: String, _ args: [String], _ timeout: Double = 4) -> String {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath:exe)
    p.environment = localEnv()
    p.arguments = args
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return "" }
    let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline:.now()+timeout, execute:timer)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    timer.cancel()
    guard p.terminationStatus == 0 else { return "" }
    return String(decoding:data, as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
}
@discardableResult
func adb(_ args: String...) -> String { run(adbURL.path,args) }
func devices() -> [(String,String)] {
    adb("devices","-l").split(separator:"\n").compactMap {
        let f = $0.split(whereSeparator: { $0.isWhitespace })
        if f.count < 2 || f[0] == "List" { return nil }
        return (String(f[0]),String(f[1]))
    }
}
func matches(_ id: String) -> Bool {
    let s = adb("-s",id,"shell","getprop","ro.serialno")
    return !s.isEmpty && digest(s) == phoneHash
}
func wlan(_ usb: String) -> String? {
    let items = adb("-s",usb,"shell","ip","-o","-4","addr","show","wlan0").split(whereSeparator: { $0.isWhitespace })
    guard let i = items.firstIndex(of: "inet"), i+1 < items.count,
          let ip = items[i+1].split(separator:"/").first, privateIP(String(ip)) else { return nil }
    return String(ip)
}
func router(_ ip: String) -> String? {
    let route = run("/sbin/route",["-n","get",ip])
    guard let it = route.split(separator:"\n").first(where: { $0.contains("interface:") }),
          let ifname = it.split(separator:" ").last, ifname.hasPrefix("en") else { return nil }
    let gateway = run("/usr/sbin/ipconfig",["getoption",String(ifname),"router"])
    guard privateIP(gateway) else { return nil }
    let cols = run("/usr/sbin/arp",["-n",gateway]).split(separator:" ")
    if let a = cols.firstIndex(of:"at"), a+1 < cols.count, cols[a+1].contains(":") {
        return digest(cols[a+1].lowercased())
    }
    // A GUI app may have no ARP entry. Use the router's EUI-64 link-local
    // address only if its hardware-address marker is actually present.
    let summary = run("/usr/sbin/ipconfig",["getsummary",String(ifname)])
    for line in summary.split(separator:"\n") where line.contains("RouterAdvertisement : from ") {
        guard let from = line.components(separatedBy:"from ").last?.split(separator:",").first else { continue }
        var address = in6_addr()
        guard inet_pton(AF_INET6,String(from),&address) == 1 else { continue }
        let b = withUnsafeBytes(of:&address) { Array($0) }
        guard b[0] == 0xfe && b[1] == 0x80 && b[11] == 0xff && b[12] == 0xfe else { continue }
        let mac = [b[8] ^ 2,b[9],b[10],b[13],b[14],b[15]].map { String($0,radix:16) }.joined(separator:":")
        return digest(mac)
    }
    return nil
}
func advertisedIP() -> String? {
    let candidates = adb("mdns","services").split(separator:"\n").compactMap { line -> String? in
        let c = line.split(whereSeparator: { $0.isWhitespace })
        guard c.count == 3, c[0].hasPrefix("adb-"), digest(String(c[0].dropFirst(4))) == phoneHash,
              c[1] == "_adb._tcp" || c[1] == "_adb._tcp.", c[2].hasSuffix(":5555") else { return nil }
        let ip = String(c[2].dropLast(5))
        return privateIP(ip) ? ip : nil
    }
    return Set(candidates).count == 1 ? candidates.first : nil
}

enum Link { case wifi(String), cable(String), retry, waitForWiFi, quit }
enum Phase { case background, connecting, unlocking, visible, closing, recovering, exiting }
final class Mirror: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private let heading = NSMenuItem()
    private let connectionLabel = NSMenuItem()
    private let windowButton = NSMenuItem()
    private let videoQuality = VideoQualityMenu(settings: defaults)
    private let mirrorKeyboard = MirrorKeyboardMenu(settings: defaults)
    private let alerts = NotificationHub()
    private var player: Process?
    private var device: String?
    private var phase = Phase.background
    private var reopen = false
    private var disableOnExit = false
    private let queue = DispatchQueue(label:"local.scrcpy.connection")
    private var attempt = UUID()

    // One Wi-Fi retry owner for mirroring, notification-only sessions and cold starts.
    // All decisions are made on the main queue. Network and ADB work stays on queue.
    private var recovery = Recovery()
    private weak var interruptedPlayer: Process?
    private var nextCheck: DispatchWorkItem?
    private var monitor = NWPathMonitor()
    private var previousPath: NWPath?
    private var retryToken = UUID()
    private var probing = false
    private var inactive = Set<String>()
    private var retryAt: Date?
    private var verifiedAt: Date?
    private let automaticItem = NSMenuItem()
    private let noticeItem = NSMenuItem()
    private let diagnosis = NSMenu()
    private let progress = NSMenuItem()
    private var automatic: Bool { !defaults.bool(forKey:"disableReconnect") }
    private var notices: Bool { !defaults.bool(forKey:"disableRecoveryNotice") }

    private func configureRecovery(_ menu:NSMenu) {
        let item = menu.addItem(withTitle:"连接诊断",action:nil,keyEquivalent:"")
        item.submenu = diagnosis
        diagnosis.delegate = self
        menu.addItem(progress)
        for (entry,title,action) in [
            (automaticItem,"自动重连",#selector(toggleReconnect)),
            (noticeItem,"连接恢复时提醒",#selector(toggleNotices))
        ] {
            entry.title = title
            entry.target = self
            entry.action = action
            menu.addItem(entry)
        }
        SecureLink.shared.onLoss = { [weak self] id in self?.lostLink(id) }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(self,selector:#selector(wakeCheck(_:)),name:name,object:nil)
        }
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                let prior = self.previousPath
                self.previousPath = path
                if let prior, prior != path, path.status == .satisfied, self.recovery.offline {
                    self.scheduleCheck(after:1)
                }
            }
        }
        monitor.start(queue:DispatchQueue(label:"local.scrcpy.network-path"))
        refreshRecovery()
        fillDiagnosis()
    }
    private func refreshRecovery() {
        automaticItem.state = automatic ? .on : .off
        noticeItem.state = notices ? .on : .off
        connectionLabel.title = defaults.string(forKey:"linkStatus") ?? "等待安全连接"
        if recovery.offline, phase != .exiting {
            let count = recovery.failures
            if probing { progress.title = "正在重连 · 核对手机与证书" }
            else if !automatic { progress.title = "重连已暂停 · 可在连接诊断中重试" }
            else if let due = retryAt {
                let prefix = count == 0 ? "连接中断" : "已失败 \(count) 次"
                progress.title = prefix + " · \(max(1,Int(ceil(due.timeIntervalSinceNow)))) 秒后重试"
            } else { progress.title = "等待恢复连接" }
        } else if let restored = recovery.restored {
            progress.title = "上次恢复 · " + stamp(restored)
        } else { progress.title = "" }
        progress.isHidden = progress.title.isEmpty
        if defaults.string(forKey:"reconnectStatus") != progress.title {
            defaults.set(progress.title, forKey:"reconnectStatus")
        }
    }
    private func stamp(_ date:Date) -> String {
        DateFormatter.localizedString(from:date,dateStyle:.none,timeStyle:.medium)
    }
    private func fillDiagnosis() {
        diagnosis.autoenablesItems = false
        diagnosis.removeAllItems()
        func label(_ text:String) {
            diagnosis.addItem(withTitle:text,action:nil,keyEquivalent:"").isEnabled = false
        }
        label(connectionLabel.title)
        if let verifiedAt, device?.hasPrefix("127.0.0.1:") == true {
            label("上次核验手机身份 · " + stamp(verifiedAt))
        }
        if let start = recovery.since {
            label("中断于 " + stamp(start))
            if !progress.isHidden { label(progress.title) }
        }
        if let cause = recovery.cause ?? defaults.string(forKey:"lastConnectionIssue"), cause != connectionLabel.title {
            label("最近异常 · " + cause)
        }
        if let value = defaults.object(forKey:"lastRecoveryTime") as? Double {
            let date = Date(timeIntervalSince1970:value)
            let time = DateFormatter.localizedString(from:date,dateStyle:.short,timeStyle:.medium)
            let duration = defaults.integer(forKey:"lastOutageSeconds")
            label("上次恢复 · " + time + " · 检测中断后 " + String(duration) + " 秒")
        }
        if let state = defaults.string(forKey:"alertStatus") { label("手机通知 · " + state) }
        if notices, let note = defaults.string(forKey:"restoreNoticeStatus") { label("上次恢复提醒 · " + note) }
        if recovery.offline {
            diagnosis.addItem(.separator())
            label("确认两端在同一可信网络，手机上的「月涵」已启动加密连接。")
            label("持续超时可唤醒手机，断开并重连手机 Wi-Fi。")
        }
        diagnosis.addItem(.separator())
        let check = diagnosis.addItem(withTitle: recovery.offline ? "立即重试" : "立即检查连接",
                                      action:#selector(manualCheck),keyEquivalent:"")
        check.target = self
        check.isEnabled = !probing && (phase == .background || phase == .visible || (phase == .recovering && recovery.offline))
    }
    @objc private func toggleReconnect() {
        defaults.set(automatic,forKey:"disableReconnect")
        if automatic && recovery.offline {
            if phase == .background { update(.background,"后台运行 · 等待重连") }
            scheduleCheck(after:0)
        }
        else if !automatic {
            recovery.cancelWindow()
            if phase == .recovering { standby() }
            if recovery.offline && phase == .background { update(.background,"后台运行 · 重连已暂停") }
            if !probing { cancelCheck() }
        }
        refreshRecovery()
    }
    @objc private func toggleNotices() {
        defaults.set(notices,forKey:"disableRecoveryNotice")
        if notices { alerts.requestRestorePermission() }
        refreshRecovery()
    }
    @objc private func manualCheck() {
        if let id = device, !id.hasPrefix("127.0.0.1:") {
            queue.async {
                let ok = verifiedCable() == id
                DispatchQueue.main.async {
                    guard self.device == id else { return }
                    defaults.set(ok ? "USB 直连" : "USB 已断开 · 请重新接线或打开投屏",forKey:"linkStatus")
                    self.refreshRecovery()
                }
            }
            return
        }
        scheduleCheck(after:0,manual:true)
    }
    @objc private func wakeCheck(_ note:Notification) {
        DispatchQueue.main.async {
            if note.name == NSWorkspace.didWakeNotification { self.inactive.remove("sleep") }
            if note.name == NSWorkspace.screensDidWakeNotification { self.inactive.remove("screen") }
            if note.name == NSWorkspace.sessionDidBecomeActiveNotification { self.inactive.remove("session") }
            if self.recovery.offline { self.scheduleCheck(after:1) }
        }
    }
    private func cancelCheck() {
        nextCheck?.cancel()
        nextCheck = nil
        retryToken = UUID()
        retryAt = nil
        probing = false
    }
    private func stopRecovery() {
        cancelCheck()
        monitor.cancel()
        SecureLink.shared.onLoss = nil
        recovery.cancelWindow()
    }
    private func scheduleCheck(after seconds:Int,manual:Bool=false) {
        guard setup == nil, phase != .exiting, !probing, (manual || (automatic && recovery.offline)) else {
            refreshRecovery()
            return
        }
        cancelCheck()
        let generation = retryToken
        let job = DispatchWorkItem { [weak self] in
            guard let self, self.retryToken == generation, self.phase != .exiting else { return }
            self.retryAt = nil
            if self.phase == .recovering && !self.recovery.wantsWindow() { self.standby() }
            guard self.phase == .background || self.phase == .recovering || (manual && self.phase == .visible) else {
                if self.recovery.offline { self.scheduleCheck(after:2) }
                return
            }
            self.probing = true
            self.refreshRecovery()
            self.queue.async {
                guard DispatchQueue.main.sync(execute:{ self.retryToken == generation }) else { return }
                let ip = verifiedCable().flatMap(wlan)
                let found = SecureLink.shared.open(preferredIP:ip,explicit:true)
                let problem = SecureLink.shared.lastFailure()
                DispatchQueue.main.async {
                    guard self.retryToken == generation, self.phase != .exiting else { return }
                    self.probing = false
                    if let id = found, SecureLink.shared.ready(id) {
                        let deadline = self.recovery.windowDeadline
                        let result = self.acceptWiFi(id)
                        if self.phase == .recovering {
                            if result.window && self.inactive.isEmpty && self.player == nil {
                                self.prepareMirror(id,allowRecovery:true,automatic:true,deadline:deadline)
                            } else { self.standby() }
                        } else if self.phase == .background { self.standby() }
                    } else {
                        self.recordFailure(problem)
                    }
                }
            }
        }
        nextCheck = job
        retryAt = Date().addingTimeInterval(TimeInterval(seconds))
        refreshRecovery()
        DispatchQueue.main.asyncAfter(deadline:.now()+Double(seconds),execute:job)
    }
    @discardableResult
    private func acceptWiFi(_ id:String) -> Recovery.Result {
        cancelCheck()
        device = id
        verifiedAt = Date()
        alerts.attach(id)
        let result = recovery.connected(notifications:notices)
        if let seconds = result.seconds {
            defaults.set(Date().timeIntervalSince1970,forKey:"lastRecoveryTime")
            defaults.set(seconds,forKey:"lastOutageSeconds")
            if result.notice { alerts.recoveryNotice() }
        }
        refreshRecovery()
        return result
    }
    private func clearSensitiveIntent() {
        route = nil
        routeGeneration = UUID()
        reopen = false
        if holding { stopKeeper() }
    }
    private func recordFailure(_ reason:String,window:Bool=false) {
        clearSensitiveIntent()
        if window && automatic && inactive.isEmpty { recovery.requestWindow() }
        recovery.failed(reason)
        defaults.set(reason,forKey:"lastConnectionIssue")
        if phase != .visible && phase != .closing {
            update(recovery.wantsWindow() && automatic ? .recovering : .background,
                   automatic ? "等待手机 · 自动重连中" : "等待手机 · 自动重连已暂停")
        }
        scheduleCheck(after:recovery.delay)
    }
    private func lostLink(_ id:String) {
        guard phase != .exiting, device == id, !SecureLink.shared.ready(id) else { return }
        device = nil
        let problem = SecureLink.shared.lastFailure()
        recovery.lost(problem)
        defaults.set(problem,forKey:"lastConnectionIssue")
        alerts.recovering()
        if phase == .unlocking { cancelUnlock() }
        if phase == .recovering && !recovery.wantsWindow() { standby() }
        clearSensitiveIntent()
        if phase == .background { update(.background,automatic ? "后台运行 · 等待重连" : "后台运行 · 连接已断开") }
        if let p = player, phase == .visible {
            // A dead ADB stream normally ends scrcpy with exit code 2. Ensure
            // an orphaned process cannot hold up background recovery forever.
            DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self,weak p] in
                guard let self, let p, self.phase == .visible, self.player === p, p.isRunning else { return }
                self.interruptedPlayer = p
                p.interrupt()
            }
        }
        scheduleCheck(after:2)
    }

    // The assistant has no password field, never receives key events and only
    // uses scrcpy on the selected, verified USB or mutual TLS transport.
    private var keyboard: Process?
    private var keyboardSerial: String?
    private var startingKeyboard = false
    private var unlockDeadline = Date.distantPast
    private var keyboardMessage: String?
    private var keyboardAvailable = false
    private lazy var unlockPanel = UnlockPanel(
        onKeyboard:{ [weak self] in self?.activateKeyboard() },
        onWake:{ [weak self] in self?.wakeForUnlock() },
        onCancel:{ [weak self] in self?.cancelUnlock() })
    private func reflectUnlock() {
        guard phase == .unlocking else { return }
        let running = keyboard?.isRunning == true
        let encrypted = device?.hasPrefix("127.0.0.1:") == true
        let kind = encrypted ? "加密无线" : "USB"
        unlockPanel.update(available:keyboardAvailable && !startingKeyboard,encrypted:encrypted,running:running,message:keyboardMessage)
        let text = running ? kind + "键盘已启用" : (keyboardAvailable ? kind + "已连接 · 等待验证" : "等待连接验证")
        if defaults.string(forKey:"keyboardStatus") != text { defaults.set(text,forKey:"keyboardStatus") }
    }
    private func stopKeyboard() {
        let old = keyboard
        keyboard = nil
        keyboardSerial = nil
        startingKeyboard = false
        if let old = old, old.isRunning { old.interrupt() }
        defaults.set("未启用",forKey:"keyboardStatus")
    }
    private func clearUnlock() {
        stopKeyboard()
        unlockPanel.hide()
        keyboardAvailable = false
        keyboardMessage = nil
    }
    private func cancelUnlock() {
        guard phase == .unlocking else { return }
        clearUnlock()
        route = nil
        routeGeneration = UUID()
        if holding { stopKeeper() }
        standby()
    }
    private func wakeForUnlock() {
        guard phase == .unlocking, let id = device else { return }
        let token = attempt
        queue.async {
            let target = id
            guard secureDevice(target), DispatchQueue.main.sync(execute:{ self.phase == .unlocking && self.attempt == token }) else { return }
            adb("-s",target,"shell","input","keyevent","KEYCODE_WAKEUP")
        }
    }
    private func activateKeyboard() {
        guard phase == .unlocking, !startingKeyboard, let id = device else { return }
        if let p = keyboard, p.isRunning {
            if let app = NSRunningApplication(processIdentifier:p.processIdentifier) {
                app.unhide()
                app.activate(options:[.activateAllWindows,.activateIgnoringOtherApps])
            }
            return
        }
        let token = attempt
        startingKeyboard = true
        keyboardMessage = "正在核对安全连接和锁定状态…"
        reflectUnlock()
        queue.async {
            let locked = secureDevice(id) && PhoneLock.read(id) == .locked && secureDevice(id)
            DispatchQueue.main.async {
                guard self.phase == .unlocking, self.attempt == token else { return }
                self.startingKeyboard = false
                guard locked, self.device == id, self.keyboard == nil else {
                    self.keyboardMessage = "请确认手机仍在锁屏页并已安全连接。"
                    self.reflectUnlock()
                    return
                }
                self.launchKeyboard(id)
            }
        }
    }
    private func launchKeyboard(_ id:String) {
        let kind = id.hasPrefix("127.0.0.1:") ? "加密无线键盘" : "USB 键盘"
        let p = Process()
        p.executableURL = binary.appendingPathComponent("scrcpy")
        p.environment = localEnv()
        p.arguments = ["--serial",id,"--force-adb-forward","--no-video","--no-audio","--mouse=disabled",
                       "--keyboard=uhid","--no-clipboard-autosync","--no-power-on","--time-limit=120",
                       "--window-title","日曜 · " + kind + " · 请看着手机手动输入","--window-width","480","--window-height","240"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] done in
            DispatchQueue.main.async {
                guard let self = self, self.keyboard === done else { return }
                self.stopKeyboard()
                self.keyboardMessage = "键盘窗口已关闭。可再次启用，或直接在手机上验证。"
                self.reflectUnlock()
            }
        }
        do {
            try p.run()
            keyboard = p
            keyboardSerial = id
            keyboardMessage = "看着手机系统密码页，点「" + kind + "」窗口手输。请勿粘贴。"
            reflectUnlock()
        } catch {
            keyboardMessage = "无法启动键盘。请在手机上完成验证。"
            reflectUnlock()
        }
    }
    private static func verifiedLock(_ id: String) -> PhoneLock? {
        if !id.hasPrefix("127.0.0.1:") {
            return secureDevice(id) ? PhoneLock.read(id) : nil
        }
        guard SecureLink.shared.ready(id) else { return nil }
        let result = adb("-s",id,"shell","getprop ro.serialno; " + PhoneLock.query)
        guard SecureLink.shared.ready(id) else { return nil }
        return PhoneLock.verifiedStatus(result, expected: phoneHash)
    }
    private func pollUnlock(_ id:String, _ token:UUID, _ recover:Bool) {
        guard phase == .unlocking, attempt == token else { return }
        if Date() >= unlockDeadline { cancelUnlock(); return }
        let used = keyboardSerial
        let delay = WindowReadiness.pollDelay(elapsed:120 - unlockDeadline.timeIntervalSinceNow, keyboard:used != nil)
        queue.asyncAfter(deadline:.now()+delay) {
            guard DispatchQueue.main.sync(execute:{ self.phase == .unlocking && self.attempt == token && self.device == id }) else { return }
            let started = ProcessInfo.processInfo.systemUptime
            let snapshot = Self.verifiedLock(id)
            let verified = snapshot != nil
            let state = snapshot ?? .unknown
            DispatchQueue.main.async {
                guard self.phase == .unlocking, self.attempt == token, self.device == id else { return }
                guard self.inactive.isEmpty, self.player == nil else { self.cancelUnlock(); return }
                self.keyboardAvailable = verified && state == .locked
                if !verified {
                    self.cancelUnlock()
                    self.update(.background,"连接中断 · 键盘已停止，请重新打开投屏")
                    return
                }
                if used != nil && self.keyboardSerial == used && (id != used || state != .locked) {
                    self.stopKeyboard()
                    self.keyboardMessage = "键盘已停止。请在手机上完成验证。"
                }
                if Date() >= self.unlockDeadline { self.cancelUnlock(); return }
                if state == .unlocked {
                    self.clearUnlock()
                    if WindowReadiness.canLaunch(state:state, encryptedAndReady:SecureLink.shared.ready(id),
                                                 age:ProcessInfo.processInfo.systemUptime-started) {
                        self.attempt = UUID()
                        self.launch(id,allowRecovery:recover)
                    } else {
                        self.prepareMirror(id,allowRecovery:recover,automatic:false)
                    }
                    return
                }
                self.reflectUnlock()
                self.pollUnlock(id,token,recover)
            }
        }
    }
    private func resumeWindow(_ id:String, token:UUID, deadline:Date?, verified:Bool, state:PhoneLock) {
        guard attempt == token, phase == .connecting || phase == .recovering else { return }
        let current = device == id && SecureLink.shared.ready(id)
        switch WindowRecovery.decide(until:deadline,allowed:automatic && inactive.isEmpty && player == nil,
                                     verified:current && verified,state:state) {
        case .cancel:
            standby()
            if !current || !verified { recordFailure("未能核实手机状态，请检查连接") }
        case .show:
            launch(id,allowRecovery:true)
        case .wait:
            if phase != .recovering {
                update(.recovering,"连接已恢复 · 等待你在手机上解锁")
            }
            // Never wake, dismiss the keyguard, enable keyboard input or replay
            // a chat action. The original request's deadline is never extended.
            queue.asyncAfter(deadline:.now()+2) { [weak self] in
                guard let self, DispatchQueue.main.sync(execute:{
                    self.phase == .recovering && self.attempt == token
                }) else { return }
                let online = secureDevice(id)
                let lock = online ? PhoneLock.read(id) : .unknown
                DispatchQueue.main.async {
                    self.resumeWindow(id,token:token,deadline:deadline,verified:online,state:lock)
                }
            }
        }
    }
    private func prepareMirror(_ id:String,allowRecovery:Bool,automatic:Bool,deadline:Date?=nil) {
        guard player == nil, phase != .exiting else { return }
        let token = UUID()
        attempt = token
        device = id
        alerts.attach(id)
        update(.connecting,"正在检查手机锁定状态…")
        queue.async {
            let snapshot = Self.verifiedLock(id)
            let online = snapshot != nil
            let state = snapshot ?? .unknown
            DispatchQueue.main.async {
                guard self.attempt == token, self.phase == .connecting else { return }
                guard self.device == id, !id.hasPrefix("127.0.0.1:") || SecureLink.shared.ready(id) else {
                    self.recordFailure(SecureLink.shared.lastFailure(),window:!automatic)
                    return
                }
                if automatic {
                    self.resumeWindow(id,token:token,deadline:deadline,verified:online,state:state)
                    return
                }
                if state == .unlocked {
                    self.launch(id,allowRecovery:allowRecovery)
                    return
                }
                if self.holding && self.keeper != nil { self.stopKeeper() }
                guard online else {
                    self.route = nil
                    if self.holding { self.stopKeeper() }
                    self.standby()
                    self.update(.background,"连接中断 · 等待手机")
                    if id.hasPrefix("127.0.0.1:") {
                        self.recordFailure("未能核实手机状态，请检查连接",window:!automatic)
                    }
                    return
                }
                self.update(.unlocking,"请先解锁手机 · 等待验证")
                self.unlockDeadline = Date().addingTimeInterval(120)
                self.keyboardMessage = state == .unknown ? "暂时无法确认锁屏状态，请检查手机。" : nil
                self.reflectUnlock()
                self.unlockPanel.show()
                self.wakeForUnlock()
                self.pollUnlock(id,token,allowRecovery)
            }
        }
    }

    private var route: String?
    private var routeGeneration = UUID()
    private var holding = false
    private var keeper: Process?
    private var authenticated = false
    private var checkTask: DispatchWorkItem?
    private let holdItem = NSMenuItem()
    private let holdLabel = NSMenuItem()
    private func reportHold(_ text:String) {
        holdLabel.title = text
        holdItem.state = holding ? .on : .off
        defaults.set(text,forKey:"sessionStatus")
    }
    private func configureHold(_ menu:NSMenu) {
        holdItem.title = "本次连接保持解锁"
        holdItem.target = self
        holdItem.action = #selector(toggleHold)
        menu.addItem(holdItem)
        menu.addItem(holdLabel)
        menu.addItem(.separator())
        holding = CommandLine.arguments.contains("--hold-this-session")
        reportHold(holding ? "等待首次系统解锁" : "关窗后正常锁屏")
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(endHoldOnSleep(_:)),name:name,object:nil)
        }
    }
    @objc private func endHoldOnSleep(_ note:Notification) {
        DispatchQueue.main.async {
            if note.name == NSWorkspace.willSleepNotification { self.inactive.insert("sleep") }
            if note.name == NSWorkspace.screensDidSleepNotification { self.inactive.insert("screen") }
            if note.name == NSWorkspace.sessionDidResignActiveNotification { self.inactive.insert("session") }
            self.recovery.cancelWindow()
            self.reopen = false
            self.route = nil
            self.routeGeneration = UUID()
            if self.phase == .recovering { self.standby() }
            if self.phase == .unlocking { self.cancelUnlock() }
            else if self.phase == .connecting {
                self.route = nil
                if self.holding { self.stopKeeper() }
                self.standby()
                if self.device == nil && self.automatic {
                    self.recovery.lost("Mac 休眠，等待恢复连接")
                    self.scheduleCheck(after:2)
                }
            } else if self.holding { self.cancelHold() }
        }
    }
    @objc private func toggleHold() {
        guard phase != .exiting && phase != .connecting && phase != .closing && phase != .unlocking else { return }
        if holding { cancelHold(); return }
        let a = NSAlert()
        a.messageText = "仅在本次连接期间保持解锁？"
        a.informativeText = "先在手机上完成一次系统验证。之后关窗时实体屏会熄灭，但拿到手机的人仍可能直接使用，耗电也会增加。投屏窗口会重新打开。暂停或退出时将结束保活并请求锁屏。助手不会保存密码。"
        a.addButton(withTitle:"仅本次开启")
        a.addButton(withTitle:"取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        holding = true
        reportHold("等待首次系统解锁")
        if let p = player, p.isRunning {
            reopen = true
            update(.closing,"正在切换投屏模式…")
            p.interrupt()
        } else { openOrFocus() }
    }
    private func cancelHold() {
        stopKeeper()
        if let p = player, p.isRunning, phase == .visible {
            update(.closing,"正在结束保活…")
            p.interrupt()
        }
    }
    private func stopKeeper() {
        holding = false
        authenticated = false
        checkTask?.cancel()
        checkTask = nil
        if let p = keeper, p.isRunning { p.interrupt() }
        keeper = nil
        reportHold("关窗后正常锁屏")
    }
    private func ensureKeeper(_ id: String) {
        guard holding && keeper == nil else { return }
        let p = Process()
        p.executableURL = binary.appendingPathComponent("scrcpy")
        p.environment = localEnv()
        p.arguments = ["--serial",id,"--force-adb-forward","--no-window","--no-video","--no-audio","--no-power-on",
                       "--no-clipboard-autosync","--turn-screen-off","--keep-active","--power-off-on-close"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] done in
            DispatchQueue.main.async {
                guard let self = self, self.keeper === done else { return }
                self.cancelHold()
                self.reportHold("连接中断，保活已停止")
            }
        }
        do {
            try p.run()
            keeper = p
            inspectLock(id,p,after:2)
        } catch { stopKeeper(); reportHold("保活启动失败，已恢复正常锁屏") }
    }
    private func inspectLock(_ id:String,_ p:Process,after seconds:Double) {
        let task = DispatchWorkItem { [weak self,weak p] in
            guard let self = self, let p = p, p.isRunning else { return }
            // Query the active user's Boolean state only. The system verifies all credentials.
            let result = PhoneLock.read(id)
            DispatchQueue.main.async {
                guard self.keeper === p && self.holding && p.isRunning else { return }
                if result == .unlocked {
                    if !self.authenticated { self.reportHold("已解锁 · 关窗后保持唤醒") }
                    self.authenticated = true
                } else if result == .locked {
                    self.cancelHold()
                    self.reportHold("手机已锁，保活已停止")
                    return
                }
                self.inspectLock(id,p,after:self.authenticated ? 3 : 2)
            }
        }
        checkTask = task
        queue.asyncAfter(deadline:.now()+seconds,execute:task)
    }
    private func openNotice(_ value:String?) {
        routeGeneration = UUID()
        route = value.flatMap { $0.range(of:"^[0-9a-f]{32}$",options:.regularExpression) == nil ? nil : $0 }
        openOrFocus()
    }
    private func goToNotification(_ p:Process,_ id:String,initial:Bool) {
        guard let value = route else { return }
        route = nil
        let generation = routeGeneration
        queue.asyncAfter(deadline:.now() + (initial ? 1.1 : 0.05)) {
            guard p.isRunning, secureDevice(id), DispatchQueue.main.sync(execute:{
                self.player === p && self.phase == .visible && self.routeGeneration == generation
            }) else { return }
            guard PhoneLock.read(id) == .unlocked else {
                DispatchQueue.main.async {
                    guard self.player === p, self.phase == .visible, self.routeGeneration == generation else { return }
                    self.route = value
                    self.reopen = true
                    self.update(.closing,"正在等待手机解锁…")
                    p.interrupt()
                }
                return
            }
            guard p.isRunning && DispatchQueue.main.sync(execute:{ self.player === p && self.phase == .visible && self.routeGeneration == generation }) else { return }
            // No message fields enter ADB. This is an expiring, single-use opaque identifier.
            let result = adb("-s",id,"shell","am","start","--user","0","-n","local.scrcpy.phone/.TapActivity","--es","route",value)
            if result.isEmpty || result.contains("Error") {
                DispatchQueue.main.async {
                    if self.player === p { self.statusHint("请在投屏中查看通知") }
                }
            }
        }
    }
    private func statusHint(_ text:String) { item.button?.toolTip = "日曜 · " + text }


    private var setup: SetupAssistant?
    private var menuReady = false
    private let phoneUpdate = NSMenuItem()

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { self.startSetup(updating:false) }
    }
    @objc private func updatePhone() {
        guard phase == .background, !holding, player == nil, setup == nil else { return }
        cancelCheck()
        startSetup(updating:true)
    }
    private func startSetup(updating:Bool) {
        let previous = item?.menu
        item?.menu = nil
        let assistant = SetupAssistant(queue:queue,updating:updating) { [weak self] success in
            guard let self else { return }
            self.setup = nil
            if updating {
                self.item.menu = previous
                if success { self.openOrFocus() }
                else if self.recovery.offline { self.scheduleCheck(after:1) }
            } else if success {
                self.installMenu()
            } else { NSApp.terminate(nil) }
        }
        setup = assistant
        assistant.begin()
    }
    private func installMenu() {
        menuReady = true
        defaults.set("未启用",forKey:"keyboardStatus")
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName:"iphone.radiowaves.left.and.right",accessibilityDescription:"日曜")
        let menu = NSMenu()
        menu.addItem(heading)
        menu.addItem(connectionLabel)
        connectionLabel.title = "正在核实连接方式…"
        menu.addItem(windowButton)
        videoQuality.install(in: menu)
        mirrorKeyboard.install(in: menu)
        let unlock = menu.addItem(withTitle:"用 Mac 键盘解锁手机…", action:#selector(requestUnlock), keyEquivalent:"")
        unlock.target = self
        windowButton.target = self
        windowButton.action = #selector(toggleWindow)
        menu.addItem(.separator())
        phoneUpdate.title = "通过 USB 更新月涵…"
        phoneUpdate.target = self
        phoneUpdate.action = #selector(updatePhone)
        menu.addItem(phoneUpdate)
        configureRecovery(menu)
        menu.addItem(.separator())
        configureHold(menu)
        alerts.openMirror = { [weak self] token in self?.openNotice(token) }
        alerts.install(menu)
        let stop = menu.addItem(withTitle:"退出日曜，保留无线调试", action:#selector(end),keyEquivalent:"q")
        stop.target = self
        let disable = menu.addItem(withTitle:"退出日曜并关闭无线调试",action:#selector(disableWifi),keyEquivalent:"")
        disable.target = self
        item.menu = menu
        menu.delegate = self
        if CommandLine.arguments.contains("--resume-background") {
            standby()
            scheduleCheck(after:0,manual:true)
        } else { openOrFocus() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func menuWillOpen(_ menu: NSMenu) {
        phoneUpdate.isHidden = phase != .background || holding || player != nil
        alerts.refresh()
        refreshRecovery()
        if menu !== diagnosis { fillDiagnosis() }
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        if menu === diagnosis { refreshRecovery(); fillDiagnosis() }
    }
    func applicationDidBecomeActive(_ notification: Notification) { if menuReady { alerts.refresh() } }
    func applicationWillTerminate(_ notification: Notification) {
        stopRecovery()
        if phase == .unlocking { clearUnlock() }
        if let p = player, p.isRunning { p.interrupt() }
        if holding { stopKeeper() }
        alerts.detach()
        SecureLink.shared.shutdown()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openOrFocus()
        return true
    }
    private func update(_ next:Phase,_ text:String) {
        phase = next
        holdItem.isEnabled = next != .unlocking && next != .connecting && next != .closing && next != .exiting
        heading.title = "日曜 · " + text
        item.button?.toolTip = "日曜 · " + text
        defaults.set(text,forKey:"mirrorStatus")
        switch next {
        case .visible: windowButton.title = "关闭投屏窗口，助手留在后台"
        case .closing: windowButton.title = "重新打开投屏"
        case .unlocking: windowButton.title = "取消解锁，转到后台"
        case .recovering: windowButton.title = "取消恢复投屏，转到后台"
        default: windowButton.title = "打开投屏窗口"
        }
    }
    private func standby() {
        reopen = false
        attempt = UUID()
        update(.background,"后台运行 · 未投屏")
    }
    @objc private func requestUnlock() {
        guard let p = player, p.isRunning, let id = device, phase == .visible else { openOrFocus(); return }
        queue.async {
            let state = PhoneLock.read(id)
            DispatchQueue.main.async {
                guard self.player === p && self.phase == .visible else { return }
                if state == .unlocked { self.openOrFocus(); return }
                self.reopen = true
                self.update(.closing,"正在切换至手机验证…")
                p.interrupt()
            }
        }
    }
    // End mirroring upon an explicit relock. Never wake a locked handset
    // just because the display went to sleep. A new click may start a new wait.
    private func watchVisibleLock(_ p:Process,_ id:String) {
        queue.asyncAfter(deadline:.now()+2) { [weak self, weak p] in
            guard let self = self, let p = p, p.isRunning else { return }
            let state = PhoneLock.read(id)
            DispatchQueue.main.async {
                guard self.player === p, p.isRunning, self.phase == .visible else { return }
                if state == .locked {
                    if self.holding { self.stopKeeper(); self.reportHold("手机已锁，保活已停止") }
                    self.update(.closing,"手机已锁 · 暂停投屏")
                    p.interrupt()
                } else if self.keeper == nil { self.watchVisibleLock(p,id) }
            }
        }
    }
    @objc private func toggleWindow() {
        if phase == .unlocking { cancelUnlock(); return }
        if phase == .visible, let p = player, p.isRunning {
            update(.closing,"正在关闭投屏…")
            p.interrupt()
        } else if phase == .recovering {
            recovery.cancelWindow()
            clearSensitiveIntent()
            standby()
        }
        else { openOrFocus() }
    }
    private func openOrFocus() {
        guard setup == nil, menuReady, phase != .exiting else { return }
        alerts.refresh()
        if phase == .unlocking {
            if keyboard?.isRunning == true { activateKeyboard() }
            else { unlockPanel.show(); wakeForUnlock() }
            return
        }
        if phase == .closing { reopen = true; return }
        if let p = player {
            if p.isRunning {
                if let id = device { goToNotification(p,id,initial:false) }
                if let app = NSRunningApplication(processIdentifier:p.processIdentifier) {
                    app.unhide()
                    app.activate(options:[.activateAllWindows,.activateIgnoringOtherApps])
                }
            } else { reopen = true }
            return
        }
        guard phase != .connecting else { return }
        cancelCheck()
        recovery.cancelWindow()
        let previous = device
        update(.connecting,"正在连接手机…")
        let token = UUID()
        attempt = token
        queue.async {
            let link: Link
            if let last = previous, !last.hasPrefix("127.0.0.1:"), verifiedCable() == last {
                link = .cable(last)
            } else {
                var result = Link.retry
                while case .retry = result {
                    guard DispatchQueue.main.sync(execute:{ self.attempt == token }) else { return }
                    result = self.choose()
                }
                link = result
            }
            DispatchQueue.main.async {
                guard self.attempt == token, self.phase == .connecting else { return }
                switch link {
                case let .wifi(id):
                    guard SecureLink.shared.ready(id) else {
                        self.recordFailure(SecureLink.shared.lastFailure(),window:true)
                        return
                    }
                    self.acceptWiFi(id)
                    self.prepareMirror(id,allowRecovery:true,automatic:false)
                case let .cable(id):
                    self.cancelCheck()
                    self.recovery = Recovery()
                    self.prepareMirror(id,allowRecovery:false,automatic:false)
                case .waitForWiFi:
                    self.recordFailure(SecureLink.shared.lastFailure(),window:true)
                case .quit, .retry:
                    self.clearSensitiveIntent()
                    if previous == nil { self.finish(false) } else {
                        self.standby()
                        if self.recovery.offline { self.scheduleCheck(after:self.recovery.delay) }
                    }
                }
            }
        }
    }
    @objc private func end() { finish(false) }
    @objc private func disableWifi() { finish(true) }
    private func finish(_ disable: Bool) {
        if phase == .unlocking { clearUnlock() }
        guard phase != .exiting else { return }
        if holding { stopKeeper() }
        stopRecovery()
        disableOnExit = disable
        reopen = false
        attempt = UUID()
        update(.exiting,disable ? "正在关闭无线调试…" : "正在退出助手…")
        alerts.detach()
        if let p = player {
            if p.isRunning { p.interrupt() }
            return
        }
        completeExit()
    }
    private func completeExit() {
        guard disableOnExit else { NSApp.terminate(nil); return }
        let last = device
        queue.async {
            self.closePort(last ?? "")
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    func alert(_ title: String,_ detail: String,_ labels: [String]) -> Int {
        DispatchQueue.main.sync {
            let a = NSAlert()
            a.messageText = title
            a.informativeText = detail
            for l in labels { a.addButton(withTitle:l) }
            NSApp.activate(ignoringOtherApps:true)
            return a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        }
    }
    func choose() -> Link {
        let usb = verifiedCable()
        let ip = usb.flatMap(wlan)
        if let id = SecureLink.shared.open(preferredIP:ip, explicit:true) { return .wifi(id) }
        if let u=usb, adb("-s",u,"shell","getprop","service.adb.tcp.port") != "5555" {
            let pick = alert("手机的调试端口已关闭","加密服务需要连接手机本机 ADB 5555。开启后该端口也会在局域网监听，其他调试工具可能使用明文。仅在可信网络开启。本助手只使用验证通过的加密连接或 USB。",["只用 USB","开启并重试","取消"])
            if pick == 0 { defaults.set("USB 直连",forKey:"linkStatus"); return .cable(u) }
            guard pick == 1, verifiedCable() == u, let ip = ip, let net = router(ip),
                  net == networkHash else { return .quit }
            adb("-s",u,"tcpip","5555")
            Thread.sleep(forTimeInterval:2)
            return .retry
        }
        // No modal retry for a Wi-Fi outage. Only explicit choices involving
        // a verified cable can interrupt the user.
        guard let usb else { return .waitForWiFi }
        let choice = alert("暂时无法无线投屏",SecureLink.shared.lastFailure(),
                           ["等待无线重连","改用 USB","取消"])
        if choice == 1, verifiedCable() == usb {
            defaults.set("USB 直连",forKey:"linkStatus")
            return .cable(usb)
        }
        return choice == 0 ? .waitForWiFi : .quit
    }
    func closePort(_ id: String) {
        let usb = verifiedCable()
        let chosen = usb ?? id
        if !chosen.isEmpty, secureDevice(chosen), adb("-s",chosen,"usb").contains("restarting in USB mode") {
            _ = alert("已切回 USB 调试","手机已接受关闭 ADB 5555 的指令。下次需要无线时请先插线。",["好"])
        } else {
            _ = alert("未能确认无线调试已关闭","请在手机开发者选项里关闭 USB 调试，或重启手机。",["好"])
        }
    }
    private func launch(_ id: String, allowRecovery: Bool) {
        guard player == nil, phase != .exiting else { return }
        let wireless = id.hasPrefix("127.0.0.1:")
        let kind = wireless ? "加密无线投屏" : "USB 投屏"
        let quality = videoQuality.selection
        let typing = mirrorKeyboard.selection
        let p = Process()
        p.executableURL = binary.appendingPathComponent("scrcpy")
        p.environment = localEnv()
        p.arguments = ["--serial",id,"--force-adb-forward","--turn-screen-off","--keep-active", holding ? "--no-cleanup" : "--power-off-on-close",
                       quality.argument,"--window-title","日曜 · " + kind] + typing.arguments
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] finished in
            DispatchQueue.main.async {
                self?.didClose(finished,id,allowRecovery && wireless)
            }
        }
        do {
            try p.run()
            player = p
            videoQuality.playing = quality
            mirrorKeyboard.playing = typing
            device = id
            alerts.attach(id)
            update(.visible,kind)
            goToNotification(p,id,initial:true)
            if !holding { watchVisibleLock(p,id) }
            if holding && keeper == nil {
                DispatchQueue.main.asyncAfter(deadline:.now()+1.8) {
                    if self.device == id && self.phase != .exiting { self.ensureKeeper(id) }
                }
            }
        } catch {
            route = nil
            if holding { stopKeeper() }
            standby()
            let prompt = NSAlert()
            prompt.messageText = "无法启动投屏窗口"
            prompt.informativeText = error.localizedDescription
            prompt.runModal()
        }
    }
    private func didClose(_ p:Process, _ id:String,_ allowRecovery:Bool) {
        guard player === p else { return }
        player = nil
        videoQuality.playing = nil
        mirrorKeyboard.playing = nil
        if phase == .exiting { completeExit(); return }
        if reopen { standby(); openOrFocus(); return }
        // A normal close, including the red window button, only ends scrcpy.
        let forced = interruptedPlayer === p
        interruptedPlayer = nil
        if phase == .closing || (!forced && (p.terminationReason == .uncaughtSignal || p.terminationStatus == 0)) {
            standby()
            return
        }
        if holding { stopKeeper() }
        clearSensitiveIntent()
        guard allowRecovery && (forced || p.terminationStatus == 2) && automatic else {
            standby()
            update(.background,"投屏已中断 · 点此菜单重开")
            return
        }
        // Exit 2 means device loss. Red-button closes never reach this branch.
        if inactive.isEmpty { recovery.requestWindow() }
        if !recovery.offline { recovery.lost("投屏连接中断，正在检查手机") }
        update(.recovering,"正在恢复无线投屏…")
        scheduleCheck(after:2)
    }
}
let app = NSApplication.shared
let delegate = Mirror()
app.delegate = delegate
app.run()
