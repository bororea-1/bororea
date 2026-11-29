import SwiftUI
import QuartzCore

/// The "Visualizer" setting.
enum BarsPlacement: String { case off, halo, underControls }

/// For the visualizers: holds the audio tap (as `id`) while on screen and the display is awake.
/// On the lock screen without permission it stays off, since the prompt can't be answered there.
struct UsesAudioTap: ViewModifier {
    let id: String
    @EnvironmentObject var state: AppState

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(false)
            .onAppear { update() }
            .onChange(of: state.displayAsleep) { update() }
            .onDisappear { BeatMeter.shared.release(id) }
    }

    private func update() {
        if state.displayAsleep {
            BeatMeter.shared.release(id)
        } else if BeatMeter.granted || !state.onLockScreen {
            BeatMeter.shared.acquire(id)
        }
    }
}

/// Spectrum bars: one per frequency band (bass on the left), brightening on each beat.
struct AudioBars: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        BarsRepresentable(paused: state.displayAsleep, reduced: state.reduced).modifier(UsesAudioTap(id: "bars"))
    }
}

private struct BarsRepresentable: NSViewRepresentable {
    let paused: Bool
    let reduced: Bool
    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ v: BarsView, context: Context) { v.paused = paused; v.reduced = reduced }
}

/// Core Animation bars: the app sets target heights 20 times a second and the window server
/// animates between them, so they move smoothly at almost no cost.
final class BarsView: NSView {
    var paused = false { didSet { if paused != oldValue { updateTimer() } } }
    /// Battery saver: new targets 10× a second instead of 20 (Core Animation still glides between).
    var reduced = false { didSet { if reduced != oldValue { timer?.invalidate(); timer = nil; updateTimer() } } }
    private var step: Double { reduced ? 1.0 / 10 : 1.0 / 20 }

    private var bars: [CALayer] = []
    private var timer: Timer?
    private var barWidth: CGFloat = 4

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        for _ in 0..<BeatMeter.bandCount {
            let b = CALayer()
            b.cornerCurve = .continuous
            bars.append(b)
            layer?.addSublayer(b)
        }
        CATransaction.begin(); CATransaction.setAnimationDuration(1.0)
        for b in bars { b.backgroundColor = NSColor.white.cgColor }
        CATransaction.commit()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let n = CGFloat(bars.count)
        let slot = bounds.width / n
        barWidth = max(2, slot * 0.62)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, b) in bars.enumerated() {
            b.cornerRadius = barWidth / 2
            b.frame = CGRect(x: CGFloat(i) * slot + (slot - barWidth) / 2, y: 0, width: barWidth, height: barWidth)
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTimer()
    }

    private func updateTimer() {
        let want = window != nil && !paused
        if want, timer == nil {
            timer = .onMain(every: step, tolerance: 0.005) { [weak self] in self?.tick() }
        } else if !want {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        let h = bounds.height
        let beat = CGFloat(min(BeatMeter.shared.pulse(.background), 1.4) / 1.4)
        CATransaction.begin()
        CATransaction.setAnimationDuration(step)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        layer?.opacity = Float(0.55 + 0.45 * beat)
        for (i, b) in bars.enumerated() {
            let v = CGFloat(BeatMeter.shared.band(i))
            var f = b.frame
            f.size.height = max(barWidth, v * h)
            b.frame = f
        }
        CATransaction.commit()
    }
}
