import SwiftUI
import Translation

// MARK: - Setting types (all saved with @AppStorage)


/// What appears when the Mac locks while music is playing.
enum LockOpens: String {
    case widget, fullScreen
    static var current: LockOpens { LockOpens(rawValue: UserDefaults.standard.string(forKey: "lockOpens") ?? "") ?? .fullScreen }
}

enum WidgetPosition: String {
    case higher, middle, lower
    var y: CGFloat { switch self { case .higher: 0.36; case .middle: 0.56; case .lower: 0.72 } }
}

enum WidgetSize: String {
    case small, medium, large
    var scale: CGFloat { switch self { case .small: 0.85; case .medium: 1; case .large: 1.25 } }
}

enum Motion: String {
    case bouncy, smooth, snappy
    var spring: Animation {
        switch self {
        case .bouncy: .spring(response: 0.55, dampingFraction: 0.7)
        case .smooth: .spring(response: 0.8, dampingFraction: 0.96)
        case .snappy: .spring(response: 0.36, dampingFraction: 0.86)
        }
    }
    static var current: Motion { Motion(rawValue: UserDefaults.standard.string(forKey: "motion") ?? "") ?? .bouncy }
}

enum PulseStrength: String {
    case subtle, medium, strong
    var k: Double { switch self { case .subtle: 0.5; case .medium: 1; case .strong: 1.7 } }
}

/// How much of a line's time on screen the letter fill takes.
enum FillSpeed: String {
    case relaxed, normal, quick
    var fraction: Double { switch self { case .relaxed: 0.9; case .normal: 0.78; case .quick: 0.65 } }
}

enum LyricsSize: String {
    case small, medium, large
    var factor: CGFloat { switch self { case .small: 0.82; case .medium: 1; case .large: 1.22 } }
}

/// How much bass / mids / treble drive an effect, each 0…1 (the settings sliders).
struct BandMix: Equatable {
    var bass: Float, mids: Float, treble: Float
    var total: Float { bass + mids + treble }

    /// Read straight from settings, so any thread (like the halo's) can use it.
    static func load(_ prefix: String) -> BandMix {
        let d = UserDefaults.standard
        if d.bool(forKey: prefix + "MixAuto") { return BeatMeter.shared.autoMix }   // picked per song
        return BandMix(bass: Float(d.double(forKey: prefix + "Bass")),
                       mids: Float(d.double(forKey: prefix + "Mids")),
                       treble: Float(d.double(forKey: prefix + "Treble")))
    }
    static var background: BandMix { load("bg") }
    static var halo: BandMix { load("halo") }

    /// Defaults: Auto on; the manual mixes start on the mids.
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            "bgBass": 0.0, "bgMids": 1.0, "bgTreble": 0.0,
            "haloBass": 0.0, "haloMids": 1.0, "haloTreble": 0.0,
            "haloIntensity": 1.0,
            "bgMixAuto": true, "haloMixAuto": true
        ])
    }
}

/// The app-wide spring, following the "Animation" setting.
var morph: Animation { Motion.current.spring }

// MARK: - Liquid Glass

struct AppGlass<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    var highlighted = false

    func body(content: Content) -> some View {
        var g: Glass = .regular
        if highlighted { g = g.tint(.white.opacity(0.2)) }
        if interactive { g = g.interactive() }
        // One panel look everywhere (widget, settings, buttons). No milky fill on top, so
        // the glass shows what's behind it; the edge is lit from above to give it thickness.
        return content
            .overlay(GlassRim(shape: shape).allowsHitTesting(false))
            .glassEffect(g, in: shape)
            .background(shape.fill(.black.opacity(0.001))           // shadow needs something to cast from
                .shadow(color: .black.opacity(0.22), radius: 16, y: 6))
    }
}

/// The lit edge of a glass panel: light falls from above, so the top rim is bright, the
/// sides fade, and the bottom catches a faint reflection. A soft glow just inside the top
/// edge reads as the rounded thickness of the glass.
private struct GlassRim<S: Shape>: View {
    let shape: S

    var body: some View {
        ZStack {
            shape.stroke(LinearGradient(stops: [
                .init(color: .white.opacity(0.55), location: 0),
                .init(color: .white.opacity(0.14), location: 0.35),
                .init(color: .white.opacity(0.06), location: 0.7),
                .init(color: .white.opacity(0.2), location: 1)
            ], startPoint: .top, endPoint: .bottom), lineWidth: 2)       // half of it is clipped away: a 1 pt inner edge
                .clipShape(shape)
            shape.stroke(.white.opacity(0.22), lineWidth: 10)
                .blur(radius: 5)
                .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center))
                .clipShape(shape)
        }
        .opacity(0.7)                                 // frosted glass already softens its own edge
        .blendMode(.plusLighter)
    }
}

extension View {
    func appGlass<S: Shape>(_ shape: S, interactive: Bool = false, highlighted: Bool = false) -> some View {
        modifier(AppGlass(shape: shape, interactive: interactive, highlighted: highlighted))
    }
}

// MARK: - Pulse on the beat

/// Scales content with the beat while "Beat pulse" is the background.
struct BeatBump: ViewModifier {
    let amount: CGFloat
    @AppStorage("backgroundStyle") private var bg: BackgroundStyle = .flowing
    @AppStorage("pulseStrength") private var strength: PulseStrength = .medium
    @EnvironmentObject var state: AppState
    private var paused: Bool { state.displayAsleep || state.minimal || amount == 0 }

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: state.reduced ? 1.0 / 15 : 1.0 / 30, paused: bg != .pulse || paused)) { _ in
            let lvl = bg == .pulse ? BeatMeter.shared.pulse(.background) * strength.k : 0
            content.scaleEffect(1 + amount * CGFloat(lvl))
        }
    }
}

// MARK: - Settings panel

/// Settings, grouped into categories of compact "label — control" rows. The panel is sized
/// to exactly fit its contents (no empty space), grows downward when Advanced opens, and
/// only scrolls if it's taller than the screen.
/// Lets a container (the menu bar panel) cap the settings panel's height.
private struct SettingsMaxHeightKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
extension EnvironmentValues {
    var settingsMaxHeight: CGFloat? {
        get { self[SettingsMaxHeightKey.self] }
        set { self[SettingsMaxHeightKey.self] = newValue }
    }
}

struct SettingsPanel: View {
    @Environment(\.settingsMaxHeight) private var maxHeightOverride
    @EnvironmentObject var state: AppState
    @AppStorage("backgroundStyle") private var bgStyle: BackgroundStyle = .flowing
    @AppStorage("pulseStrength") private var pulse: PulseStrength = .medium
    @AppStorage("motion") private var motion: Motion = .bouncy
    @AppStorage("audioBars") private var bars: BarsPlacement = .halo
    @AppStorage("haloIntensity") private var haloIntensity: Double = 1
    @AppStorage("haloAuto") private var haloAuto = true
    @AppStorage("audioTapGranted") private var audioGranted = false
    @ObservedObject private var player = Player.shared
    @ObservedObject private var autoReadout = HaloAutoReadout.shared
    @AppStorage("lyricsSize") private var lyricsSize: LyricsSize = .medium
    @AppStorage("fillSpeed") private var fill: FillSpeed = .normal
    @AppStorage("widgetPosition") private var position: WidgetPosition = .middle
    @AppStorage("widgetSize") private var size: WidgetSize = .medium
    @AppStorage("lockOpens") private var lockOpens: LockOpens = .fullScreen
    @AppStorage("desktopMode") private var desktopMode = false
    @AppStorage("iconTint") private var iconTint = false
    @AppStorage("batterySaver") private var saver: BatterySaver = .off
    @AppStorage("advancedOpen") private var advancedOpen = false
    @AppStorage("lyricsEnabled") private var lyricsEnabled = false
    @AppStorage("lyricsTranslate") private var translate = false
    @ObservedObject private var lyrics = LyricsModel.shared
    @Local private var download: TranslationSession.Configuration?
    @AppStorage("lockOverlayDisabled") private var overlayDisabled = false
    @ObservedObject private var perms = PermissionStatus.shared
    @Local private var contentHeight: CGFloat = 0

    /// Debug renders can't draw scroll view contents, so they render the content directly.
    static var debugRender = false
    static let width: CGFloat = 316
    private static let labelWidth: CGFloat = 76

    var body: some View {
        if Self.debugRender {
            content.frame(width: Self.width).appGlass(.rect(cornerRadius: 24))
        } else {
            panel
        }
    }

    private var panel: some View {
        let maxHeight = maxHeightOverride ?? (NSScreen.screens.first?.frame.height ?? 900) - 190
        return ScrollView(.vertical) {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                    withAnimation(morph) { contentHeight = h }
                }
        }
        .scrollIndicators(.never)
        .scrollDisabled(contentHeight <= maxHeight)
        .frame(width: Self.width, height: min(max(contentHeight, 40), maxHeight), alignment: .top)
        .appGlass(.rect(cornerRadius: 24))
        .animation(morph, value: bgStyle)
        .animation(morph, value: bars)
        .animation(morph, value: desktopMode)
        .animation(morph, value: overlayDisabled)
        .onAppear { HaloAutoReadout.watchers += 1; perms.refresh() }
        .onDisappear { HaloAutoReadout.watchers -= 1 }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let reason = LockOverlay.reason, !overlayDisabled {   // turned off by hand: the switch below says so
                note(reason)
            }
            // Where the app shows: each can be on or off on its own.
            group("Show on", icon: "macwindow.on.rectangle") {
                // Same setting as the menu bar's "Disable Lock Screen Overlay", shown the other way round.
                row("Lock screen") {
                    Segmented(value: Binding(get: { !overlayDisabled }, set: { overlayDisabled = !$0 }),
                              options: [(false, "Off"), (true, "On")])
                }
                row("Desktop") {
                    Segmented(value: $desktopMode, options: [(false, "Off"), (true, "On")])
                }
            }

            group("Appearance", icon: "paintpalette") {
                row("Background") {
                    Segmented(value: $bgStyle, options: [(.flowing, "Flowing"), (.artwork, "Artwork"), (.pulse, "Pulse")])
                }
                if bgStyle == .pulse {
                    row("Pulse") {
                        Segmented(value: $pulse, options: [(.subtle, "Subtle"), (.medium, "Medium"), (.strong, "Strong")])
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                row("Animation") {
                    Segmented(value: $motion, options: [(.bouncy, "Bouncy"), (.smooth, "Smooth"), (.snappy, "Snappy")])
                }
            }

            group("Visualizer", icon: "waveform") {
                row("Style") {
                    Segmented(value: $bars, options: [(.off, "Off"), (.halo, "Halo"), (.underControls, "Bars")])
                }
                if !audioGranted && player.isPlaying {
                    // Music is playing but no sound has reached the app: audio permission is probably off.
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Visuals not moving? \(Brand.name) needs permission to hear the music app (only that app; nothing is recorded). Turn on \(Brand.name) in System Settings → Privacy & Security → Screen & System Audio Recording → System Audio Recording Only.")
                            .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Settings") { Permissions.open("Privacy_ScreenCapture") }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                if bars == .halo {
                    row("Intensity") {
                        HStack(spacing: 6) {
                            // In Auto the slider is locked and shows the value Auto picked live.
                            Slider(value: Binding(get: { haloAuto ? autoReadout.value : haloIntensity },
                                                  set: { haloIntensity = $0 }),
                                   in: 0.25...2)
                                .appSlider(locked: haloAuto, value: autoReadout.value)
                            ChipButton(icon: "sparkles", label: "Auto", on: haloAuto, textSize: 10.5, padding: (8, 4),
                                       help: haloAuto ? "Auto adjusts the halo to each song. Click to set it yourself."
                                                      : "Let \(Brand.name) pick the intensity for each song") {
                                haloAuto.toggle()
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }

            if (bgStyle == .pulse || bars != .off) && !BeatMeter.granted {
                Text(state.onLockScreen ? "Needs audio access. Unlock your Mac and allow it when asked."
                     : "macOS will ask for audio access. Click Allow.")
                    .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
            }

            group("Lyrics", icon: "quote.bubble") {
                row("Show") {
                    Segmented(value: $lyricsEnabled, options: [(false, "Off"), (true, "On")])
                }
                if !lyricsEnabled {
                    note("When on, the song's title, artist, album and length are sent to LRCLIB, a free community lyrics database, to find synced lyrics.")
                } else {
                row("Size") {
                    Segmented(value: $lyricsSize, options: [(.small, "Small"), (.medium, "Medium"), (.large, "Large")])
                }
                row("Fill speed") {
                    Segmented(value: $fill, options: [(.relaxed, "Relaxed"), (.normal, "Normal"), (.quick, "Quick")])
                }
                row("Translate") {
                    Segmented(value: $translate, options: [(false, "Off"), (true, "On")])
                }
                if translate {
                    translateNote
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                note("Lyrics from LRCLIB (lrclib.net). Lyrics belong to their respective owners.")
                }
            }

            if !overlayDisabled {
                group("Lock screen", icon: "lock") {
                    row("Opens as") {
                        Segmented(value: $lockOpens, options: [(.widget, "Widget"), (.fullScreen, "Full screen")])
                    }
                    row("Position") {
                        Segmented(value: $position, options: [(.higher, "Higher"), (.middle, "Middle"), (.lower, "Lower")])
                    }
                    row("Size") {
                        Segmented(value: $size, options: [(.small, "Small"), (.medium, "Medium"), (.large, "Large")])
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if desktopMode {
                group("Wallpaper", icon: "menubar.dock.rectangle") {
                    row("Shows") {
                        ToggleChips(items: lyricsEnabled
                                    ? [("wpArt", "Art"), ("wpLyrics", "Lyrics"), ("wpClock", "Clock"), ("wpVisualizer", "Visuals")]
                                    : [("wpArt", "Art"), ("wpClock", "Clock"), ("wpVisualizer", "Visuals")])
                    }
                    // Only does anything when System Settings → Appearance → icons are "Tinted".
                    VStack(alignment: .leading, spacing: 4) {
                        row("Icon tint") {
                            Segmented(value: $iconTint, options: [(false, "Off"), (true, "Album colour")])
                        }
                        Text("Changes your Mac's icon tint (System Settings → Appearance → Tinted icons) to the album colour while the wallpaper shows, then puts yours back. If you pick a tint yourself, \(Brand.name) keeps it and turns this off.")
                            .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            group("Power", icon: "leaf") {
                row("Battery saver") {
                    Segmented(value: $saver, options: [(.off, "Off"), (.auto, "Auto"), (.on, "On")])
                }
                Text(saverNote)
                    .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }

            permissions

            advanced
        }
        .padding(14)
    }

    /// Under Lyrics → Translate: what it does, or which of this song's languages aren't translated.
    @ViewBuilder private var translateNote: some View {
        let language = Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "en") ?? "your language"
        if lyrics.translationNotes.isEmpty {
            note("Songs in other languages get a \(language) line under each lyric, even songs that mix languages. Translated on your Mac by macOS; nothing is sent anywhere.")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(lyrics.translationNotes) { n in
                    VStack(alignment: .leading, spacing: 6) {
                        note(n.text)
                        if n.needsDownload {
                            Button("Download") {
                                download = TranslationSession.Configuration(source: n.source, target: Locale.current.language)
                            }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .disabled(state.onLockScreen)
                        }
                    }
                }
            }
            // Shows Apple's own download prompt; once the language is on the Mac, translate.
            .translationTask(download) { session in
                try? await session.prepareTranslation()
                await MainActor.run { download = nil; lyrics.retranslate() }
            }
        }
    }

    private var saverNote: String {
        let reduced = "smoother on battery: lower frame rates, a lighter halo"
        let now: String
        switch state.power {
        case .full: now = ""
        case .reduced: now = " Now: reduced."
        case .minimal: now = " Now: Low Power Mode, animations paused."
        }
        switch saver {
        case .off: return "Full animation always."
        case .auto: return "On battery: \(reduced). Low Power Mode: animations pause.\(now)"
        case .on: return "Always \(reduced.replacingOccurrences(of: "smoother on battery: ", with: "")). Low Power Mode: animations pause.\(now)"
        }
    }

    /// Permission health check: most "it doesn't work" reports are a permission that's off.
    private var permissions: some View {
        group("Permissions", icon: "checkmark.shield") {
            permRow("Spotify", perms.spotify, section: "Privacy_Automation")
            permRow("Music", perms.music, section: "Privacy_Automation")
            HStack(spacing: 8) {
                dot(audioGranted ? .green : .gray)
                Text("Audio").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                    .frame(width: Self.labelWidth - 16, alignment: .leading)
                Text(audioGranted ? "Working" : "Not confirmed yet")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                Spacer()
                if !audioGranted { fixButton("Privacy_ScreenCapture") }
            }
            note(audioGranted ? "Only the music app is listened to; nothing is recorded."
                 : "Audio shows as working once music plays and sound arrives. If the visuals stay still, turn on \(Brand.name) in Privacy & Security → Screen & System Audio Recording → System Audio Recording Only.")
        }
    }

    private func permRow(_ app: String, _ st: AutomationState, section: String) -> some View {
        HStack(spacing: 8) {
            dot(st == .allowed ? .green : st == .denied ? .red : .gray)
            Text(app).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                .frame(width: Self.labelWidth - 16, alignment: .leading)
            Text(st.label).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            Spacer()
            if st == .denied { fixButton(section) }
        }
        .accessibilityElement(children: .combine)
    }

    private func dot(_ c: Color) -> some View {
        Circle().fill(c.opacity(0.9)).frame(width: 8, height: 8)
    }

    private func fixButton(_ section: String) -> some View {
        Button("Fix…") { Permissions.open(section) }
            .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
            .help("Open System Settings → Privacy & Security")
    }

    private func note(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Building blocks

    private func header(_ title: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold))
            Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.6)
        }
        .foregroundStyle(.white.opacity(0.5))
    }

    private func group<C: View>(_ title: String, icon: String, @ViewBuilder _ rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            header(title, icon: icon)
            VStack(alignment: .leading, spacing: 6) { rows() }
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: Self.labelWidth, alignment: .leading)
            control()
        }
    }

    /// Collapsed by default; when opened, the panel grows downward to show which sounds
    /// (bass / mids / treble) the pulse and halo follow.
    private var advanced: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
            Button {
                withAnimation(morph) { advancedOpen.toggle() }
            } label: {
                HStack {
                    header("Advanced", icon: "slider.horizontal.3")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.5))
                        .rotationEffect(.degrees(advancedOpen ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScale(amount: 0.97))

            if advancedOpen {
                VStack(alignment: .leading, spacing: 12) {
                    if bgStyle == .pulse { BandSliders(title: "Pulse follows", prefix: "bg") }
                    if bars == .halo { BandSliders(title: "Halo follows", prefix: "halo") }
                    if bgStyle != .pulse && bars != .halo {
                        Text("Turn on Beat pulse or the Halo to choose which sounds they follow.")
                            .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

/// On/off chips, each saved under its own settings key (default on).
struct ToggleChips: View {
    let items: [(key: String, label: String)]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.key) { ToggleChip(label: $0.label, key: $0.key) }
        }
    }

    private struct ToggleChip: View {
        let label: String
        @AppStorage private var on: Bool
        init(label: String, key: String) {
            self.label = label
            _on = AppStorage(wrappedValue: true, key)
        }
        var body: some View {
            Pill(label: label, on: on, textSize: 11, offText: 0.55, offFill: 0.07, press: 0.92,
                 animation: .spring(response: 0.3, dampingFraction: 0.75)) { on.toggle() }
        }
    }
}

/// Small glass-friendly segmented control.
struct Segmented<T: Hashable>: View {
    @Binding var value: T
    let options: [(T, String)]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options.indices, id: \.self) { i in
                let (v, label) = options[i]
                Pill(label: label, on: value == v, textSize: 11.5, offText: 0.7, offFill: 0, press: 0.94,
                     animation: .spring(response: 0.35, dampingFraction: 0.75)) { value = v }
            }
        }
        .padding(3)
        .background(Capsule().fill(.white.opacity(0.07)))
    }
}

/// Full-width capsule choice: one segment of `Segmented`, or one of the `ToggleChips`.
private struct Pill: View {
    let label: String
    let on: Bool
    let textSize: CGFloat, offText: Double, offFill: Double, press: CGFloat
    let animation: Animation
    let action: () -> Void

    var body: some View {
        Button {
            withAnimation(animation) { action() }
        } label: {
            Text(label)
                .font(.system(size: textSize, weight: on ? .semibold : .medium))
                .foregroundStyle(.white.opacity(on ? 1 : offText))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(Capsule().fill(.white.opacity(on ? 0.24 : offFill)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale(amount: press))
    }
}

/// Small icon + label toggle (the Auto and Sync buttons).
struct ChipButton: View {
    let icon: String
    let label: String
    let on: Bool
    var textSize: CGFloat = 10
    var padding: (h: CGFloat, v: CGFloat) = (7, 3)
    let help: String
    let action: () -> Void

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { action() }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 9.5, weight: .bold))
                Text(label).font(.system(size: textSize, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(on ? 1 : 0.7))
            .padding(.horizontal, padding.h)
            .padding(.vertical, padding.v)
            .background(Capsule().fill(.white.opacity(on ? 0.26 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScale(amount: 0.9))
        .help(help)
    }
}

extension View {
    /// The settings sliders: small and white; dimmed and locked while Auto drives them.
    func appSlider(locked: Bool, value: Double) -> some View {
        controlSize(.small)
            .tint(.white)
            .disabled(locked)
            .opacity(locked ? 0.6 : 1)
            .animation(.easeInOut(duration: 0.25), value: value)
    }
}

/// Bass / Mids / Treble sliders, saved as <prefix>Bass, <prefix>Mids, <prefix>Treble.
/// The Sync button links the Pulse ("bg") and Halo ("halo") groups so they always match.
struct BandSliders: View {
    let title: String
    let prefix: String
    @AppStorage private var bass: Double
    @AppStorage private var mids: Double
    @AppStorage private var treble: Double
    @AppStorage("syncBandMixes") private var synced = false
    @AppStorage private var auto: Bool
    @ObservedObject private var readout = HaloAutoReadout.shared

    private static let keys = ["Bass", "Mids", "Treble"]
    private var other: String { prefix == "bg" ? "halo" : "bg" }

    init(title: String, prefix: String) {
        self.title = title
        self.prefix = prefix
        _bass = AppStorage(wrappedValue: 0, prefix + "Bass")
        _mids = AppStorage(wrappedValue: 1, prefix + "Mids")
        _treble = AppStorage(wrappedValue: 0, prefix + "Treble")
        _auto = AppStorage(wrappedValue: true, prefix + "MixAuto")
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                ChipButton(icon: "sparkles", label: "Auto", on: auto,
                           help: auto ? "Following the main instruments of each song. Click to set the mix yourself."
                                      : "Let \(Brand.name) find each song's main instruments") {
                    auto.toggle()
                    if synced { UserDefaults.standard.set(auto, forKey: other + "MixAuto") }   // twin follows
                }
                ChipButton(icon: "link", label: synced ? "Synced" : "Sync", on: synced,
                           help: synced ? "Pulse and Halo move together. Click to unlink."
                                        : "Make Pulse and Halo follow exactly the same mix") {
                    if !synced {
                        // Linking copies these sliders to the other group so they start identical.
                        for k in Self.keys {
                            UserDefaults.standard.set(UserDefaults.standard.double(forKey: prefix + k), forKey: other + k)
                        }
                        UserDefaults.standard.set(auto, forKey: other + "MixAuto")
                    }
                    synced.toggle()
                }
            }
            .padding(.bottom, 2)
            // In Auto the sliders are locked and show the mix picked for this song.
            row("Bass", value: auto ? Double(readout.mix.bass) : bass, key: "Bass") { bass = $0 }
            row("Mids", value: auto ? Double(readout.mix.mids) : mids, key: "Mids") { mids = $0 }
            row("Treble", value: auto ? Double(readout.mix.treble) : treble, key: "Treble") { treble = $0 }
            if !auto && bass + mids + treble < 0.01 {
                Text("Turn one up to make it react.")
                    .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func row(_ name: String, value: Double, key: String, set: @escaping (Double) -> Void) -> some View {
        let binding = Binding<Double>(
            get: { value },
            set: { v in
                set(v)
                if synced { UserDefaults.standard.set(v, forKey: other + key) }   // move the twin too
            })
        return HStack(spacing: 8) {
            Text(name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 76, alignment: .leading)
            Slider(value: binding, in: 0...1)
                .appSlider(locked: auto, value: value)
            Text("\(Int((value * 100).rounded()))%")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 34, alignment: .trailing)
        }
    }
}
