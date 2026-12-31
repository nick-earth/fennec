import AppKit
import Combine
import ServiceManagement

/// What someone chose for an app. Remembered for the next time it plays.
struct Choice: Codable, Equatable {
    var volume: Double = 1
    var muted = false
    var deviceUID: String?      // nil: wherever the app plays by itself
    var deviceName: String?     // to show while it's unplugged

    var isNormal: Bool { volume >= 1 && !muted && deviceUID == nil }
    /// Ears hear loudness on a curve, so half way along the slider should sound half as loud, not barely quieter.
    var gain: Float { muted ? 0 : Float(volume * volume) }
}

@MainActor
final class SoundStore: ObservableObject {
    @Published private(set) var sound = Snapshot()
    @Published private(set) var choices: [String: Choice] = [:]
    @Published private(set) var order: [String] = []
    @Published private(set) var permission = Permission.state
    private(set) var openAtLogin = false        // read when the menu that shows it opens
    /// Alert sounds: the volume in System Settings, and where they should play (nil: Fennec leaves that alone).
    @Published private(set) var alertVolume = 1.0
    @Published private(set) var alertOutput: AlertOutput?
    @Published var showQuietSystem = false
    var dismissPanel: () -> Void = {}

    private var engine: Engine?
    /// Apps that have played before, so they can be turned down before they start.
    private var known: Set<String> = []
    private var dragging: String?
    private var panelIsOpen = false
    private var permissionCheck: Timer?
    private var askedAt = Date.distantPast
    private var saving: DispatchWorkItem?
    private var alertVolumeBefore = 1.0             // to go back to when unmuted
    private var alertWritten = Date.distantPast
    private var outputsChanged = Date.distantPast
    private var icons: [String: NSImage] = [:]

    init(live: Bool = true) {
        guard live else { return }
        let saved = UserDefaults.standard
        choices = saved.data(forKey: "choices").flatMap { try? JSONDecoder().decode([String: Choice].self, from: $0) } ?? [:]
        known = Set(saved.stringArray(forKey: "known") ?? [])
        if choices.removeValue(forKey: Owner.alerts) != nil { save() } // alerts were an ordinary row before
        alertOutput = saved.data(forKey: "alertOutput").flatMap { try? JSONDecoder().decode(AlertOutput.self, from: $0) }
        // The first AppleScript takes a tenth of a second to get going, so the menu bar item goes up before it.
        DispatchQueue.main.async { [weak self] in self?.alertVolume = AlertVolume.read() ?? 1 }
        engine = Engine { snapshot in DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.heard(snapshot) } } }
        engine?.start()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.engine?.restart() }
        }
    }

    #if SNAPSHOT
    /// Made-up data for pictures.
    func show(_ s: Snapshot, _ c: [String: Choice], permission p: Permission.State = .allowed, alerts: Double = 1, alertOutput o: AlertOutput? = nil) { alertVolume = alerts; alertOutput = o; sound = s; choices = c; order = s.apps.map(\.id); known = Set(order); permission = p }
    #endif

    // MARK: What to show

    var apps: [AppAudio] {
        let byID = Dictionary(uniqueKeysWithValues: sound.apps.map { ($0.id, $0) })
        return order.compactMap { byID[$0] }
    }
    /// The rows in their groups, worked out once each time the panel is drawn.
    struct Groups { var apps: [AppAudio] = [], background: [AppAudio] = [], system: [AppAudio] = [], quiet = 0 }
    var groups: Groups {
        var g = Groups()
        for app in apps {
            switch app.kind {
            case .app: g.apps.append(app)
            case .background: g.background.append(app)
            case .system:
                // macOS has a lot of small parts that have made a sound at some point, so the quiet ones wait behind a button.
                if isQuiet(app) { g.quiet += 1 }
                if showQuietSystem || !isQuiet(app) { g.system.append(app) }
            }
        }
        return g
    }
    private func isQuiet(_ app: AppAudio) -> Bool { !app.playing && choices[app.id] == nil }
    var anyChanged: Bool { !choices.isEmpty }
    func choice(_ app: AppAudio) -> Choice { choices[app.id] ?? Choice() }
    func icon(_ app: AppAudio) -> NSImage {
        if let i = icons[app.path] { return i }
        let i = NSWorkspace.shared.icon(forFile: app.path)
        icons[app.path] = i
        return i
    }
    /// Where it can be heard now: the device chosen for it, or the one it's using if that isn't plugged in.
    func device(_ app: AppAudio) -> Device? {
        let find = { (uid: String?) in self.sound.devices.first { $0.id == uid } }
        return find(choice(app).deviceUID) ?? find(app.deviceUID) ?? find(sound.defaultUID)
    }

    private func heard(_ now: Snapshot) {
        // Something with no name or path is only a process number, which means nothing next time.
        let playing = now.apps.filter { $0.playing && !$0.id.hasPrefix("pid ") }.map(\.id)
        if !known.isSuperset(of: playing) {
            known.formUnion(playing)
            UserDefaults.standard.set(known.sorted(), forKey: "known")
        }
        let old = sound.devices.isEmpty ? nil : sound
        sound = now
        settleAlerts(old)
        arrange()
        route()
        if permission != .allowed { checkPermission() }
    }
    /// Playing first, then by name. While the panel is open rows stay put, so nothing moves under the pointer.
    private func arrange() {
        let showing = sound.apps.filter { $0.playing || known.contains($0.id) || choices[$0.id] != nil }
        let ids = showing.filter(\.playing).map(\.id) + showing.filter { !$0.playing }.map(\.id)
        let new = panelIsOpen ? order.filter(ids.contains) + ids.filter { !order.contains($0) } : ids
        if new != order { order = new }
    }

    private func route() {
        guard permission == .allowed else { engine?.apply([]); return }
        engine?.apply(sound.apps.compactMap { app in
            guard let choice = choices[app.id] ?? (dragging == app.id ? Choice() : nil), let device = device(app) else { return nil }
            // Sent to where it plays anyway, at full volume: leave the app alone.
            if dragging != app.id, choice.volume >= 1, !choice.muted, device.id == app.deviceUID ?? sound.defaultUID { return nil }
            return Want(app: app, device: device, gain: choice.gain)
        })
    }

    // MARK: Changing things

    private func change(_ app: AppAudio, _ edit: (inout Choice) -> Void) {
        var c = choice(app)
        edit(&c)
        choices[app.id] = c.isNormal ? nil : c
        saving?.cancel()
        let save = DispatchWorkItem { [weak self] in self?.save() }
        saving = save
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: save)
    }
    private func save() {
        saving = nil
        if let data = try? JSONEncoder().encode(choices) { UserDefaults.standard.set(data, forKey: "choices") }
    }

    /// The slider moving. The app's route is kept for the whole drag, even at 100%, so it doesn't come and go.
    func drag(_ app: AppAudio, to volume: Double) {
        let first = dragging != app.id
        dragging = app.id
        change(app) { $0.volume = min(1, max(0, volume)); $0.muted = false }
        if first { route() } else { engine?.setGain(choice(app).gain, for: app.id) }
    }
    func endDrag() { dragging = nil; route() }
    func nudge(_ app: AppAudio, by d: Double) { change(app) { $0.volume = min(1, max(0, $0.volume + d)); $0.muted = false }; route() }
    func toggleMute(_ app: AppAudio) { change(app) { $0.muted.toggle() }; route() }
    func play(_ app: AppAudio, on device: Device?) { change(app) { $0.deviceUID = device?.id; $0.deviceName = device?.name }; route() }
    func reset(_ app: AppAudio) { change(app) { $0 = Choice() }; route() }
    func resetAll() { choices = [:]; save(); arrange(); route() }

    // MARK: Alerts

    var alertDevice: Device? { sound.devices.first { $0.id == sound.alertsUID } }

    func dragAlerts(to volume: Double) {
        alertVolume = min(1, max(0, volume))
        // Each write goes through AppleScript, so not for every pixel. The end of the drag always writes.
        if Date().timeIntervalSince(alertWritten) > 0.1 { alertWritten = Date(); AlertVolume.write(alertVolume) }
    }
    /// Plays an alert so you can hear how loud it is, as System Settings does.
    func endAlertDrag() { AlertVolume.write(alertVolume); if alertVolume > 0 { NSSound.beep() } }
    func toggleAlertMute() {
        if alertVolume > 0 { alertVolumeBefore = alertVolume; alertVolume = 0 } else { alertVolume = alertVolumeBefore }
        endAlertDrag()
    }
    func playAlerts(on output: AlertOutput) {
        remember(output)
        guard let uid = output.target(sound), uid != sound.alertsUID else { return }
        engine?.playAlerts(on: uid)
    }
    private func remember(_ output: AlertOutput?) {
        alertOutput = output
        UserDefaults.standard.set(output.flatMap { try? JSONEncoder().encode($0) }, forKey: "alertOutput")
    }
    private func settleAlerts(_ old: Snapshot?) {
        if let old, old.defaultUID != sound.defaultUID || old.devices.map(\.id) != sound.devices.map(\.id) { outputsChanged = Date() }
        // macOS sorts out its outputs over a second or two after something is plugged in.
        switch alertOutput?.step(from: old, to: sound, outputsJustChanged: Date().timeIntervalSince(outputsChanged) < 3) {
        case .set(let uid): engine?.playAlerts(on: uid)
        case .letGo: remember(nil)
        case .leave, nil: break
        }
    }

    // MARK: The rest

    func panelOpened() {
        panelIsOpen = false; arrange(); panelIsOpen = true
        if showQuietSystem { showQuietSystem = false }
        if let v = AlertVolume.read(), v != alertVolume { alertVolume = v }
        checkPermission()
    }
    /// Closing it can cut a drag short, which has to finish as usual or the app would stay routed at full volume.
    func panelClosed() { panelIsOpen = false; if dragging != nil { endDrag() } }

    func allow() {
        askedAt = Date()
        if permission == .denied { Permission.openSettings(); dismissPanel() }
        else { Permission.ask { DispatchQueue.main.async { MainActor.assumeIsolated { self.checkPermission() } } } }
        checkPermission()
    }
    /// The switch is in System Settings, which doesn't say when it's been flipped, so look again each second while the
    /// panel is open and for five minutes after it's been asked for. macOS takes a while to answer, so not on the main thread.
    private func checkPermission() {
        guard engine != nil else { return } // made-up data for pictures and tests has a made-up answer too
        permissionCheck?.invalidate()
        permissionCheck = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let now = Permission.state
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.permissionIs(now) } }
        }
    }
    private func permissionIs(_ now: Permission.State) {
        if now != permission { permission = now; route() }
        permissionCheck?.invalidate()
        permissionCheck = nil
        guard now != .allowed, panelIsOpen || Date().timeIntervalSince(askedAt) < 300 else { return }
        permissionCheck = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPermission() }
        }
    }

    func setOpenAtLogin(_ on: Bool) {
        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        refreshLogin()
        // Turned off for Fennec in System Settings before: only that switch can turn it back on.
        if on && !openAtLogin { SMAppService.openSystemSettingsLoginItems() }
    }
    func refreshLogin() { openAtLogin = SMAppService.mainApp.status == .enabled }
    func quit() { if saving != nil { save() }; engine?.quit() }
}
