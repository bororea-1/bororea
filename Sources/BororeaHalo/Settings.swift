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

/// Which glass: the settings panel always wears the theme; the widget and round buttons
/// only when Settings → Customise → Widget and buttons is on.
enum GlassRole { case widget, settings }

struct AppGlass<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    var highlighted = false
    var role: GlassRole = .widget
    @AppStorage("theme") private var theme: AppTheme = .glass
    @AppStorage("themeWidget") private var themeWidget = false
    @AppStorage("glassEffect") private var glassOn = true
    @ObservedObject private var player = Player.shared

    /// The settings panel always wears the theme; the widget and buttons only when asked.
    private var colors: ThemeColors {
        role == .settings || themeWidget ? theme.colors(palette: player.palette) : ThemeColors()
    }

    private var glass: Glass {
        var g: Glass = .regular
        if role == .widget, let tint = colors.glassTint { g = g.tint(tint) }
        if highlighted { g = g.tint(colors.themed && role == .widget ? colors.accent.opacity(0.55) : .white.opacity(0.2)) }
        if interactive { g = g.interactive() }
        return g
    }

    // One panel look everywhere (widget, settings, buttons). No milky fill on top, so
    // the glass shows what's behind it; the edge is lit from above to give it thickness.
    @ViewBuilder func body(content: Content) -> some View {
        let shadow = shape.fill(.black.opacity(0.001))              // shadow needs something to cast from
            .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
        if glassOn {
            content.overlay(GlassRim(shape: shape).allowsHitTesting(false))   // the shine on the rim is part of the glass
                .glassEffect(glass, in: shape).background(shadow)
        } else {
            // Settings → Customise → Glass effect off: solid panels in the theme's colour, no shine.
            let base = role == .settings || themeWidget ? colors.solid : ThemeColors().solid
            content.background {
                ZStack {
                    shape.fill(base)
                    if highlighted { shape.fill(colors.themed && role == .widget ? colors.accent.opacity(0.45) : .white.opacity(0.18)) }
                }
            }
            .background(shadow)
        }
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
    func appGlass<S: Shape>(_ shape: S, interactive: Bool = false, highlighted: Bool = false, role: GlassRole = .widget) -> some View {
        modifier(AppGlass(shape: shape, interactive: interactive, highlighted: highlighted, role: role))
    }
}

// MARK: - Pulse on the beat

/// Scales content with the beat while "Beat pulse" is the background.
struct BeatBump: ViewModifier {
    let amount: CGFloat
    @AppStorage("backgroundStyle") private var bg: BackgroundStyle = .flowing
    @AppStorage("pulseStrength") private var strength: PulseStrength = .medium
    @EnvironmentObject var state: AppState
    private var paused: Bool { state.displayAsleep || state.reduced || amount == 0 }

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: RecordMode.on ? 1.0 / 60 : state.reduced ? 1.0 / 15 : 1.0 / 30, paused: bg != .pulse || paused)) { _ in
            let lvl = bg == .pulse && !state.reduced ? BeatMeter.shared.pulse(.background) * strength.k : 0
            content.scaleEffect(1 + amount * CGFloat(lvl))
        }
    }
}

// MARK: - Settings panel

/// Lets a container (the menu bar panel) cap the settings panel's height.
private struct SettingsMaxHeightKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
extension EnvironmentValues {
    var settingsMaxHeight: CGFloat? {
        get { self[SettingsMaxHeightKey.self] }
        set { self[SettingsMaxHeightKey.self] = newValue }
    }
}

/// The settings pages, in sidebar order.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, customise, appearance, visualizer, lyrics, lockScreen, wallpaper, power, permissions
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .customise: "Customise"
        case .appearance: "Appearance"
        case .visualizer: "Visualizer"
        case .lyrics: "Lyrics"
        case .lockScreen: "Lock Screen"
        case .wallpaper: "Wallpaper"
        case .power: "Power"
        case .permissions: "Permissions"
        }
    }
    var icon: String {
        switch self {
        case .general: "switch.2"
        case .customise: "paintbrush"
        case .appearance: "paintpalette"
        case .visualizer: "waveform"
        case .lyrics: "quote.bubble"
        case .lockScreen: "lock"
        case .wallpaper: "menubar.dock.rectangle"
        case .power: "leaf"
        case .permissions: "checkmark.shield"
        }
    }
    /// One line under the page title.
    var subtitle: String {
        switch self {
        case .general: "Choose where it shows up."
        case .customise: "Make it yours."
        case .appearance: "What sits behind your music."
        case .visualizer: "The bits that move with the music."
        case .lyrics: "For when you want to sing along."
        case .lockScreen: "What you see when you lock your Mac."
        case .wallpaper: "Your music, behind your windows."
        case .power: "Handy if you're on battery a lot."
        case .permissions: "If something isn't working, check here first."
        }
    }
}

/// Settings: a sidebar of pages on the left, the chosen page on the right. Each setting is
/// a row (name and control) with a short description under it. The panel keeps one size
/// while you switch pages; a long page scrolls. It reopens on the last page you used.
struct SettingsPanel: View {
    @Environment(\.settingsMaxHeight) private var maxHeightOverride
    @EnvironmentObject var state: AppState
    @AppStorage("settingsPage") private var page: SettingsPage = .general
    @AppStorage("glassEffect") private var glassOn = true
    @AppStorage("theme") private var theme: AppTheme = .glass
    @AppStorage("themeWidget") private var themeWidget = false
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
    @AppStorage("lyricsEnabled") private var lyricsEnabled = false
    @AppStorage("lyricsTranslate") private var translate = false
    @AppStorage("syncReminders") private var syncReminders = true
    @ObservedObject private var lyrics = LyricsModel.shared
    @Local private var download: TranslationSession.Configuration?
    @AppStorage("lockOverlayDisabled") private var overlayDisabled = false
    @ObservedObject private var perms = PermissionStatus.shared

    /// Debug renders can't draw scroll view contents, so they render the page directly.
    static var debugRender = false
    static let width: CGFloat = 540
    private static let sidebarWidth: CGFloat = 156
    private static let preferredHeight: CGFloat = 540

    var body: some View {
        let maxHeight = maxHeightOverride ?? (NSScreen.screens.first?.frame.height ?? 900) - 190
        HStack(spacing: 0) {
            sidebar
                .background(colors.sidebar ?? .clear)
            Rectangle().fill(.white.opacity(0.1)).frame(width: 1)
            Group {
                if Self.debugRender {
                    pageContent.frame(maxHeight: .infinity, alignment: .top).clipped()
                } else {
                    ScrollView(.vertical) { pageContent }
                        .scrollIndicators(.never)
                        .id(page)                                  // each page starts at the top
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(width: Self.width, height: min(Self.preferredHeight, maxHeight))
        .background(colors.wash ?? .clear)
        .clipShape(.rect(cornerRadius: 24))
        .environment(\.themeColors, colors)
        .appGlass(.rect(cornerRadius: 24), role: .settings)
        .animation(.easeInOut(duration: 0.35), value: theme)
        .animation(.easeInOut(duration: 0.6), value: colors)
        .animation(morph, value: bgStyle)
        .animation(morph, value: bars)
        .animation(morph, value: desktopMode)
        .animation(morph, value: overlayDisabled)
        .animation(morph, value: lyricsEnabled)
        .animation(morph, value: translate)
        .onAppear { HaloAutoReadout.watchers += 1; perms.refresh() }
        .onDisappear { HaloAutoReadout.watchers -= 1 }
    }

    /// This theme's colours, for the song playing now.
    private var colors: ThemeColors { theme.colors(palette: player.palette) }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Brand.name)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 10)
            ForEach(SettingsPage.allCases) { p in
                SidebarItem(page: p, selected: page == p, warning: hasWarning(p), colors: colors) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { page = p }
                }
            }
            Spacer(minLength: 8)
            Text("Version \(Brand.version)")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.4))
                .padding(.horizontal, 10)
        }
        .padding(10)
        .frame(width: Self.sidebarWidth, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// A small dot on pages that need attention (a permission off, a language to download).
    private func hasWarning(_ p: SettingsPage) -> Bool {
        switch p {
        case .permissions: perms.spotify == .denied || perms.music == .denied
        case .lyrics: translate && lyrics.translationNotes.contains(where: \.needsDownload)
        case .general: LockOverlay.reason != nil && !overlayDisabled
        default: false
        }
    }

    // MARK: Pages

    private var pageContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    if colors.tiles {
                        Image(systemName: page.icon)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ThemeColors.tile(page)))
                    }
                    Text(page.title)
                        .font(.system(size: colors.serif ? 20 : 18, weight: .bold, design: colors.serif ? .serif : .default))
                        .foregroundStyle(.white)
                }
                Text(page.subtitle)
                    .font(.system(size: 11.5, design: colors.serif ? .serif : .default))
                    .italic(colors.serif)
                    .foregroundStyle(colors.muted)
            }
            .padding(.bottom, 2)
            switch page {
            case .general: general
            case .customise: customise
            case .appearance: appearance
            case .visualizer: visualizer
            case .lyrics: lyricsPage
            case .lockScreen: lockScreen
            case .wallpaper: wallpaper
            case .power: power
            case .permissions: permissions
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let reason = LockOverlay.reason, !overlayDisabled {   // turned off by hand: the switch says so
                note(reason)
            }
            card {
                // Same setting as the menu bar's "Disable Lock Screen Overlay", shown the other way round.
                setting("Lock screen", "Shows the player on your lock screen whenever music's playing. It's the main thing the app does, so I'd leave it on.") {
                    Segmented(value: Binding(get: { !overlayDisabled }, set: { overlayDisabled = !$0 }),
                              options: [(false, "Off"), (true, "On")])
                }
                divider
                setting("Desktop", "Shows the full-screen view as your wallpaper while music plays. It sits behind your windows, so it won't get in the way.") {
                    Segmented(value: $desktopMode, options: [(false, "Off"), (true, "On")])
                }
            }
            note("You can have one, both or neither. The Lock Screen and Wallpaper pages have more options for each.")
        }
    }

    private var customise: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                Text("Theme")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(AppTheme.allCases) { t in
                        ThemeTile(theme: t, selected: theme == t, palette: player.palette) {
                            withAnimation(.easeInOut(duration: 0.35)) { theme = t }
                        }
                    }
                }
                note(theme.blurb)
            }
            card {
                setting("Glass effect", glassOn
                        ? "Panels are see-through and pick up the colours behind them."
                        : "Panels are solid instead. Easier to read if your wallpaper is busy.") {
                    Segmented(value: $glassOn, options: [(true, "On"), (false, "Off")])
                }
            }
            card {
                setting("Widget and buttons", theme == .glass
                        ? "Pick a theme above first, then you can use its colours on the widget and buttons too."
                        : "Uses the \(theme.title.lowercased()) colours on the lock screen widget and the round buttons as well, so it all matches.") {
                    Segmented(value: $themeWidget, options: [(false, "Off"), (true, "On")])
                }
                .opacity(theme == .glass ? 0.45 : 1)
                .disabled(theme == .glass)
            }
        }
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                setting("Background", "Flowing slowly blends the colours from the album art. Artwork shows a blurred version of the cover. Pulse flashes in time with the beat.") {
                    Segmented(value: $bgStyle, options: [(.flowing, "Flowing"), (.artwork, "Artwork"), (.pulse, "Pulse")])
                }
                if bgStyle == .pulse {
                    divider
                    setting("Pulse strength", "How much the background flashes. Subtle is nice for chilled music, and Strong is better for anything loud.") {
                        Segmented(value: $pulse, options: [(.subtle, "Subtle"), (.medium, "Medium"), (.strong, "Strong")])
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                divider
                setting("Animation", "Changes how things move when you open or close something. Try each one and see which you like.") {
                    Segmented(value: $motion, options: [(.bouncy, "Bouncy"), (.smooth, "Smooth"), (.snappy, "Snappy")])
                }
            }
            if bgStyle == .pulse {
                card {
                    BandSliders(title: "Pulse follows", prefix: "bg")
                    note("Pick which part of the song makes it pulse. Auto works it out for each song, and it's usually right.")
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            audioAccessNote
        }
    }

    private var visualizer: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                setting("Style", "Halo puts rings around the album art that move with the music. Bars is a simpler option that sits under the player.") {
                    Segmented(value: $bars, options: [(.off, "Off"), (.halo, "Halo"), (.underControls, "Bars")])
                }
                if bars == .halo {
                    divider
                    setting("Intensity", "How big the rings get. Leave it on Auto and it'll adjust for each song.") {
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
            if bars == .halo {
                card {
                    BandSliders(title: "Halo follows", prefix: "halo")
                    note("Pick which sounds move the rings. Auto chooses for you based on the song.")
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if !audioGranted && player.isPlaying {
                // Music is playing but no sound has reached the app: audio permission is probably off.
                card {
                    VStack(alignment: .leading, spacing: 6) {
                        note("Visuals not moving? The app needs permission to hear your music app. It only listens to that one app and doesn't record anything. Turn it on in System Settings → Privacy & Security → Screen & System Audio Recording → System Audio Recording Only.")
                        Button("Open Settings") { Permissions.open("Privacy_ScreenCapture") }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            audioAccessNote
        }
    }

    @ViewBuilder private var audioAccessNote: some View {
        if (bgStyle == .pulse || bars != .off) && !BeatMeter.granted {
            note(state.onLockScreen ? "This needs audio access. Unlock your Mac and allow it when macOS asks."
                 : "macOS is about to ask for audio access. Click Allow and the visuals will start moving.")
        }
    }

    private var lyricsPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                setting("Show lyrics", "Shows the lyrics in the full-screen view and fills them in as they're sung.") {
                    Segmented(value: $lyricsEnabled, options: [(false, "Off"), (true, "On")])
                }
            }
            if !lyricsEnabled {
                note("To find lyrics, the app sends the song's title, artist, album and length to LRCLIB, a free lyrics site run by the community. Nothing is sent while this is off.")
            } else {
                if lyrics.timedByYou || lyrics.status == .plain {
                    card {
                        setting("Timing", lyrics.timedByYou
                                ? "You timed this song yourself, so it follows along now."
                                : "This song's lyrics aren't timed, so they won't follow along. You can time them yourself in one listen, and share it so everyone gets it.") {
                            Button(lyrics.timedByYou ? "Redo…" : "Sync lyrics…") {
                                NotificationCenter.default.post(name: .hideSettingsDropdown, object: nil)
                                LyricSyncWindow.shared.show()
                            }
                            .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(colors.onAccent)
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(Capsule().fill(colors.accent))
                            .disabled(state.onLockScreen)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                card {
                    setting("Reminders", "When a song's lyrics aren't timed, a small note pops up asking if you'd like to time them for everyone.") {
                        Segmented(value: $syncReminders, options: [(false, "Off"), (true, "On")])
                    }
                }
                card {
                    setting("Size", "Make them bigger if you're watching from across the room.") {
                        Segmented(value: $lyricsSize, options: [(.small, "Small"), (.medium, "Medium"), (.large, "Large")])
                    }
                    divider
                    setting("Fill speed", "How fast each line fills in. If it's running ahead of the singer, try Relaxed.") {
                        Segmented(value: $fill, options: [(.relaxed, "Relaxed"), (.normal, "Normal"), (.quick, "Quick")])
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                card {
                    setting("Translate", "If a song isn't in your language, a translation shows up under each line.") {
                        Segmented(value: $translate, options: [(false, "Off"), (true, "On")])
                    }
                    if translate {
                        translateNote
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                note("Lyrics are from LRCLIB (lrclib.net) and belong to their owners.")
            }
        }
    }

    private var lockScreen: some View {
        VStack(alignment: .leading, spacing: 12) {
            if overlayDisabled { offNote("The lock screen is turned off at the moment.", turnOn: { overlayDisabled = false }) }
            card {
                setting("Opens as", "Widget is small and stays out of the way. Full screen shows the artwork, clock and lyrics.") {
                    Segmented(value: $lockOpens, options: [(.widget, "Widget"), (.fullScreen, "Full screen")])
                }
                divider
                setting("Position", "Move the widget up or down so it doesn't cover anything on your wallpaper.") {
                    Segmented(value: $position, options: [(.higher, "Higher"), (.middle, "Middle"), (.lower, "Lower")])
                }
                divider
                setting("Size", "Make the widget smaller or bigger.") {
                    Segmented(value: $size, options: [(.small, "Small"), (.medium, "Medium"), (.large, "Large")])
                }
            }
            .opacity(overlayDisabled ? 0.45 : 1)
            .disabled(overlayDisabled)
        }
    }

    private var wallpaper: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !desktopMode { offNote("The desktop wallpaper is turned off at the moment.", turnOn: { desktopMode = true }) }
            card {
                setting("Shows", "Choose what shows up on the wallpaper. Turn things off if it feels too busy.") {
                    ToggleChips(items: lyricsEnabled
                                ? [("wpArt", "Art"), ("wpLyrics", "Lyrics"), ("wpClock", "Clock"), ("wpVisualizer", "Visuals")]
                                : [("wpArt", "Art"), ("wpClock", "Clock"), ("wpVisualizer", "Visuals")])
                }
                divider
                // Only does anything when System Settings → Appearance → icons are "Tinted".
                setting("Icon tint", "If you use tinted icons (System Settings → Appearance), they'll change to match the album while the wallpaper is on, then go back afterwards. If you change the tint yourself, the app won't touch it.") {
                    Segmented(value: $iconTint, options: [(false, "Off"), (true, "Album colour")])
                }
            }
            .opacity(desktopMode ? 1 : 0.45)
            .disabled(!desktopMode)
        }
    }

    private var power: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                setting("Battery saver", saverNote) {
                    Segmented(value: $saver, options: [(.off, "Off"), (.auto, "Auto"), (.on, "On")])
                }
            }
        }
    }

    /// Under Lyrics → Translate: what it does, or which of this song's languages aren't translated.
    @ViewBuilder private var translateNote: some View {
        let language = Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "en") ?? "your language"
        if lyrics.translationNotes.isEmpty {
            note("Translates into \(language), and works with songs that switch languages too. It's done on your Mac, so the lyrics don't get sent anywhere.")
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
        let now: String
        switch state.power {
        case .full: now = ""
        case .reduced: now = " At the moment it's running lighter."
        case .minimal: now = " Low Power Mode is on, so animations are paused."
        }
        switch saver {
        case .off: return "Runs at full speed all the time.\(now)"
        case .auto: return "On battery, it turns off the halo and beat pulse and slows everything else down to save power. In Low Power Mode the animations stop.\(now)"
        case .on: return "Always runs lighter: no halo or beat pulse, and a lower frame rate. In Low Power Mode the animations stop.\(now)"
        }
    }

    /// Permission health check: most "it doesn't work" reports are a permission that's off.
    private var permissions: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                permRow("Spotify", perms.spotify, detail: "Lets the app see what's playing and control it.", section: "Privacy_Automation")
                divider
                permRow("Music", perms.music, detail: "The same, but for Apple Music.", section: "Privacy_Automation")
                divider
                HStack(alignment: .top, spacing: 10) {
                    dot(audioGranted ? .green : .gray).padding(.top, 4)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Audio").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white.opacity(0.92))
                            Spacer()
                            Text(audioGranted ? "Working" : "Not confirmed yet")
                                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                            if !audioGranted { fixButton("Privacy_ScreenCapture") }
                        }
                        note(audioGranted ? "Used for the visuals. It only listens to your music app and never records anything."
                             : "This turns green once a song plays and the app can hear it. If the visuals stay still, turn the app on in Privacy & Security → Screen & System Audio Recording → System Audio Recording Only.")
                    }
                }
            }
        }
    }

    private func permRow(_ app: String, _ st: AutomationState, detail: String, section: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            dot(st == .allowed ? .green : st == .denied ? .red : .gray).padding(.top, 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(app).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white.opacity(0.92))
                    Spacer()
                    Text(st.label).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    if st == .denied { fixButton(section) }
                }
                note(detail)
            }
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
            .font(.system(size: 10.5)).foregroundStyle(colors.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// On a page whose feature is switched off: say so, with a button to turn it on.
    private func offNote(_ text: String, turnOn: @escaping () -> Void) -> some View {
        HStack {
            Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.75))
            Spacer()
            Button("Turn On") { withAnimation(morph) { turnOn() } }
                .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(.white.opacity(0.2)))
        }
    }

    // MARK: Building blocks

    /// A group of settings on a soft card.
    private func card<C: View>(@ViewBuilder _ rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { rows() }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(colors.card))
            .overlay {
                if let border = colors.cardBorder {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(border, lineWidth: 0.75)
                }
            }
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
    }

    /// One setting: its name and control on a line, a short description underneath.
    private func setting<C: View>(_ label: String, _ detail: String, @ViewBuilder _ control: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 12) {
                Text(label)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize()
                Spacer(minLength: 8)
                control()
                    .frame(maxWidth: 210)
            }
            note(detail)
        }
    }
}

/// One page in the settings sidebar.
private struct SidebarItem: View {
    let page: SettingsPage
    let selected: Bool
    let warning: Bool
    let colors: ThemeColors
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        // Neon rings: coloured icon tiles, a soft highlight. Other themes: the accent fills the row.
        let filled = selected && colors.themed && !colors.tiles
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: page.icon)
                    .font(.system(size: colors.tiles ? 10.5 : 12, weight: .semibold))
                    .foregroundStyle(colors.tiles ? .white : filled ? colors.onAccent : .white.opacity(selected ? 1 : 0.72))
                    .frame(width: 18, height: 18)
                    .background {
                        if colors.tiles {
                            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(ThemeColors.tile(page))
                        }
                    }
                Text(page.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(filled ? colors.onAccent : .white.opacity(selected ? 1 : 0.72))
                Spacer(minLength: 0)
                if warning { Circle().fill(.orange).frame(width: 6, height: 6) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(filled ? colors.accent : .white.opacity(selected ? 0.16 : hover ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(amount: 0.97))
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

/// A theme to pick on the Customise page: a little preview of its colours and its name.
private struct ThemeTile: View {
    let theme: AppTheme
    let selected: Bool
    let palette: [PaletteColor]
    let action: () -> Void

    var body: some View {
        let c = theme.colors(palette: palette)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                // Mini panel: sidebar strip, a card, the accent as a chosen pill.
                HStack(spacing: 0) {
                    Rectangle().fill(c.sidebar ?? .white.opacity(0.04)).frame(width: 22)
                        .overlay(alignment: .top) {
                            VStack(spacing: 3) {
                                ForEach(0..<3, id: \.self) { i in
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(c.tiles ? ThemeColors.tile([SettingsPage.general, .appearance, .visualizer][i])
                                              : i == 0 ? c.accent : .white.opacity(0.25))
                                        .frame(width: 12, height: 5)
                                }
                            }
                            .padding(.top, 6)
                        }
                    VStack(alignment: .leading, spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.85)).frame(width: 30, height: 5)
                        RoundedRectangle(cornerRadius: 5)
                            .fill(c.card)
                            .frame(height: 20)
                            .overlay(alignment: .trailing) {
                                Capsule().fill(c.accent).frame(width: 22, height: 9).padding(.trailing, 5)
                            }
                    }
                    .padding(6)
                }
                .frame(height: 44)
                .background(c.wash ?? .white.opacity(0.08))
                .clipShape(.rect(cornerRadius: 8))
                Text(theme.title)
                    .font(.system(size: 11.5, weight: .semibold, design: c.serif ? .serif : .default))
                    .foregroundStyle(.white.opacity(selected ? 1 : 0.8))
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(selected ? 0.12 : 0.03)))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(selected ? (c.themed ? c.accent : .white.opacity(0.6)) : .white.opacity(0.08), lineWidth: selected ? 1.5 : 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(amount: 0.96))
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
    @Environment(\.themeColors) private var colors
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
                .foregroundStyle(on ? colors.onAccent : .white.opacity(offText))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(Capsule().fill(on ? colors.accent : .white.opacity(offFill)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale(amount: press))
    }
}

/// Small icon + label toggle (the Auto and Sync buttons).
struct ChipButton: View {
    @Environment(\.themeColors) private var colors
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
            .foregroundStyle(on ? colors.onAccent : .white.opacity(0.7))
            .padding(.horizontal, padding.h)
            .padding(.vertical, padding.v)
            .background(Capsule().fill(on ? colors.accent : .white.opacity(0.08)))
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
                Text("Turn at least one of these up, or nothing will move.")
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
