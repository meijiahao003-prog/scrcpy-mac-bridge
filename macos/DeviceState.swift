import Foundation

enum PhoneLock: Equatable {
    case locked, unlocked, unknown
    // Read only the primary user's lock state, never a second profile or input events.
    static func parse(_ text:String) -> Self {
        let lines = text.split(whereSeparator:{ $0.isNewline }).map(String.init)
        guard lines.count >= 2, lines[0] == "0" else { return .unknown }
        if lines[1] == "deviceLocked=1" { return .locked }
        guard lines[1] == "deviceLocked=0" else { return .unknown }
        // On some systems, showingAndNotOccluded stays true even when the keyguard
        // service has dismissed the UI. Do not hold the USB keyboard open then.
        if lines.dropFirst(2).contains("showing=true") { return .unknown }
        return .unlocked
    }
    static let query = "am get-current-user; dumpsys trust | grep -Eo 'deviceLocked=[01]' | head -1; dumpsys window policy | grep -Eo 'showing=(true|false)' | head -1; true"
    static func read(_ id:String) -> Self {
        return parse(adb("-s",id,"shell",query))
    }
    // One round trip for the bound device and lock state. Reject partial results.
    static func verifiedStatus(_ text:String, expected:String) -> Self? {
        let lines = text.split(whereSeparator: { $0.isNewline }).map(String.init)
        guard let serial = lines.first, !serial.isEmpty, digest(serial) == expected else { return nil }
        guard lines.count == 4, lines[1] == "0",
              lines[3] == "showing=false" || lines[3] == "showing=true" else { return .unknown }
        return parse(lines.dropFirst().joined(separator:"\n"))
    }
}

enum WindowReadiness {
    static func pollDelay(elapsed: TimeInterval, keyboard: Bool) -> TimeInterval {
        if keyboard || elapsed < 12 { return 0.18 }
        return elapsed < 35 ? 0.34 : 0.7
    }
    static func canLaunch(state: PhoneLock, encryptedAndReady: Bool, age: TimeInterval) -> Bool {
        state == .unlocked && encryptedAndReady && (0...0.5).contains(age)
    }
}

// Never derive the keyboard destination from an address or the current Wi-Fi transport.
func keyboardCandidate(_ text:String, hash:String) -> String? {
    let candidates = text.split(whereSeparator: { $0.isNewline }).compactMap { line -> String? in
        let parts = line.split(whereSeparator: { $0.isWhitespace })
        guard parts.count > 2, parts[1] == "device", parts.dropFirst(2).contains(where:{ $0.hasPrefix("usb:") }),
              !parts[0].contains(":"), digest(String(parts[0])) == hash else { return nil }
        return String(parts[0])
    }
    return candidates.count == 1 ? candidates.first : nil
}

func verifiedCable() -> String? {
    guard let id = keyboardCandidate(adb("devices","-l"),hash:phoneHash), matches(id) else { return nil }
    return id
}
