import AppKit

/// Where the Mac's alert sounds should play. macOS keeps this apart from the sound output, and it can end up on the
/// speakers while your earphones are in, so Fennec puts it back each time something is plugged in or out.
enum AlertOutput: Codable, Equatable {
    case follow                             // wherever the Mac's sound is going
    case device(uid: String, name: String)

    /// The device it means now. One that's unplugged falls back to the Mac's output.
    func target(_ s: Snapshot) -> String? {
        if case .device(let uid, _) = self, s.devices.contains(where: { $0.id == uid }) { return uid }
        return s.defaultUID
    }

    enum Step: Equatable { case leave, set(String), letGo }

    /// What to do about a change. macOS moves alerts by itself when outputs come and go, and that gets put back. Moved
    /// with nothing else changing, it was someone in System Settings, so Fennec lets go rather than fight them.
    func step(from old: Snapshot?, to now: Snapshot, outputsJustChanged: Bool) -> Step {
        guard let want = target(now), want != now.alertsUID else { return .leave }
        if old == nil || outputsJustChanged { return .set(want) }
        return old?.alertsUID != now.alertsUID ? .letGo : .leave
    }
}

/// The alert volume in System Settings, 0 to 1. AppleScript's own command is the only public way to it; it runs inside
/// Fennec and needs no permission.
@MainActor
enum AlertVolume {
    static func read() -> Double? {
        var error: NSDictionary?
        let answer = NSAppleScript(source: "alert volume of (get volume settings)")?.executeAndReturnError(&error)
        return error == nil ? answer.map { Double($0.int32Value) / 100 } : nil
    }
    @discardableResult static func write(_ v: Double) -> Bool {
        var error: NSDictionary?
        NSAppleScript(source: "set volume alert volume \(Int((v * 100).rounded()))")?.executeAndReturnError(&error)
        return error == nil
    }
}
