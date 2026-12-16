import Cocoa

/// Keep slow work off the main queue. No app menu or reconnect loop is
/// installed until both enrollment and runtime verification have succeeded.
final class SetupAssistant {
    private let queue: DispatchQueue
    private let completed: (Bool) -> Void
    private var panel: NSPanel?
    private let label = NSTextField(labelWithString:"")
    private let updating: Bool

    init(queue:DispatchQueue, updating:Bool, completion:@escaping (Bool) -> Void) {
        self.queue = queue
        self.updating = updating
        self.completed = completion
    }
    private func ask(_ title:String,_ text:String,_ choices:[String]) -> Int {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        for choice in choices { alert.addButton(withTitle:choice) }
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps:true)
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
    private func working(_ status:String) {
        let window = NSPanel(contentRect:NSRect(x:0,y:0,width:444,height:102),
                             styleMask:[.titled],backing:.buffered,defer:false)
        window.title = "日曜 · 安装与配对"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        label.frame = NSRect(x:24,y:52,width:400,height:25)
        label.stringValue = status
        window.contentView?.addSubview(label)
        let bar = NSProgressIndicator(frame:NSRect(x:24,y:27,width:396,height:12))
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        window.contentView?.addSubview(bar)
        window.center()
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
        panel = window
    }
    private func closeProgress() { panel?.close(); panel = nil }
    func begin() {
        if MirrorRuntime.ready { ready(); return }
        let choice = ask("为日曜准备投屏工具",
            "首次使用需要 scrcpy 5.1 和 ADB。日曜可从 GitHub 上的 Genymobile 官方发布页下载并校验约 13 MB 的文件。也可以选择已下载的 scrcpy-macos-aarch64-v5.1.tar.gz。工具仅保存在当前 Mac 账户中。",
            ["下载并校验","选择本地压缩包…","取消"])
        var archive: URL?
        if choice == 1 {
            let picker = NSOpenPanel()
            picker.title = "选择 scrcpy-macos-aarch64-v5.1.tar.gz"
            picker.canChooseDirectories = false
            picker.allowsMultipleSelection = false
            guard picker.runModal() == .OK, let url = picker.url else { completed(false); return }
            archive = url
        } else if choice != 0 { completed(false); return }
        working(archive == nil ? "正在下载并校验官方投屏工具…" : "正在校验并安装本地投屏工具…")
        queue.async { [self,archive] in
            do {
                try MirrorRuntime.prepare(archive:archive)
                DispatchQueue.main.async { self.closeProgress(); self.ready() }
            } catch {
                DispatchQueue.main.async {
                    self.closeProgress()
                    if self.ask("工具准备失败",error.localizedDescription,["重试","取消"]) == 0 {
                        self.begin()
                    } else { self.completed(false) }
                }
            }
        }
    }
    private func ready() {
        if !updating, TunnelTrust.binding() != nil, TunnelTrust.identity() != nil,
           (try? ClientKeys.check(TunnelTrust.identityFolder)) != nil {
            completed(true)
            return
        }
        let title = updating ? "通过 USB 更新月涵" : "将日曜与月涵配对"
        let text = """
        1. 两端连入同一可信 Wi-Fi，只用数据线连接一部自己的手机。
        2. 解锁手机，打开 USB 调试，并在手机上核实这台 Mac 的授权。
        3. 日曜会安装或更新月涵和月涵通知，核对安装包并交换公开的配对信息。请在手机上确认安装。

        支持具备 APK 与调试兼容能力的鸿蒙 4.2.0 系列和 Android。此次配对不会开启无线调试或授予通知使用权。
        """
        guard ask(title,text,[updating ? "更新并核对" : "安装并配对","取消"]) == 0 else { completed(false); return }
        startPairing()
    }
    private func startPairing() {
        working("正在准备 USB 配对…")
        queue.async { [self] in
            let installer = Enrollment(home:TunnelTrust.home, resources:resources,
                command:{ run(adbURL.path,$0,$1) }, gateway:router,
                progress:{ status in DispatchQueue.main.async { self.label.stringValue = status } })
            do {
                let address = try installer.enroll()
                DispatchQueue.main.async {
                    self.closeProgress()
                    defaults.set(address,forKey:"lastIPv4")
                    let text = """
                    保持 USB 连接，在手机打开「月涵」，允许显示运行通知，点「启动加密连接」，然后选择「继续连接」。

                    要同步消息，请在月涵的「通知同步」里单独授权。无线模式需要另行同意开放 ADB 5555，只限可信局域网。
                    """
                    let result = self.ask("已核对手机和 Mac",text,["继续连接",self.updating ? "返回菜单" : "稍后再用"])
                    self.completed(result == 0)
                }
            } catch {
                DispatchQueue.main.async {
                    self.closeProgress()
                    let message = (error as? SetupError)?.errorDescription ?? "无法准备本机配对资料。请检查目录权限、可用空间和系统时间。"
                    if self.ask("未完成 USB 配对",message,["重试","取消"]) == 0 { self.startPairing() }
                    else { self.completed(false) }
                }
            }
        }
    }
}
