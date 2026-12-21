import AppKit
import CoreAudio
import os

/// What sort of thing is making a sound, which is how the panel is grouped.
enum Kind: Int { case app, background, system }

/// An app that can make sound, with every process of its that does (browsers play from helpers).
struct AppAudio: Equatable, Identifiable {
    let id: String              // bundle identifier, or the path of something without one
    let name: String
    let path: String            // for its icon
    var processes: [AudioObjectID]
    var playing: Bool
    var deviceUID: String?      // the device it's playing on by itself, while it's playing
    var kind = Kind.app

    /// Two things can share a name, so the identifier settles which comes first.
    static func byName(_ a: AppAudio, _ b: AppAudio) -> Bool {
        let order = a.name.localizedStandardCompare(b.name)
        return order == .orderedSame ? a.id < b.id : order == .orderedAscending
    }
}

/// How one app should sound.
struct Want: Equatable {
    let app: AppAudio
    let device: Device
    var gain: Float

    /// Whether there's anything to play. A muted app is already silent.
    var isHeard: Bool { app.playing && gain > 0 }
}

struct Snapshot: Equatable {
    var apps: [AppAudio] = []
    var devices: [Device] = []
    var defaultUID: String?
    var alertsUID: String?      // where macOS plays alert sounds, set apart from everything else
}

/// Watches what's playing and keeps a route for each app that isn't at its normal volume and output. Apps left alone
/// are never touched. Everything here runs on its own queue, because Core Audio can take a moment to answer.
final class Engine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "earth.nick.fennec.engine", qos: .userInitiated)
    private let log = Logger(subsystem: "earth.nick.fennec", category: "audio")
    private let changed: @Sendable (Snapshot) -> Void
    private var routes: [String: Route] = [:]
    private var wanted: [String: Want] = [:]
    private var stops: [String: DispatchWorkItem] = [:]
    private var failed: [String: (want: Want, times: Int)] = [:]
    private var watched: [AudioObjectID: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)]] = [:]
    private var meter: DispatchSourceTimer?

    /// What macOS last said, kept so that one app starting or stopping means asking about that one, not all of them.
    private struct Process { let owner: Owner; var playing = false, deviceUID: String? }
    private enum Change: Hashable { case processes, devices, defaults, process(AudioObjectID) }
    private var processes: [AudioObjectID: Process] = [:]
    private var devices: [Device] = []
    private var defaultUID: String?, alertsUID: String?
    private var pending: Set<Change> = []
    private var last: Snapshot?

    init(changed: @escaping @Sendable (Snapshot) -> Void) { self.changed = changed }

    func start() {
        queue.async { [self] in
            // The sound system itself restarted: every route is gone, so begin again.
            var a = HAL.address(kAudioHardwarePropertyServiceRestarted)
            AudioObjectAddPropertyListenerBlock(HAL.system, &a, queue) { [weak self] _, _ in self?.reset() }
            reset()
            if ProcessInfo.processInfo.environment["FENNEC_LOG"] != nil { startMeter() }
        }
    }
    /// After the Mac wakes, devices may have come back different, so every route is made again. The old ones stay until
    /// their replacements are ready: without them an app that was turned down would come back at full volume for a moment.
    func restart() {
        queue.async { [self] in
            routes.values.forEach { $0.stale = true }
            failed = [:]; last = nil
            read([.processes, .devices, .defaults])
        }
    }
    func quit() { queue.sync { routes = [:] } }

    private func reset() {
        for id in routes.keys { drop(id) }
        for id in watched.keys { unwatch(id) }
        failed = [:]; processes = [:]; devices = []; last = nil
        watch(HAL.system, kAudioHardwarePropertyProcessObjectList, .processes)
        watch(HAL.system, kAudioHardwarePropertyDevices, .devices)
        watch(HAL.system, kAudioHardwarePropertyDefaultOutputDevice, .defaults)
        watch(HAL.system, kAudioHardwarePropertyDefaultSystemOutputDevice, .defaults)
        read([.processes, .devices, .defaults])
    }

    // MARK: Watching

    private func watch(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ change: Change, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
        var a = HAL.address(selector, scope)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.schedule(change) }
        if AudioObjectAddPropertyListenerBlock(id, &a, queue, block) == noErr { watched[id, default: []].append((a, block)) }
    }
    private func unwatch(_ id: AudioObjectID) {
        for (address, block) in watched.removeValue(forKey: id) ?? [] { var a = address; AudioObjectRemovePropertyListenerBlock(id, &a, queue, block) }
    }
    /// Several changes usually come together; read once for all of them.
    private func schedule(_ change: Change) {
        if pending.isEmpty { queue.async { let changes = self.pending; self.pending = []; self.read(changes) } }
        pending.insert(change)
    }

    /// Asks macOS again about what changed, and passes it on if the whole picture is different.
    private func read(_ changes: Set<Change>) {
        var ask: Set<AudioObjectID> = []
        for case .process(let p) in changes { ask.insert(p) }
        if changes.contains(.processes) {
            let mine = getpid(), alive = Set(HAL.list(HAL.system, kAudioHardwarePropertyProcessObjectList, AudioObjectID(0)))
            for p in processes.keys where !alive.contains(p) { processes[p] = nil; unwatch(p) }
            for p in alive where processes[p] == nil {
                guard let pid = HAL.value(p, kAudioProcessPropertyPID, pid_t(0)), pid != mine, pid > 0 else { continue }
                let owner = Owner.of(pid, bundleID: HAL.string(p, kAudioProcessPropertyBundleID))
                processes[p] = Process(owner: owner)
                if owner.id == Owner.alerts { continue } // alerts have their own row, with macOS's own volume for them
                watch(p, kAudioProcessPropertyIsRunningOutput, .process(p))
                watch(p, kAudioProcessPropertyDevices, .process(p), kAudioObjectPropertyScopeOutput)
            }
            ask.formUnion(processes.keys)
        }
        for p in ask {
            guard var process = processes[p], process.owner.id != Owner.alerts else { continue }
            process.playing = HAL.value(p, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1
            process.deviceUID = !process.playing ? nil : HAL.list(p, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput, AudioObjectID(0)).first
                .flatMap { HAL.string($0, kAudioDevicePropertyDeviceUID) }
            processes[p] = process
        }
        if changes.contains(.devices) {
            let old = Set(devices.map(\.object))
            devices = Device.all()
            let now = Set(devices.map(\.object))
            for d in old.subtracting(now) { unwatch(d) }
            for d in now.subtracting(old) { watch(d, kAudioDevicePropertyNominalSampleRate, .devices) }
        }
        if changes.contains(.defaults) || changes.contains(.devices) {
            defaultUID = Device.defaultUID()
            alertsUID = Device.defaultUID(kAudioHardwarePropertyDefaultSystemOutputDevice)
        }

        var apps: [String: AppAudio] = [:]
        for (id, p) in processes.sorted(by: { $0.key < $1.key }) where p.owner.id != Owner.alerts {
            var app = apps[p.owner.id] ?? AppAudio(id: p.owner.id, name: p.owner.name, path: p.owner.path, processes: [], playing: false, kind: p.owner.kind)
            app.processes.append(id)
            if p.playing { app.playing = true; app.deviceUID = app.deviceUID ?? p.deviceUID }
            apps[p.owner.id] = app
        }
        let now = Snapshot(apps: apps.values.sorted(by: AppAudio.byName), devices: devices, defaultUID: defaultUID, alertsUID: alertsUID)
        if now != last { last = now; changed(now) }
    }

    func playAlerts(on uid: String) {
        queue.async { [self] in
            guard var id = Device.all().first(where: { $0.id == uid })?.object else { return }
            var a = HAL.address(kAudioHardwarePropertyDefaultSystemOutputDevice)
            let status = AudioObjectSetPropertyData(HAL.system, &a, 0, nil, UInt32(MemoryLayout.size(ofValue: id)), &id)
            log.notice("alerts → \(uid, privacy: .public) (\(status))")
            schedule(.defaults)
        }
    }

    // MARK: Routing

    /// Makes the sound match `wants`. Apps not in it go back to playing by themselves.
    func apply(_ wants: [Want]) {
        queue.async { [self] in
            wanted = Dictionary(wants.map { ($0.app.id, $0) }, uniquingKeysWith: { $1 })
            for id in routes.keys where wanted[id] == nil { drop(id) }
            for id in failed.keys where wanted[id] == nil { failed[id] = nil }
            for want in wants { settle(want) }
        }
    }

    /// The quick path while a slider moves.
    func setGain(_ gain: Float, for id: String) {
        queue.async { [self] in
            wanted[id]?.gain = gain
            routes[id]?.gain = gain
            if let want = wanted[id], let route = routes[id], !route.running, want.isHeard { settle(want) } // up from silence
        }
    }

    private func settle(_ want: Want, again: Bool = false) {
        let id = want.app.id
        let before = failed[id].flatMap { $0.want == want ? $0.times : nil } ?? 0
        if before > 0 && !again { return } // tried again when something about it changes, or by the timer below
        do {
            if let route = routes[id], !route.stale, route.device == want.device, route.follow(want.app.processes) {
                route.gain = want.gain
            } else {
                // The new one is made before the old one goes, so the app is never heard at its own volume in between.
                let route = try Route(name: want.app.name, processes: want.app.processes, device: want.device, gain: want.gain)
                route.metering = meter != nil
                stops.removeValue(forKey: id)?.cancel()
                routes[id] = route
                log.notice("\(want.app.name, privacy: .public) → \(want.device.name, privacy: .public) at \(want.gain)")
            }
            guard let route = routes[id] else { return }
            if want.isHeard {
                stops.removeValue(forKey: id)?.cancel()
                try route.start()
            } else if route.running, stops[id] == nil {
                // Between songs the app stops for a second or two, so wait before letting the device go. A muted app's
                // tap keeps it silent by itself, so there's nothing to play for it either.
                let stop = DispatchWorkItem { [weak self, weak route] in self?.stops[id] = nil; route?.stop() }
                stops[id] = stop
                queue.asyncAfter(deadline: .now() + 3, execute: stop)
            }
            failed[id] = nil
        } catch {
            // Without a working route the app plays by itself, which beats silence.
            drop(id)
            log.error("\(want.app.name, privacy: .public): \(String(describing: error), privacy: .public)")
            let times = before + 1
            failed[id] = (want, times)
            // A device that has only just been plugged in can refuse at first.
            if times <= 3 { queue.asyncAfter(deadline: .now() + Double(times)) { [weak self] in
                guard let self, let now = self.failed[id], now.want == want, now.times == times else { return }
                self.settle(want, again: true)
            } }
        }
    }
    private func drop(_ id: String) {
        stops.removeValue(forKey: id)?.cancel()
        routes[id] = nil
    }

    /// `open --env FENNEC_LOG=1 -a Fennec` logs how loud each route is coming in and going out.
    private func startMeter() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            for (id, route) in self.routes {
                let p = route.peaks()
                self.log.notice("meter \(id, privacy: .public) device=\(route.device.name, privacy: .public) running=\(route.running) gain=\(route.gain) heard=\(p.heard) sent=\(p.sent)")
            }
        }
        t.resume()
        meter = t
    }
}

/// Which app a process belongs to. Browsers and others play sound from helpers, so this asks macOS who is responsible
/// for the process, the same answer its own permission prompts use.
struct Owner {
    let id: String, name: String, path: String, kind: Kind

    /// The part of macOS that plays alerts and interface sounds.
    static let alerts = "systemsoundserverd"

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }
    /// Parts of macOS that play sound for something you'd know by another name.
    private static let known = ["avconferenced": "FaceTime Calls", "callservicesd": "Phone Calls", "PowerChime": "Charging Chime",
                                "AirPlayXPCHelper": "AirPlay", "AirPlayUIAgent": "AirPlay", "speechsynthesisd": "Spoken Text", "assistantd": "Siri"]

    static func of(_ pid: pid_t, bundleID: String?) -> Owner {
        for p in [responsible?(pid) ?? pid, pid] where p > 0 {
            if let app = NSRunningApplication(processIdentifier: p), let url = app.bundleURL, url.pathExtension == "app", let found = outermost(url.path) { return found }
        }
        var buffer = [CChar](repeating: 0, count: 4096)
        let path = proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
        if let found = outermost(path) { return found }
        let file = (path as NSString).lastPathComponent
        if file == alerts { return Owner(id: alerts, name: "Alerts", path: path, kind: .system) }
        return Owner(id: bundleID.flatMap { $0.isEmpty ? nil : $0 } ?? (path.isEmpty ? "pid \(pid)" : path),
                     name: known[file] ?? (file.isEmpty ? bundleID ?? "Unknown" : file), path: path, kind: kind(path))
    }
    /// The app a path is in: the outermost one, so a helper inside Chrome is Chrome.
    private static func outermost(_ path: String) -> Owner? {
        let parts = (path as NSString).pathComponents
        guard let i = parts.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        let app = NSString.path(withComponents: Array(parts[...i])), bundle = Bundle(path: app)
        let shown = FileManager.default.displayName(atPath: app), name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
        func on(_ key: String) -> Bool { (bundle?.object(forInfoDictionaryKey: key) as? NSNumber)?.boolValue ?? (bundle?.object(forInfoDictionaryKey: key) as? NSString)?.boolValue ?? false }
        return Owner(id: bundle?.bundleIdentifier ?? app, name: known[name] ?? name, path: app, kind: kind(app, hidden: on("LSUIElement") || on("LSBackgroundOnly")))
    }
    /// Apps are what you'd find in the Dock. Background is anything of yours without a Dock icon: menu bar apps, helpers
    /// and command-line tools. System is macOS itself (but not the apps that come with it, like Music and Safari).
    static func kind(_ path: String, hidden: Bool = false) -> Kind {
        let mac = ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/Apple/"].contains(where: path.hasPrefix) && !path.hasPrefix("/usr/local/")
        if path.hasSuffix(".app") {
            if mac && !path.contains("/Applications/") { return .system }
            return hidden ? .background : .app
        }
        return mac || path.isEmpty ? .system : .background
    }
}
