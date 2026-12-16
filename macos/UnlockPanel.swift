import AppKit

/// A nonmodal guide. Keyboard input belongs to scrcpy's separate USB window.
final class UnlockPanel: NSObject, NSWindowDelegate {
    private let onKeyboard: () -> Void
    private let onWake: () -> Void
    private let onCancel: () -> Void
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 476, height: 324),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let keyboard = NSButton(title: "启用 Mac 键盘", target: nil, action: nil)
    private let indicator = NSImageView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private var presented = false

    init(onKeyboard: @escaping () -> Void, onWake: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.onKeyboard = onKeyboard
        self.onWake = onWake
        self.onCancel = onCancel
        super.init()
        window.title = "scrcpy 无线投屏"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        guard let view = window.contentView else { return }

        let symbol = NSImageView()
        symbol.image = NSImage(systemSymbolName: "lock.iphone", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil)
        symbol.symbolConfiguration = .init(pointSize: 26, weight: .medium)
        symbol.contentTintColor = .controlAccentColor
        let title = NSTextField(labelWithString: "请先解锁手机")
        title.font = .systemFont(ofSize: 21, weight: .semibold)
        let header = NSStackView(views: [symbol, title])
        header.spacing = 10
        header.alignment = .centerY

        let intro = NSTextField(wrappingLabelWithString: "在手机上用指纹解锁，或上划到系统密码页。解锁后会自动继续投屏。")
        let guide = NSTextField(wrappingLabelWithString: "要使用 Mac 键盘，请先确认下方显示加密无线或 USB 连接。点「启用 Mac 键盘」，看着手机系统密码页，在新开的键盘窗口手动输入。")
        for label in [intro, guide, status] {
            label.font = .systemFont(ofSize: 14)
            label.isSelectable = false
            label.maximumNumberOfLines = 0
        }
        guide.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 13, weight: .medium)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        indicator.symbolConfiguration = .init(pointSize: 16, weight: .medium)
        let state = NSStackView(views: [indicator, status])
        state.alignment = .centerY
        state.spacing = 10
        state.edgeInsets = NSEdgeInsets(top: 12, left: 13, bottom: 12, right: 13)
        let box = NSBox()
        box.boxType = .custom
        box.titlePosition = .noTitle
        box.borderWidth = 0
        box.cornerRadius = 10
        box.fillColor = .controlBackgroundColor
        box.contentViewMargins = .zero
        box.contentView = state

        let wake = NSButton(title: "唤醒手机", target: self, action: #selector(wakePhone))
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelPanel))
        keyboard.target = self
        keyboard.action = #selector(enableKeyboard)
        for button in [wake, cancel, keyboard] {
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.keyEquivalent = ""
        }
        let spacer = NSView()
        let actions = NSStackView(views: [wake, spacer, cancel, keyboard])
        actions.alignment = .centerY
        actions.spacing = 8

        let column = NSStackView(views: [header, intro, guide, box, actions])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 14
        column.setCustomSpacing(20, after: box)
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(column)
        for row in [intro, guide, box, actions] {
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: view.topAnchor, constant: 22),
            column.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            column.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            column.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -22),
            box.heightAnchor.constraint(greaterThanOrEqualToConstant: 62),
            indicator.widthAnchor.constraint(equalToConstant: 21),
            keyboard.widthAnchor.constraint(greaterThanOrEqualToConstant: 142),
            spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 4)
        ])
        update(available: false, encrypted: false, running: false, message: nil)
        window.center()
    }

    func show() {
        presented = true
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func update(available: Bool, encrypted: Bool, running: Bool, message: String?) {
        keyboard.isEnabled = available || running
        keyboard.title = running ? "切换到键盘窗口" : "启用 Mac 键盘"
        let fallback = running ? "键盘已连接。只在手机显示系统密码页时输入。"
            : (available ? (encrypted ? "TLS 1.3 双向验证已通过。可用加密无线键盘。" : "USB 已连接。可以启用 Mac 键盘。") : "等待连接验证。也可以直接在手机上解锁。")
        let note = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        status.stringValue = note.isEmpty ? fallback : note
        status.toolTip = status.stringValue
        let icon = running ? "keyboard" : (available ? "checkmark.shield.fill" : "lock.shield")
        indicator.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        indicator.contentTintColor = available || running ? .systemGreen : .secondaryLabelColor
    }

    func hide() {
        presented = false
        window.orderOut(nil)
    }

    @objc private func enableKeyboard() { if presented && keyboard.isEnabled { onKeyboard() } }
    @objc private func wakePhone() { if presented { onWake() } }
    @objc private func cancelPanel() {
        guard presented else { return }
        hide()
        onCancel()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancelPanel()
        return false
    }
}
