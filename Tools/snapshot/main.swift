import AppKit
import CoreAudio
import SwiftUI
// Draws the README pictures from Fennec's real panel (Views.swift) and menu bar face (Art.swift), with made-up apps and
// devices so nothing from the Mac that draws them gets in. Built and run by Tools/snapshot/snapshot.sh.
// usage: snapshot <out folder> [--menubar]
let out = CommandLine.arguments[1]

func save(_ image: CGImage, _ file: String) {
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
}
func app(_ path: String, _ kind: Kind = .app, playing: Bool = true, name: String? = nil) -> AppAudio {
    AppAudio(id: path, name: name ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension, path: path, processes: [1],
             playing: playing, deviceUID: playing ? "phones" : nil, kind: kind)
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    let devices = [Device(object: 1, id: "phones", name: "Giraffe Headphones", transport: kAudioDeviceTransportTypeBluetooth, rate: 48000),
                   Device(object: 2, id: "speakers", name: "Burrow Speakers", transport: kAudioDeviceTransportTypeUSB, rate: 48000)]
    // Only apps that come with macOS, so the pictures are the same whoever draws them.
    let music = app("/System/Applications/Music.app"), safari = app("/System/Cryptexes/App/System/Applications/Safari.app"),
        podcasts = app("/System/Applications/Podcasts.app", playing: false), messages = app("/System/Applications/Messages.app", playing: false),
        calls = app("/usr/libexec/avconferenced", .system, name: "FaceTime Calls")
    let store = SoundStore(live: false)
    store.show(Snapshot(apps: [music, safari, podcasts, messages, calls], devices: devices, defaultUID: "phones", alertsUID: "phones"),
               [music.id: Choice(volume: 0.4, deviceUID: "speakers", deviceName: "Burrow Speakers"), safari.id: Choice(volume: 0.75), messages.id: Choice(volume: 0.6, muted: true)],
               alerts: 0.3, alertOutput: .follow)
    // In a window of its own rather than an ImageRenderer, which leaves menus and scrolling lists out.
    for dark in [true, false] {
        let view = PanelView(store: store)
            .fixedSize(horizontal: false, vertical: true)
            .background(Color(white: dark ? 0.14 : 0.965)).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .padding(24)
            .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isOpaque = false; window.backgroundColor = .clear; window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date() + 0.3)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2), pixelsHigh: Int(host.bounds.height * 2), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: rep)
        save(rep.cgImage!, "\(out)/panel-\(dark ? "dark" : "light").png")
    }
}

// With --menubar (for the media pack), the menu bar face too, ears up, in white for a dark menu bar and black for a
// light one, at 8× so it stays sharp.
if CommandLine.arguments.contains("--menubar") {
    for (name, gray) in [("dark", 1.0), ("light", 0.0)] {
        let zoom: CGFloat = 8, w = Int(Art.barSize.width * zoom), h = Int(Art.barSize.height * zoom)
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: zoom, y: -zoom)
        Art.drawBar(c, ink: CGColor(gray: gray, alpha: 1), perk: 1)
        save(c.makeImage()!, "\(out)/menubar-\(name).png")
    }
}
