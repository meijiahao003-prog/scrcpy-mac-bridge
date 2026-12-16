import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let suite = "local.riyao.test." + UUID().uuidString
let store = UserDefaults(suiteName: suite)!
defer { store.removePersistentDomain(forName: suite) }
let expected=[100,80,60,40,32,20,16,8]
let key = "mirrorVideoBitrateMbps"
precondition(VideoQualityMenu.key == key)
precondition(VideoQuality.allCases.map { $0.rawValue } == expected)
precondition(VideoQuality.allCases.map { $0.argument } == expected.map { "--video-bit-rate=\($0)M" })
precondition(VideoQualityMenu(settings: store).selection.rawValue == 16)
for value in [8,16,20,32] {
    store.set(value, forKey:key)
    precondition(VideoQualityMenu(settings:store).selection.rawValue == value)
}
let owner = VideoQualityMenu(settings: store)
let root = NSMenu()
owner.install(in: root)
let row = root.items.first!
let menu = row.submenu!
root.update()
let options = menu.items.filter { $0.action != nil }
let note = menu.items[options.count+1]
precondition(options.map { $0.tag } == expected)
precondition(options.map { $0.title } == expected.map { "\($0) Mbps" })
precondition(row.isEnabled && !note.isEnabled)
func check(_ rate:Int) {
    menu.update()
    precondition(owner.selection.rawValue == rate)
    precondition(options.allSatisfy { $0.isEnabled })
    precondition(options.filter { $0.state == .on }.map { $0.tag } == [rate])
    precondition(VideoQualityMenu(settings:store).selection.rawValue == rate)
    precondition(store.integer(forKey:key) == rate)
}
check(32)
owner.playing = owner.selection
for (index,rate) in expected.enumerated() {
    menu.performActionForItem(at: index)
    check(rate)
    precondition(owner.playing?.rawValue == 32 && row.title == "投屏画质 · 32 Mbps")
    if rate != 32 { precondition(note.title.contains("下次开窗 \(rate) Mbps")) }
}
menu.performActionForItem(at:0)
owner.playing=nil
check(100)
precondition(row.title == "投屏画质 · 100 Mbps")
owner.playing=owner.selection
precondition(owner.playing?.argument == "--video-bit-rate=100M")
for bad in [-1,0,101,800] {
    store.set(bad,forKey:key)
    precondition(VideoQualityMenu(settings:store).selection.rawValue == 16)
}
print("PASS: native menu, exact descending rates, old preferences, delayed apply, persistence, fallback")
let typing = MirrorKeyboardMenu(settings: store)
let container = NSMenu()
typing.install(in: container)
container.update()
let parent = container.items.first!
let modes = parent.submenu!
let entries = modes.items.filter { $0.action != nil }
let cmd: [[String]] = [["--keyboard=uhid"],["--keyboard=sdk","--prefer-text"],["--keyboard=sdk"]]
precondition(typing.selection == .physical)
precondition(MirrorKeyboard.allCases.map { $0.arguments } == cmd)
precondition(entries.count == 3 && entries.allSatisfy { $0.isEnabled })
precondition(entries.filter { $0.state == .on }.count == 1 && entries[0].state == .on)
store.set(100,forKey:key)
typing.playing = .physical
for (index, mode) in MirrorKeyboard.allCases.enumerated() {
    modes.performActionForItem(at:index)
    modes.update()
    precondition(typing.selection == mode && MirrorKeyboardMenu(settings:store).selection == mode)
    precondition(typing.playing == .physical && parent.title == "投屏键盘 · 外接键盘")
    precondition(entries.filter { $0.state == .on }.count == 1 && entries[index].state == .on)
    precondition(VideoQualityMenu(settings:store).selection == .rate100)
    precondition(modes.items.last!.title.contains(mode == .physical ? "⌘K" : mode.title))
}
typing.playing = nil
precondition(typing.selection == .legacy && parent.title.hasSuffix("原版兼容"))
modes.performActionForItem(at:0)
precondition(MirrorKeyboardMenu(settings:store).selection.arguments == ["--keyboard=uhid"])
store.set("junk",forKey:MirrorKeyboardMenu.key)
precondition(MirrorKeyboardMenu(settings:store).selection == .physical)
print("PASS: physical default, text mode, legacy SDK, pending change, 100M persistence")
