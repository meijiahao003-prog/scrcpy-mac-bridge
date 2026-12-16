import AppKit

// Only the ordinary video window uses this preference. Physical key events go
// directly from the focused scrcpy window to Android's own input method.
enum MirrorKeyboard: String, CaseIterable {
    case physical = "uhid"
    case text = "text"
    case legacy = "sdk"

    var title: String {
        switch self {
        case .physical: return "外接键盘"
        case .text: return "文字优先"
        case .legacy: return "原版兼容"
        }
    }
    var arguments: [String] {
        switch self {
        case .physical: return ["--keyboard=uhid"]
        case .text: return ["--keyboard=sdk", "--prefer-text"]
        case .legacy: return ["--keyboard=sdk"]
        }
    }
}

final class MirrorKeyboardMenu: NSObject {
    static let key = "mirrorKeyboardMode"
    private let settings: UserDefaults
    private let root = NSMenuItem()
    private let submenu = NSMenu()
    private let hint = NSMenuItem()
    private let status = NSMenuItem()
    private var options: [NSMenuItem] = []
    private(set) var selection: MirrorKeyboard
    var playing: MirrorKeyboard? { didSet { refresh() } }

    init(settings: UserDefaults) {
        self.settings = settings
        selection = settings.string(forKey: Self.key).flatMap(MirrorKeyboard.init(rawValue:)) ?? .physical
        super.init()
    }

    func install(in menu: NSMenu) {
        menu.addItem(root)
        root.submenu = submenu
        submenu.autoenablesItems = false
        for mode in MirrorKeyboard.allCases {
            let item = submenu.addItem(withTitle: mode.title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.isEnabled = true
            options.append(item)
        }
        submenu.addItem(.separator())
        for label in [hint, status] {
            label.isEnabled = false
            submenu.addItem(label)
        }
        refresh()
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let value = item.representedObject as? String, let mode = MirrorKeyboard(rawValue: value) else { return }
        selection = mode
        settings.set(mode.rawValue, forKey: Self.key)
        refresh()
    }

    private func refresh() {
        let mode = playing ?? selection
        root.title = "投屏键盘 · " + mode.title
        for item in options {
            item.state = (item.representedObject as? String) == selection.rawValue ? .on : .off
        }
        switch mode {
        case .physical: hint.title = "Mac 切到 ABC，手机切到中文拼音"
        case .text: hint.title = "英文、空格优先按文字输入"
        case .legacy: hint.title = "使用原来的 Android 按键模式"
        }
        if mode != selection {
            status.title = "下次打开投屏使用「" + selection.title + "」"
        } else if mode == .physical {
            status.title = "投屏窗口内按左 ⌘K 设置实体键盘"
        } else {
            status.title = "更改模式后，重开投屏窗口生效"
        }
    }
}
