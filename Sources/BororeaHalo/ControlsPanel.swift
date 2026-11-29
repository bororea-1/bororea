import SwiftUI
import Combine

/// The liquid glass media widget. Same view in widget and full-screen mode, so it morphs between them.
struct ControlsPanel: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var player: Player
    @Local private var nextTaps = 0
    @Local private var prevTaps = 0

    var body: some View {
        let expanded = state.expanded
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                // room for the small artwork in widget mode; balances the icon when centred
                Color.clear.frame(width: expanded ? 26 : 58, height: 1)
                VStack(alignment: expanded ? .center : .leading, spacing: 2) {
                    Text(player.track?.name ?? "Not playing")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(player.track?.artist ?? "Spotify or Music")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: expanded ? .center : .leading)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.3), value: player.track?.id)

                Button {
                    withAnimation(morph) { state.expanded.toggle(); if !state.expanded { state.showLyrics = false; state.showSettings = false } }
                } label: {
                    Image(systemName: "waveform")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .help(expanded ? "Back to widget" : "Open full screen")
                // On the desktop wallpaper it always stays full screen.
                .opacity(state.presentation == .desktop ? 0 : 1)
                .allowsHitTesting(state.presentation != .desktop)
            }
            .frame(height: expanded ? 34 : 52)

            ScrubberView()

            HStack {
                transport(player.repeating ? "repeat.circle.fill" : "repeat", size: 15, dim: !player.repeating) { player.toggleRepeat() }
                Spacer()
                transport("backward.fill", size: 18) { prevTaps += 1; player.previous() }
                    .symbolEffect(.bounce.byLayer, value: prevTaps)
                Spacer()
                transport(player.isPlaying ? "pause.fill" : "play.fill", size: 24) { player.playPause() }
                    .contentTransition(.symbolEffect(.replace))
                Spacer()
                transport("forward.fill", size: 18) { nextTaps += 1; player.next() }
                    .symbolEffect(.bounce.byLayer, value: nextTaps)
                Spacer()
                transport("shuffle", size: 15, dim: !player.shuffling) { player.toggleShuffle() }
            }
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .appGlass(.rect(cornerRadius: 24))   // same as the settings panel
    }

    private func transport(_ icon: String, size: CGFloat, dim: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(dim ? 0.55 : 1))
                .frame(width: 36, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }
}

/// Updates once a second, so nothing gets re-measured every frame.
struct ScrubberView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var state: AppState
    @Local private var dragValue: Double?
    @Local private var hovering = false
    @Local private var pos: Double = 0
    @Local private var shown: Double = 0   // bar fraction 0…1
    private let tick = Timer.publish(every: 1, tolerance: 0.1, on: .main, in: .common).autoconnect()

    var body: some View {
        let dur = max(player.track?.duration ?? 1, 1)
        let p = dragValue ?? pos
        HStack(spacing: 8) {
            Text(fmt(p)).frame(width: 30, alignment: .trailing)
            GeometryReader { g in
                let thick = dragValue != nil || hovering
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule().fill(.white.opacity(0.9))
                        .mask(alignment: .leading) {
                            Rectangle().scaleEffect(x: dragValue.map { $0 / dur } ?? shown, anchor: .leading)
                        }
                }
                .frame(height: thick ? 8 : 5)
                .frame(maxHeight: .infinity)
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: thick)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in dragValue = max(0, min(1, v.location.x / g.size.width)) * dur }
                    .onEnded { _ in
                        if let d = dragValue {
                            player.seek(to: d)
                            pos = d
                            shown = d / dur
                        }
                        dragValue = nil
                    })
            }
            .frame(height: 14)
            Text("-" + fmt(dur - p)).frame(width: 34, alignment: .leading)
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.6))
        .onAppear { sync(animated: false) }
        .onChange(of: player.track?.id) { sync(animated: false) }
        .onChange(of: player.isPlaying) { sync(animated: false) }
        .onReceive(tick) { _ in
            guard !state.displayAsleep, dragValue == nil else { return }
            sync(animated: true)
        }
    }

    private func sync(animated: Bool) {
        let dur = max(player.track?.duration ?? 1, 1)
        pos = player.position
        let now = min(1, max(0, pos / dur))
        // The bar moves about a pixel a second, so stepping once a second looks smooth
        // and avoids a never-ending per-frame animation.
        var t = Transaction(); t.disablesAnimations = !animated || !player.isPlaying
        withTransaction(t) { shown = now }
    }

    private func fmt(_ s: Double) -> String {
        let t = Int(max(0, s).rounded(.down))
        return "\(t / 60):" + String(format: "%02d", t % 60)
    }
}
