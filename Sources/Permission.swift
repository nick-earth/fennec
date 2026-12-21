import AppKit

/// macOS asks before one app may hear another's sound ("System Audio Recording"). Without it a tap gives silence, so
/// Fennec has to know the answer before it touches an app. There's no public way to ask, so this uses the system's own
/// privacy framework; if that ever goes away, macOS still asks by itself the first time an app is turned down.
enum Permission {
    enum State { case allowed, denied, unasked }

    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    static var state: State {
        guard let library, let f = dlsym(library, "TCCAccessPreflight") else { return .allowed }
        switch unsafeBitCast(f, to: Preflight.self)(service, nil) {
        case 0: return .allowed
        case 1: return .denied
        default: return .unasked
        }
    }
    static func ask(_ done: @escaping @Sendable () -> Void) {
        guard let library, let f = dlsym(library, "TCCAccessRequest") else { return done() }
        unsafeBitCast(f, to: Request.self)(service, nil) { _ in done() }
    }
    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
    }
}
