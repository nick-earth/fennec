import AppKit
import SwiftUI

extension Color {
    /// Fennec's plum moved towards white or black (see Palette).
    static func fennec(_ a: CGFloat) -> Color { Color(nsColor: NSColor(cgColor: Art.palette.tint(a))!) }
}

/// The panel: a row for each app that makes sound, with its volume and where it plays. The Mac's alert
/// sounds come first, then apps, things running in the background, and macOS itself.
struct PanelView: View {
    @ObservedObject var store: SoundStore
    static let width: CGFloat = 320
    private static let mostHeight: CGFloat = 560, heading: CGFloat = 20, more: CGFloat = 24, nothing: CGFloat = 126

    var body: some View {
        let shown = store.groups
        VStack(alignment: .leading, spacing: 0) {
            if store.permission != .allowed { ask }
            // Always the same scroll view, so opening the quiet list never swaps one layout for another mid-draw. Its height
            // is added up rather than measured, which would only be known a draw later.
            ScrollView { groups(shown) }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.top) // growing keeps the top in place rather than jumping to the end
            .frame(height: min(height(shown), Self.mostHeight))
        }
        .frame(width: Self.width)
    }

    private func height(_ shown: SoundStore.Groups) -> CGFloat {
        let apps = shown.apps.count, background = shown.background.count, system = shown.system.count
        return CGFloat(apps + background + system + 1) * rowHeight + CGFloat([apps, background, system].filter { $0 > 0 }.count) * Self.heading
            + (apps + background == 0 ? Self.nothing : 0) + (shown.quiet > 0 ? Self.more : 0) + 12
    }

    private func groups(_ shown: SoundStore.Groups) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            AlertRow(store: store)
            if shown.apps.isEmpty && shown.background.isEmpty { empty }
            group("Apps", shown.apps)
            group("Background", shown.background)
            group("System", shown.system)
            if shown.quiet > 0 {
                Button { store.showQuietSystem.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: store.showQuietSystem ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .semibold))
                        Text(store.showQuietSystem ? "Hide quiet parts of macOS" : "\(shown.quiet) quiet \(shown.quiet == 1 ? "part" : "parts") of macOS").font(.system(size: 11))
                    }
                    .foregroundStyle(.secondary).padding(.leading, 50).frame(maxWidth: .infinity, alignment: .leading).frame(height: Self.more).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false) // a click shouldn't focus it, or the list scrolls to follow it when the rows open above
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder private func group(_ title: String, _ apps: [AppAudio]) -> some View {
        if !apps.isEmpty { heading(title); rows(apps) }
    }
    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 14).frame(height: Self.heading, alignment: .bottomLeading).accessibilityAddTraits(.isHeader)
    }
    private func rows(_ apps: [AppAudio]) -> some View {
        ForEach(apps) { AppRow(store: store, app: $0, choice: store.choice($0), device: store.device($0), devices: store.sound.devices).equatable() }
            .disabled(store.permission != .allowed)
            .opacity(store.permission == .allowed ? 1 : 0.45)
    }

    private var ask: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Let Fennec hear your apps").font(.system(size: 13, weight: .semibold))
            Text("To turn one app down, Fennec takes its sound and plays it again quieter. macOS calls that system audio recording. Nothing is saved or sent anywhere.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(store.permission == .denied ? "Open System Settings…" : "Allow…") { store.allow() }.buttonStyle(Pill())
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(nsImage: picture(CGSize(width: Art.barSize.width * 2.4, height: Art.barSize.height * 2.4), template: true) {
                $0.scaleBy(x: 2.4, y: 2.4); Art.drawBar($0, ink: CGColor(gray: 0, alpha: 1), perk: 0)
            }).foregroundStyle(.secondary)
            Text("All quiet").font(.system(size: 13, weight: .semibold))
            Text("Apps turn up here when they play something.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).frame(height: Self.nothing)
    }
}

/// How every row looks: a picture, a name, where it plays, and its volume.
struct Row<Icon: View, Outputs: View>: View {
    let name: String, volume: Double, muted: Bool
    let device: Device?, output: String, help: String
    var toggleMute: () -> Void, drag: (Double) -> Void, endDrag: () -> Void, nudge: (Double) -> Void
    @ViewBuilder var icon: Icon
    @ViewBuilder var outputs: Outputs

    var body: some View {
        HStack(spacing: 10) {
            // Mutes too, as a bigger target than the speaker. VoiceOver and the keyboard already have the speaker for that.
            Button(action: toggleMute) { icon.frame(width: 26, height: 26).frame(height: rowHeight).contentShape(Rectangle()) }
                .buttonStyle(.plain).focusable(false)
                .help(muted ? "Unmute \(name)" : "Mute \(name)")
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 8)
                    menu
                }
                HStack(spacing: 8) {
                    VolumeBar(name: name, volume: volume, muted: muted, toggleMute: toggleMute, drag: drag, endDrag: endDrag, nudge: nudge)
                    Text(muted ? "Mute" : "\(Int((volume * 100).rounded()))%")
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 14).frame(height: rowHeight)
        .contentShape(Rectangle())
    }

    private var menu: some View {
        Menu { outputs } label: {
            HStack(spacing: 4) {
                Image(systemName: device?.symbol ?? "hifispeaker").font(.system(size: 10))
                Text(output).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .frame(maxWidth: 140, alignment: .trailing).fixedSize(horizontal: false, vertical: true)
        .help(help)
        .accessibilityLabel("\(name) output").accessibilityValue(device?.name ?? "None")
    }
}
private let rowHeight: CGFloat = 42

/// One output in a row's menu.
private func choose(_ d: Device, chosen: Bool, _ pick: @escaping () -> Void) -> some View {
    Toggle(isOn: Binding(get: { chosen }, set: { _ in pick() })) { Label(d.name, systemImage: d.symbol) }
}

/// A plain picture for things that have no icon of their own.
struct Tile: View {
    let symbol: String
    var body: some View {
        RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Color.primary.opacity(0.1)).frame(width: 22, height: 22)
            .overlay(Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.secondary))
    }
}

/// Drawn from what it's given rather than by watching the store, so dragging one slider redraws one row.
struct AppRow: View, Equatable {
    let store: SoundStore
    let app: AppAudio, choice: Choice, device: Device?, devices: [Device]

    nonisolated static func == (a: AppRow, b: AppRow) -> Bool {
        a.app == b.app && a.choice == b.choice && a.device == b.device && a.devices == b.devices
    }

    var body: some View {
        let missing = choice.deviceUID.map { uid in !devices.contains { $0.id == uid } } ?? false
        Row(name: app.name, volume: choice.volume, muted: choice.muted, device: device,
            output: choice.deviceUID == nil ? "Automatic" : device?.name ?? "None",
            help: missing ? "\(choice.deviceName ?? "The chosen device") isn't connected, so it's playing on \(device?.name ?? "nothing") until it is"
                : "\(app.name) plays on \(device?.name ?? "nothing")",
            toggleMute: { store.toggleMute(app) }, drag: { store.drag(app, to: $0) }, endDrag: store.endDrag, nudge: { store.nudge(app, by: $0) }) {
            if app.path.hasSuffix(".app") { Image(nsImage: store.icon(app)).resizable() }
            else { Tile(symbol: app.kind == .system ? "gearshape" : "terminal") }
        } outputs: {
            // Automatic is wherever the app plays by itself, which for nearly every app is the Mac's own output.
            Toggle("Automatic", isOn: Binding(get: { choice.deviceUID == nil }, set: { _ in store.play(app, on: nil) }))
            Divider()
            ForEach(devices) { d in choose(d, chosen: choice.deviceUID == d.id) { store.play(app, on: d) } }
            if missing { Toggle("\(choice.deviceName ?? "Chosen device") (not connected)", isOn: .constant(true)).disabled(true) }
        }
        .opacity(app.playing ? 1 : 0.6)
        .contextMenu { Button("Reset \(app.name)") { store.reset(app) }.disabled(choice.isNormal) }
    }
}

/// The Mac's alert sounds. This is the alert volume and output from System Settings, so it needs no permission.
struct AlertRow: View {
    @ObservedObject var store: SoundStore

    var body: some View {
        let device = store.alertDevice, muted = store.alertVolume <= 0
        Row(name: "Alerts", volume: store.alertVolume, muted: muted, device: device,
            output: store.alertOutput == .follow ? "Same as Output" : device?.name ?? "None",
            help: "Alert sounds play on \(device?.name ?? "nothing")\(missing == nil ? "" : " until \(missing!) is connected")",
            toggleMute: store.toggleAlertMute, drag: store.dragAlerts, endDrag: store.endAlertDrag,
            nudge: { store.dragAlerts(to: store.alertVolume + $0); store.endAlertDrag() }) {
            Tile(symbol: "bell.fill")
        } outputs: {
            Toggle("Same as Sound Output", isOn: Binding(get: { store.alertOutput == .follow }, set: { _ in store.playAlerts(on: .follow) }))
            Divider()
            ForEach(store.sound.devices) { d in
                choose(d, chosen: store.alertOutput != .follow && missing == nil && device?.id == d.id) { store.playAlerts(on: .device(uid: d.id, name: d.name)) }
            }
            if let missing { Toggle("\(missing) (not connected)", isOn: .constant(true)).disabled(true) }
        }
    }
    private var missing: String? {
        guard case .device(let uid, let name) = store.alertOutput, !store.sound.devices.contains(where: { $0.id == uid }) else { return nil }
        return name
    }
}

/// A slider like Control Center's: click or drag anywhere along it. The speaker at its start mutes, and so does the row's picture.
struct VolumeBar: View {
    let name: String, volume: Double, muted: Bool
    let toggleMute: () -> Void, drag: (Double) -> Void, endDrag: () -> Void, nudge: (Double) -> Void
    @Environment(\.colorScheme) private var scheme
    private static let height: CGFloat = 18

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggleMute) {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: volume)
                    .font(.system(size: 11)).frame(width: 20, height: Self.height, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(muted ? Color.fennec(scheme == .dark ? 0.35 : 0) : .secondary)
            .help(muted ? "Unmute \(name)" : "Mute \(name)")
            .accessibilityLabel(muted ? "Unmute \(name)" : "Mute \(name)")
            GeometryReader { g in
                let knob: CGFloat = 12, span = g.size.width - knob, x = span * volume
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12)).frame(height: 4)
                    Capsule().fill(muted ? Color.primary.opacity(0.2) : Color.fennec(scheme == .dark ? 0.15 : 0)).frame(width: x + knob / 2, height: 4)
                    Circle().fill(.white).shadow(color: .black.opacity(0.3), radius: 1, y: 0.5).frame(width: knob, height: knob).offset(x: x)
                }
                .frame(height: g.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag(($0.location.x - knob / 2) / span) }
                    .onEnded { _ in endDrag() })
            }
            .accessibilityElement()
            .accessibilityLabel("\(name) volume").accessibilityValue(muted ? "Muted" : "\(Int((volume * 100).rounded())) percent")
            .accessibilityAdjustableAction { nudge($0 == .increment ? 0.05 : -0.05) }
        }
        .frame(height: Self.height)
    }
}

struct Pill: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.fennec(scheme == .dark ? 0 : -0.1)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}
