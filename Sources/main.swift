import AppKit
import Combine
import SwiftUI

/// Fennec lives only in the menu bar: no window and no Dock icon. Its ears are up while something is playing.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SoundStore()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var panel: StatusPanel?
    private var watchers: Set<AnyCancellable> = []
    private var perk: CGFloat = 0
    private var motion: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = item.button.map { StatusPanel(store: store, button: $0) }
        item.button?.setAccessibilityLabel("Fennec")
        item.button?.toolTip = "Fennec"
        draw()
        Updater.shared.start()
        store.$sound.map { $0.apps.contains { $0.playing } }.removeDuplicates().sink { [weak self] in self?.listen($0) }.store(in: &watchers)

        let launch = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = launch?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !atLogin { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.panel?.open() } }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel?.open()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { store.quit() }

    /// The ears go up or down in a fifth of a second.
    private func listen(_ playing: Bool) {
        motion?.invalidate()
        let from = perk, to: CGFloat = playing ? 1 : 0, start = CACurrentMediaTime()
        guard from != to else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { perk = to; return draw() }
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                let t = min(1, (CACurrentMediaTime() - start) / 0.2)
                self.perk = from + (to - from) * (1 - pow(1 - t, 3))
                self.draw()
                if t >= 1 { timer.invalidate() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        motion = timer
    }

    private func draw() {
        let perk = perk
        item.button?.image = picture(Art.barSize, template: true) { Art.drawBar($0, ink: CGColor(gray: 0, alpha: 1), perk: perk) }
    }
}

// `Fennec --list` prints the outputs and the apps with sound as macOS has them, then exits.
if CommandLine.arguments.contains("--list") {
    print("alert volume", MainActor.assumeIsolated { AlertVolume.read() }.map { "\(Int($0 * 100))%" } ?? "unknown", separator: "\t")
    let engine = Engine { s in
        for d in s.devices { print("output", d.id == s.defaultUID ? "default" : "-", "\(Int(d.rate)) Hz", d.id == s.alertsUID ? "alerts" : "-", d.name, d.id, separator: "\t") }
        for a in s.apps { print("app", a.playing ? "playing" : "quiet", "\(a.kind)", a.name, a.id, "\(a.processes.count) process(es)", a.deviceUID ?? "-", separator: "\t") }
        exit(0)
    }
    engine.start()
    dispatchMain()
}

MainActor.assumeIsolated {
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    withExtendedLifetime(delegate) { NSApplication.shared.run() }
}
