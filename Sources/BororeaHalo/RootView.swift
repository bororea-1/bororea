import SwiftUI

enum BackgroundStyle: String { case flowing, artwork, pulse }

/// Where the artwork and glass panel sit for each mode. Every change animates as one morph.
/// Rects are at base size with the right centre; `scale` is applied with scaleEffect.
struct Layout {
    var art: CGRect
    var panel: CGRect
    var artRadius: CGFloat
    var lyrics: CGRect
    var scale: CGFloat = 1
    /// Clickable area of the widget, after scaling.
    var hitRect: CGRect { panel.insetBy(dx: -panel.width * (scale - 1) / 2, dy: -panel.height * (scale - 1) / 2) }

    /// `leftInset`: width taken by the open settings panel. The full-screen layout is laid out
    /// in the space to its right, with the same proportions, so nothing sits under the panel.
    init(size: CGSize, expanded: Bool, lyricsOn: Bool, position: WidgetPosition, widgetSize: WidgetSize,
         leftInset: CGFloat = 0) {
        let w = size.width, h = size.height
        let x0 = leftInset, rw = w - leftInset        // the region we lay out in
        if !expanded {
            let pw: CGFloat = 360, ph: CGFloat = 142, s = widgetSize.scale
            let c = CGPoint(x: w / 2, y: h * position.y)
            panel = CGRect(x: c.x - pw / 2, y: c.y - ph / 2, width: pw, height: ph)
            // artwork sits in the panel's top-left; keep it there when scaled
            let off = CGPoint(x: -pw / 2 + 18 + 25, y: -ph / 2 + 16 + 25)
            art = CGRect(x: c.x + off.x * s - 25, y: c.y + off.y * s - 25, width: 50, height: 50)
            artRadius = 10
            scale = s
        } else {
            let s = lyricsOn ? min(rw * 0.27, h * 0.42) : min(rw * 0.36, h * 0.44)
            let cx = x0 + (lyricsOn ? rw * 0.26 : rw / 2)
            art = CGRect(x: cx - s / 2, y: h * 0.31, width: s, height: s)
            let pw: CGFloat = 300, ph: CGFloat = 128
            panel = CGRect(x: cx - pw / 2, y: art.maxY + h * 0.04, width: pw, height: ph)
            artRadius = 18
        }
        lyrics = CGRect(x: x0 + rw * 0.5, y: h * 0.29, width: rw * 0.43, height: h * 0.68)
    }
}

struct RootView: View {
    /// Which window this is in; it only draws while that presentation is showing.
    var role: Presentation = .lock
    @EnvironmentObject var state: AppState
    @EnvironmentObject var player: Player
    @AppStorage("widgetPosition") private var position: WidgetPosition = .middle
    @AppStorage("widgetSize") private var widgetSize: WidgetSize = .medium
    @AppStorage("lyricsSize") private var lyricsSize: LyricsSize = .medium
    @AppStorage("audioBars") private var bars: BarsPlacement = .halo
    // What the desktop wallpaper shows (settings → Wallpaper).
    @AppStorage("wpArt") private var wpArt = true
    @AppStorage("wpLyrics") private var wpLyrics = true
    @AppStorage("wpClock") private var wpClock = true
    @AppStorage("wpVisualizer") private var wpVisualizer = true
    @AppStorage("lyricsEnabled") private var lyricsEnabledSetting = false
    private var lyricsEnabled: Bool { lyricsEnabledSetting || LaunchOptions.demo }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            // Open settings panel = buttons' left padding + panel + a gap.
            let settingsInset: CGFloat = state.expanded && state.showSettings ? 28 + SettingsPanel.width + 36 : 0
            let desk = role == .desktop
            let showArt = !desk || wpArt, showClock = !desk || wpClock
            let showVisualizer = !desk || wpVisualizer
            let lyricsOn = lyricsEnabled && state.showLyrics && (!desk || wpLyrics)
            let L = Layout(size: size, expanded: state.expanded, lyricsOn: lyricsOn,
                           position: position, widgetSize: widgetSize, leftInset: settingsInset)
            let visible = state.active && state.presentation == role && (player.track != nil || state.expanded)

            ZStack(alignment: .topLeading) {
                if visible && state.expanded {
                    if bars == .halo && showVisualizer && !state.minimal {     // Low Power Mode: no halo
                        // behind the clock, art and lyrics
                        HaloVisualizer(artSide: L.art.width)
                            .frame(width: L.art.width * 3.2, height: L.art.width * 3.2)
                            .position(x: L.art.midX, y: L.art.midY)
                            .transition(.opacity.combined(with: .scale(scale: 0.7)))
                    }
                    if showClock {
                        ClockView(height: size.height)
                            .frame(width: size.width)
                            .padding(.top, size.height * 0.07)
                            .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
                    }
                    if lyricsOn {
                        LyricsView(fontSize: min(max(size.height * 0.036, 24), 46) * lyricsSize.factor)
                            .frame(width: L.lyrics.width, height: L.lyrics.height)
                            .position(x: L.lyrics.midX, y: L.lyrics.midY)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .offset(x: 80)).combined(with: .scale(scale: 0.96, anchor: .leading)),
                                removal: .opacity.combined(with: .offset(x: 40))))
                    }
                }

                if visible {
                    if !desk {   // no media widget on the wallpaper
                        ControlsPanel()
                            .frame(width: L.panel.width, height: L.panel.height)
                            .scaleEffect(L.scale)
                            .position(x: L.panel.midX, y: L.panel.midY)
                            .opacity(state.expanded && !state.uiVisible ? 0 : 1)
                            .transition(.opacity.combined(with: .scale(scale: 0.85)))
                    }

                    if state.expanded && bars == .underControls && showVisualizer && !state.minimal {
                        AudioBars()
                            .frame(width: L.panel.width - 36, height: 30)
                            .position(x: L.panel.midX, y: L.panel.maxY + 30)
                            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
                    }

                    if showArt {
                        ArtworkView(radius: L.artRadius)
                            .frame(width: L.art.width, height: L.art.height)
                            .scaleEffect(L.scale * (state.expanded && !player.isPlaying ? 0.9 : 1))
                            .modifier(BeatBump(amount: state.expanded ? 0.035 : 0))
                            .position(x: L.art.midX, y: L.art.midY)
                            .onTapGesture { if !state.expanded { withAnimation(morph) { state.expanded = true } } }
                            .transition(.opacity.combined(with: .scale(scale: 0.85)))
                    }
                }

                if visible && state.expanded && role == .lock {   // wallpaper: settings are in the menu bar
                    TopLeftButtons()
                        .padding(.leading, 28)
                        .padding(.top, 30)
                        .opacity(state.uiVisible ? 1 : 0)
                        .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .topLeading)))
                }
            }
            .frame(width: size.width, height: size.height)
            .animation(morph, value: state.showLyrics)
            .animation(morph, value: position)
            .animation(morph, value: widgetSize)
            .animation(morph, value: lyricsSize)
            .animation(morph, value: bars)
            .animation(morph, value: wpArt)
            .animation(morph, value: wpLyrics)
            .animation(morph, value: wpClock)
            .animation(morph, value: wpVisualizer)
            .animation(.easeInOut(duration: 0.6), value: state.power)
            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: player.isPlaying)
            .onChange(of: L.hitRect, initial: true) { _, r in state.widgetRects[role] = desk ? .zero : r }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Clock

struct ClockView: View {
    let height: CGFloat
    var body: some View {
        TimelineView(.everyMinute) { ctx in                // it doesn't show seconds
            // Recording demo footage: a fixed time, so a looping video doesn't jump at the seam.
            let date = RecordMode.on ? RecordMode.clock : ctx.date
            VStack(spacing: -height * 0.015) {
                Text(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(.system(size: height * 0.027, weight: .semibold))
                Text(date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()))
                    .font(.system(size: height * 0.15, weight: .semibold))
                    .contentTransition(.numericText())
                    .animation(.spring(response: 0.5, dampingFraction: 0.8), value: date.formatted(.dateTime.minute()))
            }
            .foregroundStyle(.white.opacity(0.62))
            .blendMode(.plusLighter)
        }
    }
}

// MARK: - Artwork

struct ArtworkView: View {
    @EnvironmentObject var player: Player
    let radius: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.white.opacity(0.08))
            Image(systemName: "music.note").font(.system(size: 28, weight: .medium)).foregroundStyle(.white.opacity(0.4))
            if let img = player.artwork {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .id(player.track?.artworkURL)
                    .transition(.opacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: radius * 1.6, y: radius * 0.7)
        .contentShape(Rectangle())
    }
}

// MARK: - Top-left glass buttons + settings

/// Lock screen buttons: close (back to the widget), lyrics, settings.
struct TopLeftButtons: View {
    @EnvironmentObject var state: AppState
    @AppStorage("lyricsEnabled") private var lyricsEnabled = false
    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                GlassCircleButton(icon: "xmark") {
                    withAnimation(morph) {
                        state.showSettings = false
                        state.showLyrics = false
                        state.expanded = false
                    }
                }
                HStack(spacing: 12) {
                    if lyricsEnabled || LaunchOptions.demo {   // Settings → Lyrics → Show
                        GlassCircleButton(icon: state.showLyrics ? "quote.bubble.fill" : "quote.bubble", highlighted: state.showLyrics) {
                            withAnimation(morph) { state.showLyrics.toggle() }
                        }
                    }
                    GlassCircleButton(icon: "slider.horizontal.3", highlighted: state.showSettings) {
                        withAnimation(morph) { state.showSettings.toggle() }
                    }
                }
                if state.showSettings {
                    SettingsPanel()
                        .transition(.scale(scale: 0.5, anchor: .topLeading).combined(with: .opacity))
                }
            }
        }
    }
}

struct GlassCircleButton: View {
    let icon: String
    var highlighted = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .contentShape(Circle())
        }
        .buttonStyle(PressScale())
        .appGlass(.circle, interactive: true, highlighted: highlighted)
    }
}

struct PressScale: ButtonStyle {
    var amount: CGFloat = 0.82
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? amount : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
