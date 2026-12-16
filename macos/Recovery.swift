import Foundation

/// Mutated on the main queue only. A failed attempt and an outage are different:
/// one outage may span many attempts, but can produce only one recovery notice.
struct Recovery {
    private(set) var since: Date?
    private(set) var failures = 0
    private(set) var cause: String?
    private(set) var restored: Date?
    private var hasConnected = false
    private var lastNotice: Date?
    private(set) var windowDeadline: Date?
    var offline: Bool { since != nil }
    private var delayIndex = 0
    var delay: Int { [2,4,8,15,30][delayIndex] }
    mutating func lost(_ message: String, at now: Date = Date()) {
        if since == nil { since = now }
        cause = message
    }
    mutating func failed(_ message: String, at now: Date = Date()) {
        // A live transport already scheduled its first retry on loss.
        // A cold start only schedules it after the first failed connection.
        if offline { delayIndex = min(4,delayIndex + 1) }
        lost(message, at: now)
        failures += 1
    }
    mutating func requestWindow(at now: Date = Date()) {
        windowDeadline = now.addingTimeInterval(120)
    }
    mutating func cancelWindow() { windowDeadline = nil }
    func wantsWindow(at now: Date = Date()) -> Bool {
        guard let deadline = windowDeadline else { return false }
        return (0...120).contains(deadline.timeIntervalSince(now))
    }
    struct Result {
        let window: Bool
        let notice: Bool
        let seconds: Int?
    }
    mutating func connected(notifications: Bool, at now: Date = Date()) -> Result {
        let elapsed = since.map { max(0,Int(now.timeIntervalSince($0))) }
        let window = offline && wantsWindow(at: now)
        let notify = hasConnected && offline && notifications && (lastNotice.map { now.timeIntervalSince($0) >= 60 } ?? true)
        if offline { restored = now }
        hasConnected = true
        if notify { lastNotice = now }
        failures = 0
        delayIndex = 0
        since = nil
        cancelWindow()
        return Result(window:window,notice:notify,seconds:elapsed)
    }
}

// On some phones an unexpected disconnect also locks the screen. Only an
// outstanding foreground request can wait for the owner to unlock it.
enum WindowRecovery: Equatable {
    case cancel, wait, show
    static func decide(until deadline:Date?, at now:Date = Date(), allowed:Bool,
                       verified:Bool, state:PhoneLock) -> Self {
        guard let end = deadline, (0...120).contains(end.timeIntervalSince(now)),
              allowed, verified else { return .cancel }
        return state == .unlocked ? .show : .wait
    }
}
