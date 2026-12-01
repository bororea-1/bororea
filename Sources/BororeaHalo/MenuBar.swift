import AppKit
import SwiftUI

/// the app's menu bar icon. Left-click slides the settings panel down from under the menu bar
/// (the desktop wallpaper can't take clicks: Finder's icon layer sits above it). Right-click
/// shows a small menu: About, Settings, Open at Login, Restore My Icon Tint, Uninstall, Quit.
final class MenuBarController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let panel = SettingsDropdown()
    private var invite: SyncInvite?

    init(state: AppState, player: Player) {
        super.init()
        if let button = item.button {
            button.image = Self.icon                          // same five bars as the app icon
            button.image?.accessibilityDescription = Brand.name
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        panel.install(state: state, player: player)
        NotificationCenter.default.addObserver(forName: .hideSettingsDropdown, object: nil, queue: .main) { [weak self] _ in
            self?.panel.hide()
        }
        invite = SyncInvite { [weak self] in self?.item.button?.window?.frame }

        func entry(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            return i
        }
        menu.items = [
            entry("About \(Brand.name)", #selector(about)),
            .separator(),
            entry("Settings…", #selector(showSettings), ","),
            entry("Sync Lyrics…", #selector(syncLyrics)),
            entry("Open at Login", #selector(toggleLogin(_:))),
            entry("Restore My Icon Tint", #selector(restoreTint)),
            entry("Disable Lock Screen Overlay", #selector(toggleOverlay)),
            .separator(),
            entry("Copy Diagnostic Info", #selector(copyDiagnostics)),
            entry("Report a Problem…", #selector(reportProblem)),
            .separator(),
            entry("Uninstall \(Brand.name)…", #selector(uninstall)),
            entry("Quit \(Brand.name)", #selector(quit), "q"),
        ]
        if let title = devValue("--choose-menu"), let item = menu.item(withTitle: title), let action = item.action {
            // Debug: choose a menu item as if clicked (the right-click menu has no accessibility hook).
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { NSApp.sendAction(action, to: item.target, from: item) }
        }
        if devFlag("--log-dropdown") {   // debug: open, log the landing spot
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in showSettings() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [self] in panel.logPlacement() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [self] in panel.hide() }
        }
    }

    /// the app's own five rounded bars (drawn here, not an SF Symbol: those can't be used as logos).
    /// A template image, so it follows the menu bar's light/dark look.
    private static let icon: NSImage = {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let heights: [CGFloat] = [5.5, 10, 14, 9.5, 6.5]
            let w: CGFloat = 2.2, gap: CGFloat = 1.3
            var x = (18 - (w * 5 + gap * 4)) / 2
            NSColor.black.setFill()
            for h in heights {
                NSBezierPath(roundedRect: NSRect(x: x, y: 9 - h / 2, width: w, height: h), xRadius: w / 2, yRadius: w / 2).fill()
                x += w + gap
            }
            return true
        }
        img.isTemplate = true
        return img
    }()

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            panel.hide()
            menu.item(withTitle: "Open at Login")?.state = LoginItem.isEnabled ? .on : .off
            menu.item(withTitle: "Disable Lock Screen Overlay")?.state = LockOverlay.userDisabled ? .on : .off
            // Only offered while the song playing has lyrics to time.
            menu.item(withTitle: "Sync Lyrics…")?.isHidden = !LyricSyncSession.shared.canSync
            // Only offered while the app is (or was) tinting your icons.
            menu.item(withTitle: "Restore My Icon Tint")?.isHidden = !(IconTinter.enabled || IconTinter.shared.hasBackup)
            item.menu = menu                                   // show the menu just this once
            item.button?.performClick(nil)
            item.menu = nil
        } else if panel.isShown {
            panel.hide()
        } else {
            showSettings()
        }
    }

    @objc private func showSettings() {
        guard let icon = item.button?.window?.frame, let screen = item.button?.window?.screen ?? NSScreen.main else { return }
        panel.show(under: icon, on: screen)
    }

    @objc private func syncLyrics() { panel.hide(); LyricSyncWindow.shared.show() }

    @objc private func toggleLogin(_ sender: NSMenuItem) { LoginItem.setEnabled(!LoginItem.isEnabled) }

    @objc private func restoreTint() { IconTinter.shared.restoreNow() }

    /// Kill switch: stop drawing on the lock screen (wallpaper mode keeps working).
    @objc private func toggleOverlay() { LockOverlay.userDisabled.toggle() }

    @objc private func copyDiagnostics() { Diagnostics.copy() }

    /// Opens a pre-filled GitHub issue; nothing is sent until you submit it there.
    @objc private func reportProblem() { panel.hide(); Diagnostics.reportProblem() }

    @objc private func about() {
        panel.hide()
        NSApp.activate(ignoringOtherApps: true)
        let small = NSFont.systemFont(ofSize: 11)
        let credits = NSMutableAttributedString(string: """
            Your Mac's lock screen, as a music visualiser.

            Made by \(Brand.developer). Open source under the MIT licence.

            """, attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor])
        if let licence = Bundle.main.url(forResource: "Licence", withExtension: "txt") {
            credits.append(NSAttributedString(string: "Read the licence\n\n", attributes: [.font: small, .link: licence]))
        }
        credits.append(NSAttributedString(string: "Lyrics are provided by ", attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor]))
        if let lrclib = URL(string: "https://lrclib.net") {
            credits.append(NSAttributedString(string: "LRCLIB", attributes: [.font: small, .link: lrclib]))
        }
        credits.append(NSAttributedString(string: """
            , a community database. Lyrics belong to their respective owners.

            \(Brand.name) is an independent project. It is not affiliated with, endorsed by, or \
            sponsored by Spotify or Apple. Spotify and Apple Music are trademarks of their respective owners.
            """, attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor]))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    @objc private func uninstall() {
        panel.hide()
        Uninstaller.run()
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

/// The settings panel in its own window just below the menu bar's level, so it slides out
/// from underneath the menu bar. Sized to its content (capped to the space below the menu
/// bar), with its top pinned under the icon so it only ever grows downward.
private final class SettingsDropdown {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private let window = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: true)
    private var host: NSHostingView<AnyView>?
    private let limits = DropdownLimits()
    private var top: CGFloat = 0                 // the panel's top edge, kept fixed while shown
    private var monitors: [Any] = []
    private(set) var isShown = false
    private static let gap: CGFloat = 6          // between the menu bar and the panel
    private static let pad: CGFloat = 8          // around the settings panel inside the window

    func install(state: AppState, player: Player) {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovable = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) - 1)  // under the menu bar
        let root = DropdownRoot(limits: limits, pad: Self.pad) { [weak self] size in self?.fit(size) }
            .environmentObject(state)
            .environmentObject(player)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: AnyView(root))
        host.sizingOptions = [.intrinsicContentSize]
        window.contentView = host
        self.host = host
    }

    func show(under icon: CGRect, on screen: NSScreen) {
        guard let host else { return }
        let visible = screen.visibleFrame                       // everything below the menu bar
        top = visible.maxY - Self.gap
        limits.maxHeight = visible.height - Self.gap * 2 - Self.pad * 2
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let width = SettingsPanel.width + Self.pad * 2
        let x = min(max(icon.midX - width / 2, visible.minX + 8), visible.maxX - width - 8)
        let final = CGRect(x: x, y: top - size.height, width: width, height: size.height)

        // Start tucked up behind the menu bar, then slide down into place.
        window.setFrame(final.offsetBy(dx: 0, dy: min(size.height, 420)), display: false)
        window.alphaValue = 0
        window.orderFrontRegardless()
        window.makeKey()
        isShown = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.34
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)   // quick out, soft landing
            window.animator().setFrame(final, display: true)
            window.animator().alphaValue = 1
        }
        addMonitors()
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        removeMonitors()
        let up = window.frame.offsetBy(dx: 0, dy: min(window.frame.height, 420))
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().setFrame(up, display: true)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.isShown else { return }
            self.window.orderOut(nil)
        })
    }

    func logPlacement() {
        let f = window.frame, v = (window.screen ?? NSScreen.main!).visibleFrame
        NSLog("BororeaHalo dropdown: top \(f.maxY) vs below-menu-bar \(v.maxY), bottom \(f.minY) vs screen bottom \(v.minY), x \(f.minX)-\(f.maxX) vs \(v.minX)-\(v.maxX), alpha \(window.alphaValue)")
    }

    /// Content changed size (e.g. Advanced opened): keep the top where it is, grow downward.
    private func fit(_ size: CGSize) {
        guard isShown, size.height > 0 else { return }
        var f = window.frame
        f.size.height = size.height
        f.origin.y = top - size.height
        window.setFrame(f, display: true)
    }

    // Close on a click anywhere else, or Esc.
    private func addMonitors() {
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in self?.hide() }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53 { self?.hide(); return nil }   // Esc
            return e
        }) { monitors.append(m) }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}

/// How tall the settings panel may get in the dropdown (the space below the menu bar).
private final class DropdownLimits: ObservableObject {
    @Published var maxHeight: CGFloat = 700
}

private struct DropdownRoot: View {
    @ObservedObject var limits: DropdownLimits
    let pad: CGFloat
    let onSize: (CGSize) -> Void
    var body: some View {
        SettingsPanel()
            .environment(\.settingsMaxHeight, limits.maxHeight)
            .padding(pad)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
    }
}
