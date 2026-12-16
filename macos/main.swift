import Cocoa
import CryptoKit

let root = Bundle.main.bundleURL.appendingPathComponent("Contents")
let resources = root.appendingPathComponent("Resources")
let binary = root.appendingPathComponent("MacOS")
let adbURL = binary.appendingPathComponent("adb")
let defaults = UserDefaults.standard
func digest(_ s: String) -> String {
    SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
}
func saved(_ key: String) -> String {
    (try? String(contentsOf: resources.appendingPathComponent(key + ".sha256"), encoding: .utf8))?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
}
let phoneHash = saved("Phone")
let networkHash = saved("Router")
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
    env["SCRCPY_SERVER_PATH"] = resources.appendingPathComponent("scrcpy-server").path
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

enum Link { case wifi(String), cable(String), retry, quit }
enum Phase { case background, connecting, unlocking, visible, closing, recovering, exiting }
final class Mirror: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private let heading = NSMenuItem()
    private let connectionLabel = NSMenuItem()
    private let windowButton = NSMenuItem()
    private let alerts = NotificationHub()
    private var player: Process?
    private var device: String?
    private var phase = Phase.background
    private var reopen = false
    private var disableOnExit = false
    private let queue = DispatchQueue(label:"local.scrcpy.connection")
    private var attempt = UUID()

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
                       "--window-title",kind + " · 请看着手机手动输入","--window-width","480","--window-height","240"]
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
    private func pollUnlock(_ id:String, _ token:UUID, _ recover:Bool) {
        guard phase == .unlocking, attempt == token else { return }
        if Date() >= unlockDeadline { cancelUnlock(); return }
        let used = keyboardSerial
        queue.asyncAfter(deadline:.now()+0.7) {
            guard DispatchQueue.main.sync(execute:{ self.phase == .unlocking && self.attempt == token }) else { return }
            let verified = secureDevice(id)
            let state = verified ? PhoneLock.read(id) : .unknown
            DispatchQueue.main.async {
                guard self.phase == .unlocking, self.attempt == token else { return }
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
                    self.prepareMirror(id,allowRecovery:recover,automatic:false)
                    return
                }
                self.reflectUnlock()
                self.pollUnlock(id,token,recover)
            }
        }
    }
    private func prepareMirror(_ id:String,allowRecovery:Bool,automatic:Bool) {
        guard player == nil, phase != .exiting else { return }
        let token = UUID()
        attempt = token
        device = id
        alerts.attach(id)
        update(.connecting,"正在检查手机锁定状态…")
        queue.async {
            let online = secureDevice(id)
            let state = online ? PhoneLock.read(id) : .unknown
            DispatchQueue.main.async {
                guard self.attempt == token, self.phase == .connecting else { return }
                if state == .unlocked {
                    self.launch(id,allowRecovery:allowRecovery)
                    return
                }
                if self.holding && self.keeper != nil { self.stopKeeper() }
                guard online, !automatic else {
                    self.route = nil
                    if self.holding { self.stopKeeper() }
                    self.standby()
                    self.update(.background,online ? "手机已锁 · 点菜单继续" : "连接中断 · 点菜单重试")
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
            NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(endHoldOnSleep),name:name,object:nil)
        }
    }
    @objc private func endHoldOnSleep() {
        DispatchQueue.main.async {
            if self.phase == .unlocking { self.cancelUnlock() }
            else if self.phase == .connecting {
                self.route = nil
                if self.holding { self.stopKeeper() }
                self.standby()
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
    private func statusHint(_ text:String) { item.button?.toolTip = text }


    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.set("未启用",forKey:"keyboardStatus")
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName:"iphone.radiowaves.left.and.right",accessibilityDescription:"scrcpy 无线投屏")
        let menu = NSMenu()
        menu.addItem(heading)
        menu.addItem(connectionLabel)
        connectionLabel.title = "正在核实连接方式…"
        menu.addItem(windowButton)
        let unlock = menu.addItem(withTitle:"用 Mac 键盘解锁手机…", action:#selector(requestUnlock), keyEquivalent:"")
        unlock.target = self
        windowButton.target = self
        windowButton.action = #selector(toggleWindow)
        menu.addItem(.separator())
        configureHold(menu)
        alerts.openMirror = { [weak self] token in self?.openNotice(token) }
        alerts.install(menu)
        let stop = menu.addItem(withTitle:"退出助手，保留无线调试", action:#selector(end),keyEquivalent:"q")
        stop.target = self
        let disable = menu.addItem(withTitle:"退出并关闭无线调试",action:#selector(disableWifi),keyEquivalent:"")
        disable.target = self
        item.menu = menu
        menu.delegate = self
        if CommandLine.arguments.contains("--resume-background") {
            standby()
            let token = attempt
            queue.async {
                let id = SecureLink.shared.open(explicit:true)
                DispatchQueue.main.async {
                    guard self.phase == .background, self.attempt == token else {return}
                    if let id = id {
                        self.device = id
                        self.alerts.attach(id)
                    } else { self.update(.background,"等待手机 · 请打开投屏重试") }
                }
            }
        } else { openOrFocus() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func menuWillOpen(_ menu: NSMenu) {
        alerts.refresh()
        connectionLabel.title = defaults.string(forKey:"linkStatus") ?? "等待安全连接"
    }
    func applicationDidBecomeActive(_ notification: Notification) { alerts.refresh() }
    func applicationWillTerminate(_ notification: Notification) {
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
        heading.title = text
        item.button?.toolTip = text
        defaults.set(text,forKey:"mirrorStatus")
        switch next {
        case .visible: windowButton.title = "关闭投屏窗口，助手留在后台"
        case .closing: windowButton.title = "重新打开投屏"
        case .unlocking: windowButton.title = "取消解锁，转到后台"
        case .recovering: windowButton.title = "取消重连，转到后台"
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
        } else if phase == .recovering { standby() }
        else { openOrFocus() }
    }
    private func openOrFocus() {
        guard phase != .exiting else { return }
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
        let previous = device
        update(.connecting,"正在连接手机…")
        let token = UUID()
        attempt = token
        queue.async {
            let link: Link
            if let last = previous, let verified = backgroundDevice(last,allowUSB:false) {
                link = verified.hasPrefix("127.0.0.1:") ? .wifi(verified) : .cable(verified)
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
                case let .wifi(id), let .cable(id): self.prepareMirror(id,allowRecovery:true,automatic:false)
                case .quit, .retry:
                    self.route = nil
                    if previous == nil { self.finish(false) } else { self.standby() }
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
    func problem(_ message: String, _ usb: String?) -> Link {
        let buttons = usb == nil ? ["重试","退出"] : ["重试","改用 USB","退出"]
        let pick = alert("暂时无法无线投屏",message,buttons)
        if pick == 0 { return .retry }
        if pick == 1, let u = usb { return .cable(u) }
        return .quit
    }
    func choose() -> Link {
        let usb = verifiedCable()
        let ip = usb.flatMap(wlan)
        if let id = SecureLink.shared.open(preferredIP:ip, explicit:true) { return .wifi(id) }
        if let u=usb, adb("-s",u,"shell","getprop","service.adb.tcp.port") != "5555" {
            let pick = alert("手机的调试端口已关闭","加密服务需要连接手机本机 ADB 5555。开启后该端口也会在局域网监听，其他调试工具可能使用明文。仅在可信网络开启。本助手只使用验证通过的加密连接或 USB。",["只用 USB","开启并重试","取消"])
            if pick == 0 { defaults.set("USB 直连",forKey:"linkStatus"); return .cable(u) }
            guard pick == 1, verifiedCable() == u, let ip = ip, let net = router(ip),
                  net == networkHash || net == defaults.string(forKey:"trustedRouter") else { return .quit }
            adb("-s",u,"tcpip","5555")
            Thread.sleep(forTimeInterval:2)
            return .retry
        }
        let explanation = SecureLink.shared.lastFailure() + "。请在手机上打开「投屏加密连接」并启动服务，保持两端在同一可信网络。手机重启后可能需要接一次 USB。助手不会改用明文无线连接。"
        let choice = problem(explanation,usb)
        if case .cable = choice { defaults.set("USB 直连",forKey:"linkStatus") }
        return choice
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
        let p = Process()
        p.executableURL = binary.appendingPathComponent("scrcpy")
        p.environment = localEnv()
        p.arguments = ["--serial",id,"--force-adb-forward","--turn-screen-off","--keep-active", holding ? "--no-cleanup" : "--power-off-on-close",
                       "--window-title","\(kind) · HUAWEI"]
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
            device = id
            alerts.attach(id)
            update(.visible,kind + " · HUAWEI")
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
        if phase == .exiting { completeExit(); return }
        if reopen { standby(); openOrFocus(); return }
        // A normal close, including the red window button, only ends scrcpy.
        if phase == .closing || p.terminationReason == .uncaughtSignal || p.terminationStatus == 0 {
            standby()
            return
        }
        if holding { stopKeeper() }
        guard allowRecovery && p.terminationStatus == 2 else {
            standby()
            update(.background,"投屏已中断 · 点此菜单重开")
            return
        }
        update(.recovering,"正在恢复无线投屏…")
        let token = UUID()
        attempt = token
        queue.asyncAfter(deadline:.now()+3) {
            guard DispatchQueue.main.sync(execute:{ self.attempt == token }) else { return }
            let found = backgroundDevice(id,allowUSB:false)
            DispatchQueue.main.async {
                guard self.attempt == token, self.phase == .recovering else { return }
                if let live = found { self.prepareMirror(live,allowRecovery:false,automatic:true) }
                else { self.standby() }
            }
        }
    }
}
let app = NSApplication.shared
let delegate = Mirror()
app.delegate = delegate
app.run()
