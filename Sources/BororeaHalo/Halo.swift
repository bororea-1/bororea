import SwiftUI
import QuartzCore

/// Wavy rings that grow out from behind the album art, shaped by the music's bass / mids /
/// treble (mix from settings); low end of each range at the top, mirrored.
struct HaloVisualizer: View {
    let artSide: CGFloat
    @EnvironmentObject var state: AppState
    @EnvironmentObject var player: Player
    @AppStorage("haloIntensity") private var intensity: Double = 1
    @AppStorage("haloAuto") private var auto = true

    var body: some View {
        HaloRepresentable(artSide: artSide, colors: player.palette.map(\.haloColor),
                          intensity: CGFloat(intensity), auto: auto, track: player.track?.id ?? "",
                          paused: state.displayAsleep, reduced: state.reduced)
            .modifier(UsesAudioTap(id: "visualizer"))
    }
}

private struct HaloRepresentable: NSViewRepresentable {
    let artSide: CGFloat
    let colors: [NSColor]
    let intensity: CGFloat
    let auto: Bool
    let track: String
    let paused: Bool
    let reduced: Bool
    func makeNSView(context: Context) -> HaloView { HaloView() }
    func updateNSView(_ v: HaloView, context: Context) {
        v.artSide = artSide
        v.intensity = intensity
        v.auto = auto
        v.track = track
        v.colors = colors
        v.paused = paused
        v.reduced = reduced
    }
}

/// All drawing is Core Animation: one shape layer holds every ring (used as a mask over a
/// colour-wheel gradient), plus a soft glow. The rings are rebuilt 60 times a second on their
/// own thread, so busy moments on the main thread (like the lyrics scrolling) can't stall them.
final class HaloView: NSView {
    var artSide: CGFloat = 300 { didSet { syncGeometry() } }
    var intensity: CGFloat = 1 { didSet { syncGeometry() } }
    var auto = true { didSet { if auto != oldValue { syncGeometry() } } }
    var track = "" { didSet { if track != oldValue { syncGeometry() } } }
    var colors: [NSColor] = [] { didSet { if colors != oldValue { recolor() } } }
    var paused = false { didSet { if paused != oldValue { updateTimer(); updateSpin() } } }
    /// Battery saver: 30 fps, every other ring, no soft glow (its blur is the costliest part).
    var reduced = false {
        didSet {
            guard reduced != oldValue else { return }
            syncGeometry()
            glow.shadowOpacity = reduced ? 0 : 1
            clock?.cancel(); clock = nil
            updateTimer()
        }
    }

    private let spin = CALayer()            // slow rotation of the whole halo
    private let glow = CAShapeLayer()       // soft haze behind the rings
    private let gradient = CAGradientLayer()
    private let rings = CAShapeLayer()
    // Render thread: a 60 Hz timer on its own high-priority queue.
    private let renderQueue = DispatchQueue(label: "com.bororea.halo.halo.render", qos: .userInteractive)
    private var clock: DispatchSourceTimer?
    private var lastStep: UInt64 = 0
    // Geometry copied from the main thread for the render thread to read.
    private let geoLock = NSLock()
    private var geo = (center: CGPoint.zero, artSide: CGFloat(300), intensity: CGFloat(1),
                       auto: true, track: "", reduced: false)
    // Auto intensity (render thread only): learns each song's typical peak.
    private var autoPeak: CGFloat = 0.5
    private var autoIntensity: CGFloat = 1
    private var autoTrack = ""
    private var sinceTrackChange: Double = 99
    private var sincePublish: Double = 0
    private static let logTicks = devFlag("--log-halo")
    private static var tickCount = 0
    private var disp = [CGFloat](repeating: 0, count: HaloView.points)
    // Reused every frame (render thread only), so drawing doesn't allocate.
    private var raw = [CGFloat](repeating: 0, count: HaloView.points)
    private var pts = [CGPoint](repeating: .zero, count: HaloView.points)
    private var lastFrameQuiet = false
    private var lastCenter = CGPoint(x: -1, y: -1)
    private var lastArtSide: CGFloat = -1

    /// Unit direction for every point of every ring (each ring is twisted slightly for the
    /// ribbon look). Worked out once instead of 3,072 sin/cos calls per frame.
    private static let dirs: [CGPoint] = (0..<ringCount).flatMap { k in
        (0..<points).map { i in
            let ang = CGFloat(i) / CGFloat(points) * 2 * .pi + CGFloat(k) * 0.018 - .pi / 2
            return CGPoint(x: cos(ang), y: sin(ang))
        }
    }

    private static let points = 96          // around the circle (mirrored); more points = narrower spikes
    private static let ringCount = 16

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.addSublayer(spin)
        spin.addSublayer(glow)
        spin.addSublayer(gradient)

        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.mask = rings
        rings.fillColor = nil
        rings.strokeColor = NSColor.white.cgColor
        rings.lineWidth = 1.1
        rings.lineJoin = .round

        glow.shadowOffset = .zero
        glow.shadowRadius = 50
        glow.shadowOpacity = 1
        glow.opacity = 0.35
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in [spin, glow, gradient, rings] as [CALayer] { l.frame = bounds }
        CATransaction.commit()
        syncGeometry()
        updateSpin()
    }

    private func syncGeometry() {
        geoLock.lock()
        geo = (CGPoint(x: bounds.midX, y: bounds.midY), artSide, intensity, auto, track, reduced)
        geoLock.unlock()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTimer()
        updateSpin()
    }

    private func recolor() {
        guard !colors.isEmpty else { return }
        CATransaction.begin(); CATransaction.setAnimationDuration(1.2)
        gradient.colors = (colors + [colors[0]]).map(\.cgColor)
        glow.fillColor = colors[0].withAlphaComponent(0.6).cgColor
        glow.shadowColor = colors[min(1, colors.count - 1)].cgColor
        CATransaction.commit()
    }

    private func updateSpin() {
        if paused || window == nil { spin.removeAnimation(forKey: "spin"); return }
        guard spin.animation(forKey: "spin") == nil else { return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = 0; a.toValue = 2 * Double.pi
        a.duration = 90
        a.repeatCount = .infinity
        spin.add(a, forKey: "spin")
    }

    /// Runs the render thread's 60 fps clock while the halo is on screen.
    private func updateTimer() {
        let want = window != nil && !paused
        if want, clock == nil {
            let t = DispatchSource.makeTimerSource(queue: renderQueue)
            let frame = reduced ? 33_333_333 : 16_666_667        // 30 or 60 fps
            t.schedule(deadline: .now(), repeating: .nanoseconds(frame), leeway: .microseconds(500))
            t.setEventHandler { [weak self] in self?.renderFrame() }
            t.resume()
            clock = t
        } else if !want, let t = clock {
            t.cancel()
            clock = nil
            renderQueue.async { self.lastStep = 0 }
        }
    }

    /// On the render thread.
    private func renderFrame() {
        let now = DispatchTime.now().uptimeNanoseconds
        let dt = lastStep == 0 ? 1.0 / 60 : min(Double(now - lastStep) / 1e9, 0.1)
        lastStep = now
        tick(dt: dt)
    }

    private func tick(dt: CFTimeInterval) {
        geoLock.lock(); let g = geo; geoLock.unlock()
        if Self.logTicks {   // debug: --log-halo
            Self.tickCount += 1
            if Self.tickCount % 120 == 0 { NSLog("BororeaHalo halo: view \(ObjectIdentifier(self).hashValue % 10000) auto=\(g.auto) \(Self.tickCount) frames, max ripple \(String(format: "%.2f", disp.max() ?? 0)) auto peak \(String(format: "%.2f", autoPeak)) → intensity \(String(format: "%.2f", autoIntensity)) mix B\(Int(BeatMeter.shared.autoMix.bass * 100)) M\(Int(BeatMeter.shared.autoMix.mids * 100)) T\(Int(BeatMeter.shared.autoMix.treble * 100))") }
        }
        let n = Self.points
        // Each range (bass bands 0–8, mids 9–24, treble 25–31) is stretched over half the
        // circle, then blended by the Bass / Mids / Treble sliders and mirrored left/right.
        let mix = BandMix.halo
        let ranges = ((lo: CGFloat(0), hi: CGFloat(8), w: CGFloat(mix.bass)),
                      (lo: CGFloat(9), hi: CGFloat(24), w: CGFloat(mix.mids)),
                      (lo: CGFloat(25), hi: CGFloat(31), w: CGFloat(mix.treble)))
        // Weighted average of the ranges, scaled by the strongest slider: a 100% lead range
        // keeps its full size (Auto), a lone 50% slider gives half, all at 100% = average.
        let norm = max(CGFloat(mix.total), 0.001) / CGFloat(max(mix.bass, mix.mids, mix.treble))
        let halfN = n / 2
        func sample(_ r: (lo: CGFloat, hi: CGFloat, w: CGFloat), _ along: CGFloat) -> CGFloat {
            guard r.w > 0.001 else { return 0 }
            let pos = r.lo + (r.hi - r.lo) * along
            let b0 = Int(pos), b1 = min(b0 + 1, Int(r.hi))
            let t = pos - CGFloat(b0)
            return r.w * (CGFloat(BeatMeter.shared.band(b0)) * (1 - t) + CGFloat(BeatMeter.shared.band(b1)) * t)
        }
        for i in 0..<n {
            let j = i < halfN ? i : (n - 1 - i)
            let along = CGFloat(j) / CGFloat(halfN - 1)
            raw[i] = (sample(ranges.0, along) + sample(ranges.1, along) + sample(ranges.2, along)) / norm
        }
        // Contrast: measure each point against the average this frame, so loud bands
        // become sharp spikes and quiet ones drop back instead of everything bulging.
        let mean = raw.reduce(0, +) / CGFloat(n)
        let floor = mean * 0.6
        var frameMax: CGFloat = 0
        for i in 0..<n {
            let lifted = pow(max(0, raw[i] - floor) / max(1 - floor, 0.001), 1.4)
            raw[i] = lifted.isFinite ? lifted : 0
            frameMax = max(frameMax, raw[i])
        }
        let intensity = g.auto ? autoTune(frameMax: frameMax, track: g.track, dt: dt) : g.intensity
        for i in 0..<n { raw[i] = haloResponse(level: raw[i], intensity: intensity) }
        for i in 0..<n {
            // light neighbour smoothing only, so tips stay pointed
            let s = 0.2 * raw[(i - 1 + n) % n] + 0.6 * raw[i] + 0.2 * raw[(i + 1) % n]
            // time-based easing: very quick rise (~18 ms), quick fall (~70 ms) so hits snap
            let k = CGFloat(1 - exp(-dt / (s > disp[i] ? 0.018 : 0.07)))
            disp[i] += ((s.isFinite ? s : 0) - disp[i]) * k
            if !disp[i].isFinite { disp[i] = 0 }      // never let a bad value hide the rings
        }
        let beat = CGFloat(min(BeatMeter.shared.pulse(mix), 1.4) / 1.4)

        // Silence: once the rings have settled and nothing moved, skip rebuilding identical paths.
        let quiet = beat < 0.005 && (disp.max() ?? 0) < 0.001
        if quiet && lastFrameQuiet && g.center == lastCenter && g.artSide == lastArtSide { return }
        lastFrameQuiet = quiet
        lastCenter = g.center
        lastArtSide = g.artSide

        let c = g.center
        let base = g.artSide * 0.5
        let reach = g.artSide * 0.55 * (1 + 0.35 * beat)
        let all = CGMutablePath()
        let outer = CGMutablePath()
        let step = g.reduced ? 2 : 1                    // battery saver: every other ring
        for k in stride(from: 0, to: Self.ringCount, by: step) {
            let f = 0.2 + 0.8 * CGFloat(k) / CGFloat(Self.ringCount - 1)
            let ring = k * n                          // this ring's row in the direction table
            for i in 0..<n {
                let r = base + CGFloat(k) * 1.6 + disp[i] * reach * f
                pts[i] = CGPoint(x: c.x + Self.dirs[ring + i].x * r, y: c.y + Self.dirs[ring + i].y * r)
            }
            Self.addSmoothClosed(pts, to: all)
            if k + step >= Self.ringCount { Self.addSmoothClosed(pts, to: outer) }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)     // we draw every frame; no tweening needed
        rings.path = all
        glow.path = outer
        glow.shadowPath = outer
        glow.opacity = Float(0.25 + 0.45 * beat)
        rings.opacity = Float(0.7 + 0.3 * beat)
        CATransaction.commit()
    }

    /// Auto mode: picks the intensity so this song's typical peak reaches ~90% of full reach.
    /// Slow (~12 s) so quiet verses still look calmer than a big chorus or drop; learns fast
    /// for the first few seconds of each new track.
    private func autoTune(frameMax: CGFloat, track: String, dt: CFTimeInterval) -> CGFloat {
        if track != autoTrack {
            autoTrack = track
            sinceTrackChange = 0
        }
        sinceTrackChange += dt
        if frameMax > 0.02 {   // ignore silence / pauses
            let tau = sinceTrackChange < 6 ? 1.5 : 12.0
            autoPeak += (frameMax - autoPeak) * CGFloat(1 - exp(-dt / tau))
        }
        let target = Self.intensity(forPeak: autoPeak, reaching: 0.9)
        autoIntensity += (target - autoIntensity) * CGFloat(1 - exp(-dt / 1.5))   // no pumping
        if !autoIntensity.isFinite { autoIntensity = 1 }

        sincePublish += dt
        if sincePublish > 0.25, HaloAutoReadout.watchers > 0 {   // let the settings slider follow along
            sincePublish = 0
            let v = Double(autoIntensity)
            DispatchQueue.main.async { HaloAutoReadout.shared.value = v }
        }
        return autoIntensity
    }

    /// The intensity (0.35…2) at which `haloResponse(peak)` comes out at `goal`. Bisection:
    /// the response only grows with intensity, so 12 halvings pin it down.
    private static func intensity(forPeak peak: CGFloat, reaching goal: CGFloat) -> CGFloat {
        var lo: CGFloat = 0.35, hi: CGFloat = 2
        for _ in 0..<12 {
            let mid = (lo + hi) / 2
            if haloResponse(level: peak, intensity: mid) < goal { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }

    /// Closed Catmull-Rom curve through the points. Low tension keeps the curve close to
    /// straight lines between points, so peaks come out as sharp tips rather than bumps.
    private static let tension: CGFloat = 0.35

    private static func addSmoothClosed(_ p: [CGPoint], to path: CGMutablePath) {
        let n = p.count
        path.move(to: p[0])
        for i in 0..<n {
            let p0 = p[(i - 1 + n) % n], p1 = p[i], p2 = p[(i + 1) % n], p3 = p[(i + 2) % n]
            let k = tension / 6
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) * k, y: p1.y + (p2.y - p0.y) * k)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) * k, y: p2.y - (p3.y - p1.y) * k)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        path.closeSubpath()
    }
}

extension PaletteColor {
    /// Vivid version of the album colour for the halo (like neon on black).
    var haloColor: NSColor { NSColor(hue: h, saturation: max(s, 0.6), brightness: 1, alpha: 1) }
}

/// How strongly one frequency band pushes the halo out.
/// - level: that band's loudness, 0 (silent) … 1 (loudest recently)
/// - intensity: the "Halo intensity" slider, 0.25 (calm) … 2 (wild), 1 = default
/// - returns: how far out to push, where 1 = the normal full reach (more than 1 goes further)
func haloResponse(level: CGFloat, intensity: CGFloat) -> CGFloat {
    let l = min(max(level, 0), 1)
    // Sensitivity: above 1 lifts quiet sounds, below 1 keeps only the loud ones.
    // At exactly 1 this is just `l`, so the default looks the same as before.
    let sensitive = 1 - pow(1 - l, intensity)
    // Reach: Calm 0.55×, default 1×, Wild 1.6× (stays clear of the lyrics).
    let reach = 0.4 + 0.6 * intensity
    return sensitive * reach
}

/// Live auto intensity, so the settings slider can show what Auto picked.
final class HaloAutoReadout: ObservableObject {
    static let shared = HaloAutoReadout()
    /// How many settings views are showing these values; nothing is sent while it's 0.
    static var watchers = 0
    @Published var value: Double = 1
    /// Live Bass / Mids / Treble mix picked by Auto (for the Advanced sliders).
    @Published var mix = BandMix(bass: 0, mids: 1, treble: 0)
}
