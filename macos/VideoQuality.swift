import AppKit

// Preserve the phone's display size, hardware codec selection and frame rate.
// Only the visible scrcpy process needs a video bitrate.
enum VideoQuality: Int, CaseIterable {
    // Values are stored in Mbps. Keep the old 32/20/16/8 choices on upgrade.
    case rate100 = 100, rate80 = 80, rate60 = 60, rate40 = 40
    case rate32 = 32, rate20 = 20, rate16 = 16, rate8 = 8
    static let initial = VideoQuality.rate16
    var title: String { "\(rawValue) Mbps" }
    var argument: String { "--video-bit-rate=\(rawValue)M" }
}

final class VideoQualityMenu: NSObject {
    static let key = "mirrorVideoBitrateMbps"
    private let settings: UserDefaults
    private let root = NSMenuItem()
    private let status = NSMenuItem()
    private let submenu = NSMenu()
    private var options: [NSMenuItem] = []
    private(set) var selection: VideoQuality
    var playing: VideoQuality? { didSet { refresh() } }

    init(settings: UserDefaults) {
        self.settings = settings
        selection = VideoQuality(rawValue: settings.integer(forKey: Self.key)) ?? .initial
        super.init()
    }

    func install(in menu: NSMenu) {
        menu.addItem(root)
        root.submenu = submenu
        submenu.autoenablesItems = false
        for quality in VideoQuality.allCases {
            let item = submenu.addItem(withTitle: quality.title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.tag = quality.rawValue
            item.isEnabled = true
            options.append(item)
        }
        submenu.addItem(.separator())
        submenu.addItem(status)
        status.isEnabled = false
        submenu.addItem(withTitle: "左 ⌘G 原始大小    左 ⌘F 全屏", action: nil, keyEquivalent: "").isEnabled = false
        refresh()
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let quality = VideoQuality(rawValue: sender.tag) else { return }
        selection = quality
        settings.set(quality.rawValue, forKey: Self.key)
        refresh()
    }

    private func refresh() {
        // Closing a running stream can lock the handset. Never do so to apply a preference.
        root.title = "投屏画质 · " + (playing ?? selection).title
        options.forEach { $0.state = $0.tag == selection.rawValue ? .on : .off }
        if let playing {
            status.title = playing == selection
                ? "更改画质后，重开投屏窗口生效"
                : "当前 \(playing.title)，下次开窗 \(selection.title)"
        } else {
            status.title = selection.rawValue > 32 ? "若操作有延迟，可调低码率" : "优先使用手机原屏分辨率"
        }
    }
}
