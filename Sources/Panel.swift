import AppKit
import Combine
import SwiftUI

/// The panel under the menu bar item. It behaves like the system's own: it opens without making Fennec
/// the active app, so the window you were using stays in front and in focus.
@MainActor
final class StatusPanel: NSObject, NSWindowDelegate {
    private final class Window: NSPanel {
        var onCancel: () -> Void = {}
        override var canBecomeKey: Bool { true } // for Escape and keyboard navigation
        override func cancelOperation(_ sender: Any?) { onCancel() }
    }
    private final class Host: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private let store: SoundStore
    private let button: NSStatusBarButton
    private var window: Window?
    private var monitors: [Any] = []
    private var changes: AnyCancellable?
    private var wanted: CGFloat = 0             // how tall the content is now
    private static let corner: CGFloat = 16, gap: CGFloat = 5

    var isOpen: Bool { window != nil }

    init(store: SoundStore, button: NSStatusBarButton) {
        self.store = store
        self.button = button
        super.init()
        store.dismissPanel = { [weak self] in self?.close() }
        button.target = self
        button.action = #selector(toggle)
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(close), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(close), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    /// A click opens the panel; a right-click (or Control-click) shows a short native menu, like other menu bar apps.
    @objc func toggle() {
        if let event = NSApp.currentEvent, event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            close()
            return showMenu()
        }
        if isOpen { close() } else { open() }
    }

    private func showMenu() {
        store.refreshLogin()
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, key: String = "", on: Bool = false, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.state = on ? .on : .off
            item.isEnabled = enabled
            menu.addItem(item)
        }
        add("Reset All Apps", #selector(reset), enabled: store.anyChanged)
        menu.addItem(.separator())
        add("About Fennec", #selector(about))
        menu.addItem(.separator())
        add("Open at Login", #selector(toggleLogin), on: store.openAtLogin)
        add(Updater.shared.busy ? "Checking for Updates…" : "Check for Updates…", #selector(checkUpdates), enabled: !Updater.shared.busy)
        add("Check for Updates Automatically", #selector(toggleAutomatic), on: Updater.shared.automatic == true)
        menu.addItem(.separator())
        add("Quit Fennec", #selector(quit), key: "q")
        // Shown under the item, like the system's own menus. popUp returns once the menu has closed.
        button.highlight(true)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
        button.highlight(false)
    }

    /// The standard About window, like Giraffe's: a line on what Fennec is and where to find out more. The copyright line
    /// comes from NSHumanReadableCopyright in Info.plist (build.sh). It's the one thing besides an update that puts a
    /// window in front, and only when asked.
    @objc private func about() {
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        center.paragraphSpacing = 6
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let credits = NSMutableAttributedString(string: "Fennec is all ears.\nEvery app at its own volume, on its own speakers.\n", attributes: [
            .font: small, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: center])
        let links = [("Website", "https://fennec.nick.earth"), ("Source", "https://github.com/nick-earth/fennec"),
                     ("Privacy", "https://fennec.nick.earth/privacy"), ("Sponsor", "https://github.com/sponsors/nick-earth"), ("Ko-fi", "https://ko-fi.com/nickearth")]
        for (i, (title, url)) in links.enumerated() {
            if i > 0 { credits.append(NSAttributedString(string: "  ·  ", attributes: [.font: small, .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: center])) }
            credits.append(NSAttributedString(string: title, attributes: [.font: small, .link: URL(string: url)!, .paragraphStyle: center]))
        }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
    @objc private func reset() { store.resetAll() }
    @objc private func toggleLogin() { store.setOpenAtLogin(!store.openAtLogin) }
    @objc private func checkUpdates() { Task { await Updater.shared.check(manual: true) } }
    @objc private func toggleAutomatic() { Updater.shared.automatic = !(Updater.shared.automatic ?? false) }
    @objc private func quit() { NSApp.terminate(nil) }

    func open() {
        guard !isOpen, button.window != nil else { return }
        store.panelOpened()
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: PanelView.width, height: 100),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.delegate = self
        window.onCancel = { [weak self] in self?.close() }
        window.setAccessibilityLabel("Fennec")

        let content = PanelView(store: store)
            .fixedSize(horizontal: false, vertical: true)
            // Not resized here, in the middle of SwiftUI's update, which left the newly uncovered part of the panel undrawn.
            // fitBeforeDrawing does it first; this is only for a change it couldn't see coming.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] h in
                self?.wanted = h
                DispatchQueue.main.async { self?.fitIfNeeded() }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        let host = Host(rootView: AnyView(content))
        host.sizingOptions = .intrinsicContentSize // only to measure it: after this the window sets the size
        let height = host.fittingSize.height
        host.sizingOptions = []
        window.contentView = Self.backdrop(for: host)
        self.window = window
        wanted = height
        fit(height: height)
        fitBeforeDrawing(host)
        // A quick fade in, to match the fade out.
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; window.animator().alphaValue = 1 }
        // The button clears its own highlight when the mouse comes up, so set it again after that.
        button.highlight(true)
        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
                DispatchQueue.main.async { if let self, self.isOpen { self.button.highlight(true) } }
                return event
            },
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                // A click on the menu bar item itself is left to toggle().
                guard let self, !self.buttonFrame.contains(NSEvent.mouseLocation) else { return }
                self.close()
            },
        ].compactMap { $0 }
        DispatchQueue.main.async { if self.isOpen { self.button.highlight(true) } }
    }

    @objc func close() {
        guard let window else { return }
        self.window = nil
        changes = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        button.highlight(false)
        store.panelClosed()
        window.delegate = nil
        window.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            window.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                window.orderOut(nil)
                window.contentView = nil
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    private var buttonFrame: NSRect {
        button.window.map { $0.convertToScreen(button.convert(button.bounds, to: nil)) } ?? .zero
    }

    /// Rows that come or go change the panel's height. Both have to reach the screen together, or for a frame the rows sit in
    /// a panel of the old size: the list jumps up as it opens and leaves a gap as it closes. So the moment a change is made,
    /// before the run loop gets round to drawing it, the content is laid out and the window made to fit.
    private func fitBeforeDrawing(_ host: NSView) {
        var waiting = false
        changes = store.objectWillChange.sink { [weak self, weak host] in
            guard !waiting else { return }
            waiting = true
            RunLoop.main.perform(inModes: [.common]) {
                waiting = false
                MainActor.assumeIsolated {
                    host?.layoutSubtreeIfNeeded()
                    self?.fitIfNeeded()
                }
            }
        }
    }
    private func fitIfNeeded() {
        guard let window, window.frame.height != wanted.rounded(.up) else { return }
        fit(height: wanted)
    }

    /// Hangs from the menu bar, lined up with the item and kept on screen.
    private func fit(height: CGFloat) {
        guard let window, height > 0 else { return }
        let anchor = buttonFrame
        let screen = (button.window?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = max(screen.minX + 8, min(anchor.minX, screen.maxX - PanelView.width - 8))
        window.setFrame(NSRect(x: x.rounded(), y: (anchor.minY - Self.gap - height).rounded(), width: PanelView.width, height: height.rounded(.up)), display: true)
        window.contentView?.layoutSubtreeIfNeeded()
        window.contentView?.needsDisplay = true
        // The shadow is traced from what is on screen, so redo it once the rounded glass has been drawn at this size.
        for delay in [0.05, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak window] in window?.invalidateShadow() }
        }
    }

    private static func backdrop(for content: NSView) -> NSView {
        // Glass draws a shadow of its own into the square corners. Clipping it leaves the window's shadow a rounded shape to follow.
        let clip = NSView()
        clip.wantsLayer = true
        clip.layer?.cornerRadius = corner
        clip.layer?.cornerCurve = .continuous
        clip.layer?.masksToBounds = true
        let back: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = corner
            glass.contentView = content
            back = glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .menu
            blur.state = .active
            content.frame = blur.bounds
            content.autoresizingMask = [.width, .height]
            blur.addSubview(content)
            back = blur
        }
        back.frame = clip.bounds
        back.autoresizingMask = [.width, .height]
        clip.addSubview(back)
        return clip
    }
}
