import AppKit
import SwiftUI
import Translation
import Combine

/// Where the app is showing: nowhere, on the lock screen (or --preview), or as the desktop wallpaper.
enum Presentation { case none, lock, desktop }

final class AppState: ObservableObject {
    static let shared = AppState()
    /// Which window (lock screen or desktop) is in use. Each window only draws for its own role.
    @Published var presentation: Presentation = .none
    /// Something is showing (fades in/out with this).
    @Published var active = false
    @Published var expanded = false
    @Published var showLyrics = false
    @Published var showSettings = false
    @Published var uiVisible = true
    /// Really on the lock screen (not --preview). macOS permission prompts can't be answered here.
    @Published var onLockScreen = false
    /// Display is off: stop drawing and listening.
    @Published var displayAsleep = false
    /// Battery saver level (see PowerLevel).
    @Published var power: PowerLevel = .full
    var reduced: Bool { power != .full }     // lower frame rates
    var minimal: Bool { power == .minimal }  // animations wiped (Low Power Mode)
    /// Clickable media-widget area per window, in window coordinates (top-left origin).
    /// Per window, so the hidden one can't overwrite the visible one's.
    var widgetRects: [Presentation: CGRect] = [:]
}

extension Timer {
    /// A main-thread timer in `.common` mode, so it keeps firing while you scroll or drag.
    static func onMain(every interval: TimeInterval, repeats: Bool = true, tolerance: TimeInterval = 0,
                       _ block: @escaping () -> Void) -> Timer {
        let t = Timer(timeInterval: interval, repeats: repeats) { _ in block() }
        t.tolerance = tolerance
        RunLoop.main.add(t, forMode: .common)
        return t
    }
}

final class LockPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let preview = devFlag("--preview")
    let state = AppState.shared
    let player = Player.shared
    var window: LockPanel!            // lock screen (and --preview)
    var desktopWindow: NSWindow!      // live wallpaper, behind windows and icons
    var menuBar: MenuBarController?   // menu bar icon: settings popover + Quit
    var tracker: Timer?
    private var screensAsleep = false
    private var desktopOccluded = false
    private var hideDesktopWork: DispatchWorkItem?
    private var playingSub: AnyCancellable?
    private var paletteSub: AnyCancellable?
    private var mouseMonitors: [Any] = []
    private var idleTimer: Timer?
    private var activeWindow: NSWindow? {
        switch state.presentation { case .lock: window; case .desktop: desktopWindow; case .none: nil }
    }
    var termSource: DispatchSourceSignal?
    var lastMouse = NSPoint.zero
    var lastMove = Date()

    func applicationWillTerminate(_ note: Notification) { IconTinter.shared.restore(); BeatMeter.shared.shutdown() }

    func applicationDidFinishLaunching(_ note: Notification) {
        BandMix.registerDefaults()
        IconTinter.shared.restore()      // in case the app last quit without putting your icon tint back
        PowerMonitor.shared.onChange = { [weak self] in self?.updateSaving() }
        PowerMonitor.shared.start()
        updateSaving()
        // Quit cleanly on SIGTERM (login item restarts, pkill): close the audio tap first.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { IconTinter.shared.restore(); BeatMeter.shared.shutdown(); exit(0) }
        term.resume()
        termSource = term
        Watchdog.start()
        // First run: welcome and Open at Login come before anything that makes macOS ask for
        // permission (reading the player, the audio tap).
        let debugRun = devTools && CommandLine.arguments.count > 1   // dev builds: --preview, --test-…, etc.
        if !debugRun && !LaunchOptions.demo && !LoginItem.firstLaunchSetup() { NSApp.terminate(nil); return }
        player.start()
        LyricsModel.shared.start(player: player)
        makeWindow()
        makeDesktopWindow()
        if !(devTools && CommandLine.arguments.contains(where: { $0.hasPrefix("--test") || $0 == "--render-settings" })) {
            menuBar = MenuBarController(state: state, player: player)
        }

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.locked() }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.unlocked() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.fitToScreen() }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensAsleep = true; self?.updatePaused()
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensAsleep = false; self?.updatePaused()
        }
        // Desktop mode: pause when windows completely cover the wallpaper.
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                               object: desktopWindow, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.desktopOccluded = !self.desktopWindow.occlusionState.contains(.visible)
            self.updatePaused()
        }
        // Desktop mode follows playback and the setting.
        paletteSub = player.$palette.removeDuplicates().sink { [weak self] p in
            DispatchQueue.main.async { self?.updateIconTint(p) }      // new song colours
        }
        playingSub = player.$isPlaying.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.refreshDesktop() }
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshDesktop()
            self?.updateIconTint()                                     // Icon tint setting may have changed
            self?.updateSaving()                                       // Battery saver setting may have changed
        }

        // Safety net for missed lock/unlock events (and for starting while already locked). Cheap: every 2s.
        _ = Timer.onMain(every: 2) { [weak self] in self?.checkLockState() }

        screensAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        updatePaused()
        if preview { locked() } else {
            if !LaunchOptions.demo { askAudioPermissionIfNeeded() }
            checkLockState()
        }
        updateLive()
        if let pulseFile = devValue("--test-pulse") {
            // Debug: log beat levels to a file for 15 s, then quit.
            let url = URL(fileURLWithPath: pulseFile)
            var log = "granted=\(BeatMeter.granted) playing=\(player.isPlaying)\n"
            BeatMeter.shared.start()
            for n in 1...75 {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(n) * 0.2) {
                    let m = BeatMeter.shared
                    log += String(format: "B%.1f M%.1f T%.1f  ",
                                  m.pulse(BandMix(bass: 1, mids: 0, treble: 0)),
                                  m.pulse(BandMix(bass: 0, mids: 1, treble: 0)),
                                  m.pulse(BandMix(bass: 0, mids: 0, treble: 1)))
                    if n % 10 == 0 {
                        log += "\nbands: " + (0..<BeatMeter.bandCount).map { String(format: "%.1f", BeatMeter.shared.band($0)) }.joined(separator: " ") + "\n"
                    }
                    if n == 75 { try? log.write(to: url, atomically: true, encoding: .utf8); exit(0) }
                }
            }
        }
        if preview, devFlag("--expanded") {
            // Debug: open straight into full screen with lyrics.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
                lastMove = .distantFuture
                withAnimation(morph) { state.expanded = true; state.showLyrics = !devFlag("--no-lyrics") }
            }
        }
        if devFlag("--test-hang") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { sleep(15) } // watchdog should abort us
        }
        if devFlag("--test-reload-timing") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                LyricSyncStore.hideForTest = false
                NSLog("TESTRELOAD before: status=\(LyricsModel.shared.status) plain=\(LyricsModel.shared.plainText != nil)")
                LyricsModel.shared.reloadTiming()
                NSLog("TESTRELOAD after: status=\(LyricsModel.shared.status) mine=\(LyricsModel.shared.timedByYou)")
            }
        }
        if let lang = devValue("--prepare-translation") {
            // Debug: show macOS's download prompt for one translation language (e.g. "es"), then quit.
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 140), styleMask: [.titled], backing: .buffered, defer: false)
            w.title = "\(Brand.name): translation download"
            w.contentView = NSHostingView(rootView: PrepareTranslationView(source: Locale.Language(identifier: lang)))
            w.center(); w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        if let renderDir = devValue("--render-settings") {
            // Debug: render every settings page to PNGs, then quit.
            let dir = renderDir
            let was = UserDefaults.standard.string(forKey: "settingsPage")
            SettingsPanel.debugRender = true
            for page in SettingsPage.allCases {
                UserDefaults.standard.set(page.rawValue, forKey: "settingsPage")
                let view = ZStack(alignment: .topLeading) {
                    Color(red: 0.25, green: 0.05, blue: 0.08)
                    SettingsPanel().padding(20)
                }
                .frame(width: SettingsPanel.width + 40, height: 600, alignment: .topLeading)
                .environmentObject(state).environmentObject(player)
                .environment(\.colorScheme, .dark)
                let r = ImageRenderer(content: view)
                r.scale = 2
                if let img = r.nsImage, let tiff = img.tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: "\(dir)/settings-\(page.rawValue).png"))
                }
            }
            UserDefaults.standard.set(was, forKey: "settingsPage")
            exit(0)
        }
    }

    private func makeWindow() {
        window = LockPanel(contentRect: NSScreen.screens.first?.frame ?? .zero,
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.level = preview ? .statusBar : .screenSaver
        window.canBecomeVisibleWithoutLogin = true
        setUp(window, role: .lock)
    }

    /// A borderless window just above the wallpaper and below the desktop icons. It's a
    /// separate window because the lock screen one lives in macOS's lock screen layer.
    private func makeDesktopWindow() {
        desktopWindow = NSWindow(contentRect: NSScreen.screens.first?.frame ?? .zero,
                                 styleMask: [.borderless], backing: .buffered, defer: false)
        desktopWindow.isReleasedWhenClosed = false
        desktopWindow.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        desktopWindow.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        setUp(desktopWindow, role: .desktop)
    }

    /// Shared by both windows: transparent, shadowless, fixed and click-through to start with.
    private func setUp(_ w: NSWindow, role: Presentation) {
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.isMovable = false
        w.ignoresMouseEvents = true
        w.contentView = makeContent(role: role)
    }

    private func makeContent(role: Presentation) -> NSView {
        let root = RootView(role: role)
            .environmentObject(state)
            .environmentObject(player)
            .environmentObject(LyricsModel.shared)
            .environment(\.colorScheme, .dark)
        // The animated background gets its own hosting view, so its per-frame redraws
        // don't make SwiftUI re-lay-out the whole UI every frame.
        let bg = NSHostingView(rootView: BackgroundLayer(role: role)
            .environmentObject(state)
            .environmentObject(player))
        let ui = FirstMouseHostingView(rootView: root)
        let container = NSView()
        for v in [bg, ui] {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                v.topAnchor.constraint(equalTo: container.topAnchor),
                v.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
        return container
    }

    private static var screenIsLocked: Bool {
        let d = CGSessionCopyCurrentDictionary() as? [String: Any]
        return (d?["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    /// Asks macOS whether the screen is locked on a background queue: the call goes to the
    /// window server and once took over 5 s, which froze the main thread and tripped the watchdog.
    private let lockCheckQueue = DispatchQueue(label: "com.bororea.halo.lockcheck", qos: .utility)
    private var lockCheckInFlight = false
    private func checkLockState() {
        guard !preview, !lockCheckInFlight else { return }
        lockCheckInFlight = true
        lockCheckQueue.async { [weak self] in
            let locked = Self.screenIsLocked
            DispatchQueue.main.async {
                guard let self else { return }
                self.lockCheckInFlight = false
                if locked && self.state.presentation != .lock && !self.lockedWithoutOverlay { self.locked() }
                if !locked && (self.state.presentation == .lock || self.lockedWithoutOverlay) { self.unlocked() }
            }
        }
    }

    /// Battery saver: on, or Auto while on battery / in Low Power Mode.
    private func updateSaving() {
        let level = PowerMonitor.shared.level
        if state.power != level {
            withAnimation(.easeInOut(duration: 0.6)) { state.power = level }
            tracker?.invalidate(); tracker = nil      // restart at the new tick rate
            updateLive()
        }
    }

    private func updatePaused() {
        state.displayAsleep = screensAsleep || (state.presentation == .desktop && desktopOccluded)
        updateLive()
    }

    /// Only run timers while there's something on screen to update.
    private func updateLive() {
        let live = state.active && !state.displayAsleep
        player.setLive(live)
        LyricsModel.shared.setLive(live)
        // On the wallpaper you're using the Mac, so react to real mouse events instead of
        // polling 20× a second. The lock screen keeps polling (event monitors aren't reliable there).
        let useEvents = live && state.presentation == .desktop
        if useEvents, mouseMonitors.isEmpty {
            let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown, .scrollWheel]
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.track() }) { mouseMonitors.append(m) }
            if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.track(); return e }) { mouseMonitors.append(m) }
            track()
        } else if !useEvents, !mouseMonitors.isEmpty {
            mouseMonitors.forEach(NSEvent.removeMonitor)
            mouseMonitors = []
            idleTimer?.invalidate(); idleTimer = nil
        }
        if live, !useEvents, tracker == nil {
            tracker = .onMain(every: state.reduced ? 1.0 / 8 : 1.0 / 20, tolerance: state.reduced ? 0.05 : 0.01) { [weak self] in self?.track() }
        } else if !live || useEvents {
            tracker?.invalidate()
            tracker = nil
        }
    }

    private func fitToScreen() {
        guard let screen = NSScreen.screens.first else { return }
        window.setFrame(screen.frame, display: true)
        desktopWindow?.setFrame(screen.frame, display: true)
    }

    // MARK: Desktop wallpaper mode

    /// Shows the desktop wallpaper while music plays (and the setting is on); fades it out a
    /// few seconds after playback stops, so skipping tracks doesn't flicker.
    private func refreshDesktop() {
        guard !preview, state.presentation != .lock else { return }
        let enabled = UserDefaults.standard.bool(forKey: "desktopMode")
        if enabled && player.isPlaying && player.track != nil {
            hideDesktopWork?.cancel(); hideDesktopWork = nil
            if state.presentation != .desktop { showDesktop() }
        } else if state.presentation == .desktop, hideDesktopWork == nil {
            let work = DispatchWorkItem { [weak self] in self?.hideDesktopWork = nil; self?.hideDesktop() }
            hideDesktopWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (enabled ? 4 : 0), execute: work)
        }
    }

    private func showDesktop() {
        fitToScreen()
        state.showSettings = false
        state.uiVisible = true
        state.expanded = true
        state.showLyrics = true
        state.presentation = .desktop
        desktopWindow.orderFrontRegardless()      // its level keeps it behind other windows
        desktopOccluded = !desktopWindow.occlusionState.contains(.visible)
        withAnimation(.easeInOut(duration: 0.8)) { state.active = true }
        updateIconTint()
        updatePaused()
    }

    /// Icons follow the album colour only while the wallpaper shows (and the setting is on).
    private func updateIconTint(_ palette: [PaletteColor]? = nil) {
        if state.presentation == .desktop && IconTinter.enabled {
            IconTinter.shared.apply((palette ?? player.palette)[0].iconTint)
        } else {
            IconTinter.shared.restore()
        }
    }

    private func hideDesktop(animated: Bool = true) {
        guard state.presentation == .desktop else { return }
        IconTinter.shared.restore()
        if animated {
            withAnimation(.easeInOut(duration: 0.8)) { state.active = false }
            updateLive()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                guard let self, self.state.presentation == .desktop, !self.state.active else { return }
                self.state.presentation = .none
                self.desktopWindow.orderOut(nil)
                self.updatePaused()
            }
        } else {
            state.active = false
            state.presentation = .none
            desktopWindow.orderOut(nil)
            updatePaused()
        }
    }

    /// Locked, but the overlay is off (kill switch, untested macOS, safe mode or a failed
    /// private call): nothing is drawn on the lock screen, and the wallpaper returns on unlock.
    private var lockedWithoutOverlay = false

    private func locked() {
        hideDesktopWork?.cancel(); hideDesktopWork = nil
        hideDesktop(animated: false)              // the lock screen takes over
        guard preview || LockOverlay.enabled else { lockedWithoutOverlay = true; return }
        fitToScreen()
        // Music playing → cover the screen with the art straight away (unless set to Widget).
        state.expanded = player.isPlaying && LockOpens.current == .fullScreen
        state.showSettings = false
        state.uiVisible = true
        state.presentation = .lock
        window.orderFrontRegardless()
        if !preview {
            // Fail safe: if the private calls are missing or fail, take the window away again
            // and carry on without the overlay, rather than leave a window in a strange state.
            guard SkyLight.moveToLockScreen(window) else {
                LockOverlay.failedThisRun = true
                window.orderOut(nil)
                state.presentation = .none
                lockedWithoutOverlay = true
                return
            }
            state.onLockScreen = true
        }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { state.active = true }
        updateLive()
    }

    /// Beat pulse needs audio permission, and the prompt can only be answered while unlocked,
    /// so it's asked up front and never needed on the lock screen.
    private func askAudioPermissionIfNeeded() {
        if !BeatMeter.granted { BeatMeter.shared.requestPermission() }
    }

    private func unlocked() {
        guard !preview else { return }
        if lockedWithoutOverlay {
            lockedWithoutOverlay = false
            refreshDesktop()
            return
        }
        state.onLockScreen = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.askAudioPermissionIfNeeded() }
        withAnimation(.easeOut(duration: 0.25)) {
            state.active = false
            state.expanded = false
            state.showSettings = false
        }
        updateLive()
        window.ignoresMouseEvents = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, !self.state.active, self.state.presentation == .lock else { return }
            self.window.orderOut(nil)
            self.state.presentation = .none
            self.updatePaused()
            self.refreshDesktop()                 // back to the wallpaper if music is playing
        }
    }

    /// Mouse pass-through outside the widget, and idle auto-hide when full screen.
    private func track() {
        let mouse = NSEvent.mouseLocation
        let now = Date()
        if mouse != lastMouse {
            lastMouse = mouse
            lastMove = now
            if !mouseMonitors.isEmpty {           // event-driven: check again once the mouse rests
                idleTimer?.invalidate()
                idleTimer = Timer.scheduledTimer(withTimeInterval: 3.05, repeats: false) { [weak self] _ in self?.track() }
            }
            if !state.uiVisible { withAnimation(.easeOut(duration: 0.3)) { state.uiVisible = true } }
        } else if state.uiVisible, state.expanded, !state.showSettings, !RecordMode.on, now.timeIntervalSince(lastMove) > 3 {
            withAnimation(.easeInOut(duration: 0.8)) { state.uiVisible = false }
            // never hide the cursor while you're using the desktop
            if state.presentation == .lock { NSCursor.setHiddenUntilMouseMoves(true) }
        }

        guard let win = activeWindow else { return }
        let f = win.frame
        let p = CGPoint(x: mouse.x - f.minX, y: f.maxY - mouse.y)
        let overPlayer = player.track != nil
            && (state.widgetRects[state.presentation] ?? .zero).insetBy(dx: -6, dy: -6).contains(p)
        let ignore: Bool
        if !state.active {
            ignore = true
        } else if state.presentation == .desktop {
            // Finder's icon layer sits above the wallpaper and takes every click, so the wallpaper
            // never takes clicks; settings live in the menu bar icon instead.
            ignore = true
        } else if state.expanded {
            ignore = false
        } else {
            ignore = !overPlayer
        }
        if win.ignoresMouseEvents != ignore { win.ignoresMouseEvents = ignore }
    }
}



/// Debug (--prepare-translation <lang>): asks macOS to download a translation language.
private struct PrepareTranslationView: View {
    let source: Locale.Language
    @Local private var status = "Waiting for macOS…"
    var body: some View {
        Text(status).padding(30).frame(width: 420, height: 140)
            .translationTask(TranslationSession.Configuration(source: source, target: Locale.current.language)) { session in
                do { try await session.prepareTranslation(); status = "Ready. You can close this." ; NSLog("BororeaHalo translation ready") }
                catch { status = "Didn't finish: \(error.localizedDescription)" }
                try? await Task.sleep(for: .seconds(1.5)); exit(0)
            }
    }
}
