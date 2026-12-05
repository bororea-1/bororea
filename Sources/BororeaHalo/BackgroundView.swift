import SwiftUI
import QuartzCore

struct BackgroundView: View {
    let style: BackgroundStyle
    @EnvironmentObject var player: Player
    @EnvironmentObject var state: AppState
    @AppStorage("pulseStrength") private var strength: PulseStrength = .medium

    var body: some View {
        AmbientBackground(style: (style == .pulse && state.reduced) ? .flowing : style, palette: player.palette, artwork: player.blurredArtwork,
                          strength: strength.k, paused: state.displayAsleep || state.minimal,  // Low Power Mode: still frame
                          reduced: state.reduced)
            .ignoresSafeArea()
            .onAppear { updateMeter() }
            .onChange(of: style) { updateMeter() }
            .onChange(of: state.displayAsleep) { updateMeter() }
            .onChange(of: state.power) { updateMeter() }
            .onDisappear { BeatMeter.shared.release("pulse") }
    }

    private func updateMeter() {
        guard style == .pulse, !state.displayAsleep, !state.reduced else { BeatMeter.shared.release("pulse"); return }
        // On the lock screen without permission: do nothing; it's requested after you unlock.
        guard BeatMeter.granted || !state.onLockScreen else { return }
        BeatMeter.shared.acquire("pulse")
        if !BeatMeter.granted {
            // Preview mode: drop back to the widget so macOS's permission prompt isn't hidden behind us.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                withAnimation(morph) { state.showSettings = false; state.showLyrics = false; state.expanded = false }
            }
        }
    }
}

/// Full-screen background, hosted in its own view behind the UI.
struct BackgroundLayer: View {
    var role: Presentation = .lock
    @EnvironmentObject var state: AppState
    @EnvironmentObject var player: Player
    @AppStorage("backgroundStyle") private var bgStyle: BackgroundStyle = .flowing

    var body: some View {
        ZStack {
            if state.active && state.presentation == role && state.expanded {
                BackgroundView(style: bgStyle)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}

// MARK: - Core Animation backgrounds
//
// All the slow ambient motion is handed to Core Animation, which the window server runs
// on its own. the app itself does no per-frame work, apart from a light 30 Hz beat update
// while "Beat pulse" is showing.

struct AmbientBackground: NSViewRepresentable {
    let style: BackgroundStyle
    let palette: [PaletteColor]
    let artwork: NSImage?
    let strength: Double
    let paused: Bool
    let reduced: Bool

    func makeNSView(context: Context) -> AmbientView { AmbientView() }

    func updateNSView(_ v: AmbientView, context: Context) {
        v.strength = strength
        v.palette = palette
        v.artwork = artwork
        v.style = style
        v.paused = paused
        v.reduced = reduced
    }
}

final class AmbientView: NSView {
    var style: BororeaHalo.BackgroundStyle = .flowing { didSet { if style != oldValue { applyStyle(animated: true) } } }
    var palette: [PaletteColor] = Palette.fallback { didSet { if palette != oldValue { updateColors(animated: true) } } }
    var artwork: NSImage? { didSet { if artwork !== oldValue { updateArtwork() } } }
    var strength: Double = 1
    var paused = false { didSet { if paused != oldValue { updatePaused() } } }
    /// Battery saver: the same motion at up to 30 fps instead of the display's full rate.
    var reduced = false {
        didSet {
            guard reduced != oldValue else { return }
            if bounds.width > 0 { buildAnimations() }
            pulseTimer?.invalidate(); pulseTimer = nil
            updatePulseTimer()
        }
    }
    private var frameRate: CAFrameRateRange {
        reduced ? CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30) : .default
    }

    private let blobs = CALayer()          // flowing colour blobs
    private var blobLayers: [CALayer] = []
    private let glow = CALayer()           // beat flash
    private let artLayer = CALayer()       // blurred artwork
    private let artLayer2 = CALayer()
    private let dim = CALayer()
    private var pulseTimer: Timer?
    private var laidOutSize: CGSize = .zero

    // Where each blob wanders (fractions of the screen) and its brightness.
    private static let paths: [[CGPoint]] = [
        [.init(x: 0.25, y: 0.3), .init(x: 0.45, y: 0.15), .init(x: 0.3, y: 0.55), .init(x: 0.15, y: 0.35)],
        [.init(x: 0.75, y: 0.25), .init(x: 0.6, y: 0.45), .init(x: 0.85, y: 0.5), .init(x: 0.7, y: 0.1)],
        [.init(x: 0.5, y: 0.8), .init(x: 0.3, y: 0.7), .init(x: 0.6, y: 0.95), .init(x: 0.45, y: 0.6)],
        [.init(x: 0.85, y: 0.85), .init(x: 0.95, y: 0.6), .init(x: 0.7, y: 0.75), .init(x: 0.9, y: 0.95)],
        [.init(x: 0.1, y: 0.85), .init(x: 0.25, y: 0.95), .init(x: 0.05, y: 0.6), .init(x: 0.2, y: 0.75)],
        [.init(x: 0.5, y: 0.45), .init(x: 0.4, y: 0.55), .init(x: 0.6, y: 0.35), .init(x: 0.55, y: 0.5)]
    ]
    private static let levels: [(index: Int, brightness: Double)] = [(0, 0.62), (1, 0.5), (2, 0.45), (3, 0.5), (1, 0.35), (0, 0.4)]

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let root = CALayer()
        root.backgroundColor = NSColor.black.cgColor
        root.masksToBounds = true
        layer = root

        root.addSublayer(blobs)
        for _ in Self.paths { let b = CALayer(); blobLayers.append(b); blobs.addSublayer(b) }
        for l in [artLayer, artLayer2] {
            l.contentsGravity = .resizeAspectFill
            l.minificationFilter = .linear
            l.magnificationFilter = .linear
            root.addSublayer(l)
        }
        artLayer2.opacity = 0.5
        root.addSublayer(glow)
        dim.backgroundColor = NSColor.black.cgColor
        root.addSublayer(dim)
        glow.opacity = 0
        updateColors(animated: false)
        applyStyle(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        guard bounds.size != laidOutSize, bounds.width > 0 else { return }
        laidOutSize = bounds.size
        buildAnimations()
    }

    // MARK: Setup

    private func buildAnimations() {
        let w = bounds.width, h = bounds.height, big = max(w, h)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dim.frame = bounds
        blobs.frame = bounds
        glow.bounds = CGRect(x: 0, y: 0, width: big * 1.3, height: big * 1.3)
        glow.position = CGPoint(x: w / 2, y: h / 2)

        for (i, b) in blobLayers.enumerated() {
            b.bounds = CGRect(x: 0, y: 0, width: big * 0.95, height: big * 0.95)
            let pts = Self.paths[i].map { NSValue(point: CGPoint(x: $0.x * w, y: (1 - $0.y) * h)) }
            b.position = pts[0].pointValue
            let drift = CAKeyframeAnimation(keyPath: "position")
            drift.values = pts + [pts[0]]
            drift.calculationMode = .cubic
            drift.duration = 26 + Double(i) * 5
            drift.repeatCount = .infinity
            drift.timeOffset = Double(i) * 3
            drift.preferredFrameRateRange = frameRate
            b.add(drift, forKey: "drift")
            let breathe = CABasicAnimation(keyPath: "transform.scale")
            breathe.fromValue = 0.85; breathe.toValue = 1.15
            breathe.duration = 13 + Double(i) * 3
            breathe.autoreverses = true
            breathe.repeatCount = .infinity
            breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            breathe.preferredFrameRateRange = frameRate
            b.add(breathe, forKey: "breathe")
        }

        for (l, scale, from, to) in [(artLayer, 1.5, -14.0, 14.0), (artLayer2, 1.2, -200.0, -160.0)] {
            l.bounds = CGRect(x: 0, y: 0, width: big * scale, height: big * scale)
            l.position = CGPoint(x: w / 2, y: h / 2)
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = from * .pi / 180; turn.toValue = to * .pi / 180
            turn.duration = 24
            turn.autoreverses = true
            turn.repeatCount = .infinity
            turn.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            turn.preferredFrameRateRange = frameRate
            l.add(turn, forKey: "turn")
        }
        CATransaction.commit()
    }

    private func applyStyle(animated: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.7 : 0)
        CATransaction.setDisableActions(!animated)
        let art = style == .artwork
        blobs.opacity = art ? 0 : 1
        artLayer.opacity = art ? 1 : 0
        artLayer2.opacity = art ? 0.5 : 0
        dim.opacity = art ? 0.32 : 0.18
        glow.opacity = 0
        blobs.transform = CATransform3DIdentity
        CATransaction.commit()
        updatePulseTimer()
    }

    private func updateColors(animated: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 1.2 : 0)
        CATransaction.setDisableActions(!animated)
        for (i, b) in blobLayers.enumerated() {
            let (idx, level) = Self.levels[i]
            b.contents = Self.radial(palette[idx % palette.count].nsColor(level))
        }
        glow.contents = Self.radial(palette[0].nsColor(1))
        CATransaction.commit()
    }

    private func updateArtwork() {
        let cg = artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        CATransaction.begin(); CATransaction.setAnimationDuration(1.0)
        artLayer.contents = cg
        artLayer2.contents = cg
        CATransaction.commit()
    }

    // MARK: Pause & pulse

    private func updatePaused() {
        guard let root = layer else { return }
        if paused {
            let t = root.convertTime(CACurrentMediaTime(), from: nil)
            root.speed = 0
            root.timeOffset = t
        } else {
            let t = root.timeOffset
            root.speed = 1
            root.timeOffset = 0
            root.beginTime = 0
            root.beginTime = root.convertTime(CACurrentMediaTime(), from: nil) - t
        }
        updatePulseTimer()
    }

    private func updatePulseTimer() {
        let want = style == .pulse && !paused && window != nil
        if want, pulseTimer == nil {
            pulseTimer = .onMain(every: RecordMode.on ? 1.0 / 60 : reduced ? 1.0 / 15 : 1.0 / 30, tolerance: 0.005) { [weak self] in self?.pulseTick() }
        } else if !want {
            pulseTimer?.invalidate()
            pulseTimer = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePulseTimer()
    }

    private func pulseTick() {
        let lvl = CGFloat(min(BeatMeter.shared.pulse(.background) * strength, 1.8))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glow.opacity = Float(min(lvl * 0.55, 0.8))
        blobs.transform = CATransform3DMakeScale(1 + lvl * 0.1, 1 + lvl * 0.1, 1)
        dim.opacity = Float(max(0.04, 0.18 - lvl * 0.1))
        CATransaction.commit()
    }

    // MARK: Helpers

    /// Soft round blob: colour in the middle fading to transparent.
    private static func radial(_ color: NSColor) -> CGImage? {
        let n = 256
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let c = color.usingColorSpace(.sRGB) ?? color
        let cols = [c.withAlphaComponent(1).cgColor, c.withAlphaComponent(0.55).cgColor, c.withAlphaComponent(0).cgColor] as CFArray
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: cols, locations: [0, 0.45, 1]) else { return nil }
        let mid = CGPoint(x: n / 2, y: n / 2)
        ctx.drawRadialGradient(g, startCenter: mid, startRadius: 0, endCenter: mid, endRadius: CGFloat(n) / 2, options: [])
        return ctx.makeImage()
    }
}

extension PaletteColor {
    func nsColor(_ level: Double) -> NSColor {
        NSColor(hue: h, saturation: min(s * 1.15, 1), brightness: level * (0.55 + 0.45 * b), alpha: 1)
    }
}
