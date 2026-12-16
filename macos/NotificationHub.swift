import Cocoa
import UserNotifications
import CryptoKit

struct PhoneNotice: Codable {
    let app: String
    let sender: String
    let body: String
    let key: String
    let test: Bool?
    var route: String? = nil
}
func cleanPhoneText(_ raw: String, _ n: Int) -> String {
    let s = raw.unicodeScalars.filter { ![0x202A,0x202B,0x202C,0x202D,0x202E,0x2066,0x2067,0x2068,0x2069].contains($0.value) }
    return String(String(s).components(separatedBy:.controlCharacters).joined(separator:" ")
        .split(whereSeparator: { $0.isWhitespace }).joined(separator:" ").prefix(n))
}
final class NotificationHub: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private let toggle = NSMenuItem()
    private let preview = NSMenuItem()
    private let state = NSMenuItem()
    private let check = NSMenuItem()
    var openMirror: ((String?) -> Void)?
    private var session = UUID()
    private var device: String?
    private var relay: NotificationRelay?
    private var enabled: Bool { !defaults.bool(forKey:"disablePhoneAlerts") }
    private var details: Bool { !defaults.bool(forKey:"hidePhonePreview") }
    private var requesting = false
    private var noticeGeneration = UUID()

    func install(_ menu: NSMenu) {
        center.delegate = self
        menu.addItem(state)
        for (button,title,action) in [
            (toggle,"同步手机通知",#selector(changeEnabled)),
            (preview,"显示发送人和消息预览",#selector(changePreview)),
            (check,"测试 Mac 提醒",#selector(testAlert))
        ] {
            button.title = title
            button.action = action
            button.target = self
            menu.addItem(button)
        }
        let settings = menu.addItem(withTitle:"打开 Mac 通知设置…",action:#selector(showSettings),keyEquivalent:"")
        settings.target = self
        menu.addItem(.separator())
        paint(enabled ? "等待手机连接" : "已暂停")
    }
    private func paint(_ text: String) {
        state.title = "手机通知 · " + text
        defaults.set(text,forKey:"alertStatus")
        toggle.state = enabled ? .on : .off
        preview.state = details ? .on : .off
    }
    @objc private func changeEnabled() {
        let value = !enabled
        defaults.set(!value,forKey:"disablePhoneAlerts")
        if value { begin() }
        else { stopRelay(); paint("已暂停") }
    }
    @objc private func changePreview() {
        defaults.set(details,forKey:"hidePhonePreview")
        preview.state = details ? .on : .off
        if !details { center.removeAllDeliveredNotifications() }
    }
    @objc private func showSettings() {
        if let url = URL(string:"x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=local.scrcpy.mirror.wifi.public") {
            NSWorkspace.shared.open(url)
        }
    }
    func attach(_ id: String) {
        if device == id { refresh(); return }
        if device != nil { stopRelay(clear:false) }
        device = id
        begin()
    }
    func recovering() {
        noticeGeneration = UUID()
        guard enabled else { return }
        paint("等待手机重新连接")
    }
    func requestRestorePermission() {
        center.requestAuthorization(options:[.alert,.sound]) { ok,_ in
            if !ok { defaults.set("未获通知授权",forKey:"restoreNoticeStatus") }
        }
    }
    func recoveryNotice() {
        let id = "local.scrcpy.connection.restored"
        noticeGeneration = UUID()
        let token = noticeGeneration.uuidString
        defaults.set("等待授权",forKey:"restoreNoticeStatus")
        center.getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                guard let self, self.noticeGeneration.uuidString == token,
                      let active = self.device, SecureLink.shared.ready(active),
                      !defaults.bool(forKey:"disableRecoveryNotice") else { return }
                guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                    defaults.set("未获通知授权",forKey:"restoreNoticeStatus")
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = "手机加密连接已恢复"
                content.body = "两端已通过验证，点击可查看投屏。"
                content.threadIdentifier = id
                content.userInfo = ["recovered":token]
                let request = UNNotificationRequest(identifier:id,content:content,trigger:nil)
                self.center.add(request) { error in
                    defaults.set(error == nil ? "已提交" : "发送失败",forKey:"restoreNoticeStatus")
                    guard error == nil else { return }
                    DispatchQueue.main.asyncAfter(deadline:.now()+2) {
                        self.center.getDeliveredNotifications { entries in
                            if entries.contains(where:{ $0.request.identifier == id && $0.request.content.userInfo["recovered"] as? String == token }) {
                                defaults.set("已送达",forKey:"restoreNoticeStatus")
                            }
                        }
                    }
                }
            }
        }
    }
    func detach() {
        noticeGeneration = UUID()
        stopRelay()
        device = nil
        paint(enabled ? "等待手机连接" : "已暂停")
    }
    private func stopRelay(clear: Bool = true) {
        session = UUID()
        relay?.stop()
        relay = nil
        guard clear else { return }
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }
    private func authorize(_ action: @escaping () -> Void) {
        guard !requesting else { return }
        requesting = true
        center.requestAuthorization(options:[.alert,.sound]) { [weak self] ok, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.requesting = false
                if ok { action() }
                else { self.paint("请在系统设置中允许通知") }
                if self.enabled && self.relay == nil && ok && self.device != nil { self.connect() }
            }
        }
    }
    func refresh() {
        guard enabled, relay == nil, device != nil, !requesting else { return }
        center.getNotificationSettings { [weak self] settings in
            if settings.authorizationStatus == .authorized {
                DispatchQueue.main.async { self?.connect() }
            }
        }
    }
    private func begin() {
        guard enabled else { paint("已暂停"); return }
        guard device != nil else { paint("等待手机连接"); return }
        paint("等待 Mac 通知权限")
        authorize { }
    }
    private func connect() {
        guard enabled, relay == nil, let id = device else { return }
        let token = session
        let link = NotificationRelay()
        relay = link
        paint("正在接收")
        link.start(id, status:{ [weak self] s in
            DispatchQueue.main.async {
                guard let self = self, self.session == token else { return }
                self.paint(s)
            }
        }, receive:{ [weak self] notice in
            DispatchQueue.main.async {
                guard let self = self, self.session == token, self.enabled, self.device != nil else { return }
                self.deliver(notice)
            }
        })
    }
    @objc private func testAlert() {
        authorize {
            self.deliver(PhoneNotice(app:"日曜", sender:"本机测试", body:"Mac 通知已开启。点击这条提醒可打开投屏窗口。", key:"mac.test",test:true))
        }
    }
    private func deliver(_ notice: PhoneNotice) {
        let c = UNMutableNotificationContent()
        let app = cleanPhoneText(notice.app,40)
        let include = details || notice.test == true
        let who = include ? cleanPhoneText(notice.sender,64) : ""
        let body = include ? cleanPhoneText(notice.body,140) : ""
        c.title = app.isEmpty ? "手机通知" : app
        if !who.isEmpty && who != app { c.subtitle = who }
        c.body = body.isEmpty ? "收到一条新通知，点击查看手机。" : body
        c.threadIdentifier = digest(app)
        c.sound = .default
        let token = session
        if notice.test == true {
            c.userInfo = ["check":true]
            defaults.set("sending",forKey:"testResult")
        }
        if let route = notice.route, route.count == 32, route.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }) {
            c.userInfo["route"] = route
        }
        if notice.test == true { defaults.set(c.userInfo["route"] != nil,forKey:"testHasRoute") }
        let req = UNNotificationRequest(identifier:digest(notice.key),content:c,trigger:nil)
        center.add(req) { [weak self] error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if self.session != token { self.center.removeDeliveredNotifications(withIdentifiers:[req.identifier]); return }
                if error != nil { self.paint("发送失败，请检查通知设置") }
                if notice.test == true && error == nil {
                    defaults.set("accepted",forKey:"testResult")
                    DispatchQueue.main.asyncAfter(deadline:.now()+2.0) {
                        self.center.getDeliveredNotifications { delivered in
                            let confirmed = delivered.contains {
                                $0.request.identifier == req.identifier && $0.request.content.title == c.title &&
                                $0.request.content.subtitle == c.subtitle && $0.request.content.body == c.body
                            }
                            if confirmed {
                                defaults.set("delivered",forKey:"testResult")
                                defaults.set(Date().timeIntervalSince1970,forKey:"testDeliveryTime")
                            }
                        }
                    }
                }
            }
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler reply: @escaping (UNNotificationPresentationOptions) -> Void) {
        reply([.banner,.list,.sound])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler reply: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
                if response.notification.request.content.userInfo["check"] as? Bool == true {
                    defaults.set(Date().timeIntervalSince1970,forKey:"testClickTime")
                }
                self?.openMirror?(response.notification.request.content.userInfo["route"] as? String)
            }
            reply()
        }
    }
}
