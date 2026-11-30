import SwiftUI

struct LyricsView: View {
    @EnvironmentObject var lyrics: LyricsModel
    @EnvironmentObject var player: Player
    let fontSize: CGFloat

    @Local private var userScrolling = false
    @Local private var resume: DispatchWorkItem?
    /// Where the current line sits in the list.
    private static let focus = UnitPoint(x: 0, y: 0.38)

    var body: some View {
        ZStack {
            switch lyrics.status {
            case .synced, .plain:
                list
                    .transition(.opacity)
            case .loading:
                message("Loading lyrics…")
            case .missing, .idle:
                message("No lyrics for this song")
            }
        }
        .animation(.easeInOut(duration: 0.4), value: lyrics.status)
    }

    private func message(_ s: String) -> some View {
        Text(s)
            .font(.system(size: fontSize * 0.8, weight: .bold))
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, 12)
            .transition(.opacity)
    }

    private var list: some View {
        let synced = lyrics.status == .synced
        return GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: fontSize * 0.55) {
                        Color.clear.frame(height: g.size.height * 0.35)
                        ForEach(lyrics.lines) { line in
                            LyricRow(line: line,
                                     translation: lyrics.translations[line.id],
                                     end: line.id + 1 < lyrics.lines.count ? lyrics.lines[line.id + 1].time : line.time + 6,
                                     distance: synced ? line.id - lyrics.current : 99,
                                     synced: synced,
                                     userScrolling: userScrolling,
                                     fontSize: fontSize)
                                .id(line.id)
                                .onTapGesture {
                                    guard synced else { return }
                                    player.seek(to: line.time)
                                    userScrolling = false
                                    withAnimation(.spring(response: 0.7, dampingFraction: 0.86)) {
                                        proxy.scrollTo(line.id, anchor: Self.focus)
                                    }
                                }
                        }
                        Color.clear.frame(height: g.size.height * 0.6)
                    }
                    .padding(.trailing, 24)
                }
                .scrollIndicators(.hidden)
                .mask(LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.12),
                    .init(color: .black, location: 0.8),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom))
                .onAppear {
                    if lyrics.current >= 0 { proxy.scrollTo(lyrics.current, anchor: Self.focus) }
                }
                .onChange(of: lyrics.current) { _, new in
                    guard !userScrolling, new >= 0 else { return }
                    withAnimation(Dbg.noScrollAnim ? nil : .spring(response: 0.6, dampingFraction: 1)) {
                        proxy.scrollTo(new, anchor: Self.focus)
                    }
                }
                .onChange(of: lyrics.lines) { _, lines in
                    if let first = lines.first { proxy.scrollTo(first.id, anchor: .top) }
                }
                .onScrollPhaseChange { _, phase in
                    switch phase {
                    case .interacting, .tracking, .decelerating:
                        resume?.cancel()
                        if !userScrolling { withAnimation(.easeOut(duration: 0.3)) { userScrolling = true } }
                    case .idle where userScrolling:
                        resume?.cancel()
                        let work = DispatchWorkItem {
                            withAnimation(.easeInOut(duration: 0.4)) { userScrolling = false }
                            if lyrics.current >= 0 {
                                withAnimation(.spring(response: 0.9, dampingFraction: 0.9)) {
                                    proxy.scrollTo(lyrics.current, anchor: Self.focus)
                                }
                            }
                        }
                        resume = work
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
                    default:
                        break
                    }
                }
            }
        }
    }
}

struct LyricRow: View {
    let line: LyricLine
    /// Settings → Lyrics → Translate: shown smaller, under the line.
    var translation: String? = nil
    /// When the next line starts.
    let end: Double
    let distance: Int
    let synced: Bool
    let userScrolling: Bool
    let fontSize: CGFloat
    @Local private var hover = false

    var body: some View {
        let active = synced && distance == 0
        let d = Double(abs(distance))
        let opacity: Double = !synced ? 0.85 : active ? 1 : userScrolling ? 0.55 : max(0.16, 0.42 - d * 0.05)
        let blur: Double = (!synced || active || userScrolling || hover) ? 0 : min(d * 0.8, 3.5)

        Group {
            if line.text.isEmpty {
                InstrumentalDots(active: active, size: fontSize)
            } else {
                VStack(alignment: .leading, spacing: fontSize * 0.18) {
                    Group {
                        if active { KaraokeText(text: line.text, start: line.time, end: end) } else { Text(line.text) }
                    }
                    .font(.system(size: fontSize, weight: .bold))
                    if let translation {
                        Text(translation)
                            .font(.system(size: fontSize * 0.6, weight: .semibold))
                            .opacity(0.62)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(.white)
        .opacity(hover && synced && !active ? max(opacity, 0.7) : opacity)
        .blur(radius: Dbg.noBlur ? 0 : blur)
        .blendMode(active || Dbg.noBlend ? .normal : .plusLighter)
        .scaleEffect(active ? 1 : 0.95, anchor: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(.white.opacity(hover && synced ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(Dbg.noRowAnim ? nil : .spring(response: 0.45, dampingFraction: 0.9)
            .delay(distance > 0 ? Double(min(distance, 4)) * 0.03 : 0), value: distance)
        .animation(.easeOut(duration: 0.2), value: hover)
        .animation(.easeInOut(duration: 0.4), value: userScrolling)
    }
}

/// Pulsing "• • •" for instrumental gaps.
struct InstrumentalDots: View {
    let active: Bool
    let size: CGFloat
    var body: some View {
        TimelineView(.animation(minimumInterval: RecordMode.on ? 1.0 / 60 : 1.0 / 30, paused: !active)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: size * 0.28) {
                ForEach(0..<3) { i in
                    let wave = sin(t * 3.2 - Double(i) * 0.9)
                    Circle()
                        .frame(width: size * 0.3, height: size * 0.3)
                        .scaleEffect(active ? 0.85 + 0.2 * wave : 0.8)
                        .opacity(active ? 0.65 + 0.35 * wave : 0.6)
                }
            }
            .frame(height: size * 1.1)
        }
    }
}

/// The line in focus lights up letter by letter as it's sung.
/// LRCLIB only times whole lines, so the fill spans the line's whole time on screen.
struct KaraokeText: View {
    let text: String
    let start: Double
    let end: Double
    @EnvironmentObject var player: Player
    @EnvironmentObject var state: AppState
    @AppStorage("fillSpeed") private var speed: FillSpeed = .normal

    /// A 20 fps timer (10 on battery) redrawing just this line. Measured cheaper (about 9 vs 33
    /// points of a core) than one SwiftUI animation per line, which redraws at the display's full rate.
    var body: some View {
        if state.minimal || Dbg.noFill {
            Text(text)                                   // Low Power Mode: whole line lit, no per-frame fill
        } else {
            TimelineView(.animation(minimumInterval: RecordMode.on ? 1.0 / 60 : state.reduced ? 1.0 / 10 : 1.0 / 20, paused: state.displayAsleep)) { _ in
                Text(text).textRenderer(LetterFill(progress: progress))
            }
        }
    }

    /// 0 when the line appears, 1 a little before the next line takes over (how much
    /// before is the "Lyric fill speed" setting). Same 0.25 s lead as the line switch.
    private var progress: Double {
        let sung = max(end - start, 0.3) * speed.fraction
        return min(max((player.position + 0.25 - start) / sung, 0), 1)
    }
}

/// Draws the line's glyphs left to right at 38% → 100% white with a soft ~3-glyph edge.
/// The text is laid out once; each frame only redraws glyphs at new opacities, instead of
/// rebuilding a styled string (which re-laid-out the line 20 times a second).
private struct LetterFill: TextRenderer {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var count = 0
        for line in layout { for run in line { count += run.count } }
        let soft = 3.0
        let head = progress * (Double(count) + soft)
        var i = 0
        for line in layout {
            for run in line {
                for glyph in run {
                    let on = min(max((head - Double(i)) / soft, 0), 1)
                    var c = ctx
                    c.opacity = 0.38 + 0.62 * on
                    c.draw(glyph)
                    i += 1
                }
            }
        }
    }
}

/// Test-only switches (launch options like -debugNoBlur YES) for measuring each effect's cost.
enum Dbg {
    static let noBlur = devSwitch("debugNoBlur")
    static let noBlend = devSwitch("debugNoBlend")
    static let noScrollAnim = devSwitch("debugNoScrollAnim")
    static let noRowAnim = devSwitch("debugNoRowAnim")
    static let noFill = devSwitch("debugNoFill")
}
