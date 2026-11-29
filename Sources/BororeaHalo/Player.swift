import AppKit
import SwiftUI
import CoreImage

/// The music app a track comes from.
enum Source: String {
    case spotify, music
    var appName: String { self == .spotify ? "Spotify" : "Music" }
    var bundleID: String { self == .spotify ? "com.spotify.client" : "com.apple.Music" }
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
}

struct Track: Equatable {
    var id: String
    var name: String
    var artist: String
    var album: String
    var duration: Double
    var artworkURL: URL?
    var source: Source = .spotify
}

/// Talks to Spotify and Apple Music over AppleScript. Whichever app is playing drives
/// the app; if neither is, the one used last stays. Controls go to that app.
final class Player: ObservableObject {
    static let shared = Player()

    @Published private(set) var track: Track?
    @Published private(set) var isPlaying = false {
        didSet { if isPlaying != oldValue { BeatMeter.shared.setMusicPlaying(isPlaying) } }   // tap self-check
    }
    @Published private(set) var repeating = false
    @Published private(set) var shuffling = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var blurredArtwork: NSImage?
    @Published private(set) var palette: [PaletteColor] = Palette.fallback
    /// The app the app is following.
    @Published private(set) var source: Source = .spotify

    private var basePos: Double = 0
    private var baseTime = CACurrentMediaTime()
    private let queue = DispatchQueue(label: "com.bororea.halo.applescript")
    private var scripts: [Source: NSAppleScript] = [:]
    private var timer: Timer?
    private var artworkTask: Task<Void, Never>?

    /// Smoothly interpolated playback position in seconds.
    var position: Double {
        guard let t = track else { return 0 }
        let p = isPlaying ? basePos + (CACurrentMediaTime() - baseTime) : basePos
        return min(max(p, 0), max(t.duration, 0))
    }

    func start() {
        if LaunchOptions.demo { startDemo(); return }
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                self?.poll()
            }
        }
        poll()
    }

    /// The apps' own change notifications keep the track and play state current, and the
    /// position is interpolated locally; while on screen, a check every 4 s corrects drift.
    /// (Each check runs AppleScript and wakes the app too, so less often = less power.)
    func setLive(_ live: Bool) {
        if LaunchOptions.demo { return }      // the demo track runs on its own timer
        if live, timer == nil {
            timer = .onMain(every: 4.0, tolerance: 0.5) { [weak self] in self?.poll() }
            poll()
        } else if !live {
            timer?.invalidate()
            timer = nil
        }
    }

    // MARK: Polling

    /// Each script returns, separated by ASCII 31 (unit separator, never in song titles):
    /// id, name, artist, album, duration (s), position, state, artwork url, repeat, shuffle
    private static let pollSources: [Source: String] = [
        .spotify: """
        tell application "Spotify"
            if player state is stopped then return ""
            set t to current track
            set d to character id 31
            return (id of t) & d & (name of t) & d & (artist of t) & d & (album of t) & d & (((duration of t) / 1000) as text) & d & ((player position) as text) & d & ((player state) as text) & d & (artwork url of t) & d & (repeating as text) & d & (shuffling as text)
        end tell
        """,
        .music: """
        tell application "Music"
            if player state is stopped then return ""
            try
                set t to current track
                set d to character id 31
                return ("music:" & (persistent ID of t)) & d & (name of t) & d & (artist of t) & d & (album of t) & d & ((duration of t) as text) & d & ((player position) as text) & d & ((player state) as text) & d & "" & d & ((song repeat) as text) & d & (shuffle enabled as text)
            on error
                return ""
            end try
        end tell
        """
    ]

    private struct Reading {
        let source: Source
        let track: Track
        let playing: Bool
        let position: Double
        let repeating: Bool
        let shuffling: Bool
    }

    func poll() {
        if LaunchOptions.demo { return }
        let running = [Source.spotify, .music].filter(\.isRunning)
        guard !running.isEmpty else { apply([], latency: 0); return }
        queue.async { [weak self] in
            guard let self else { return }
            var readings: [Reading] = []
            var latency = 0.0
            for src in running {
                if self.scripts[src] == nil {
                    let sc = NSAppleScript(source: Self.pollSources[src]!)
                    sc?.compileAndReturnError(nil)
                    self.scripts[src] = sc
                }
                var err: NSDictionary?
                let start = CACurrentMediaTime()
                let out = self.scripts[src]?.executeAndReturnError(&err).stringValue
                if src == self.source { latency = (CACurrentMediaTime() - start) / 2 }
                if (err?[NSAppleScript.errorNumber] as? Int) == -1743 {      // Automation permission off
                    DispatchQueue.main.async { Permissions.automationDenied(src) }
                }
                if let r = Self.parse(out, from: src) { readings.append(r) }
            }
            DispatchQueue.main.async { self.apply(readings, latency: latency) }
        }
    }

    private static func parse(_ out: String?, from src: Source) -> Reading? {
        guard let out, !out.isEmpty else { return nil }
        let f = out.components(separatedBy: "\u{1F}")
        guard f.count >= 10 else { return nil }
        func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let t = Track(id: f[0], name: f[1], artist: f[2], album: f[3], duration: num(f[4]),
                      artworkURL: URL(string: f[7]), source: src)
        let rep = src == .spotify ? f[8] == "true" : f[8] != "off"
        return Reading(source: src, track: t, playing: f[6] == "playing", position: num(f[5]),
                       repeating: rep, shuffling: f[9] == "true")
    }

    /// Follow the app that's playing; if none is, stay with the current one while it has a track.
    private func apply(_ readings: [Reading], latency: Double) {
        let pick = readings.first(where: { $0.playing && $0.source == source })
            ?? readings.first(where: \.playing)
            ?? readings.first(where: { $0.source == source })
            ?? readings.first
        guard let r = pick else {
            if track != nil { track = nil; artwork = nil; blurredArtwork = nil }
            if isPlaying { isPlaying = false }
            return
        }
        if r.source != source {
            source = r.source
            BeatMeter.shared.retarget(r.source.bundleID)     // listen to the new app's audio
        }
        let new = r.track
        let pos = r.position + (r.playing ? latency : 0)
        let changed = new.id != track?.id
        if changed || new != track { track = new }
        if changed { loadArtwork(for: new); BeatMeter.shared.noteTrackChange() }
        if changed, devFlag("--log-player") {   // debug
            NSLog("BororeaHalo player: \(r.source.appName) — \(new.name) by \(new.artist) [\(Int(new.duration))s] playing=\(r.playing)")
        }
        if changed || r.playing != isPlaying || abs(pos - position) > 0.4 {
            basePos = pos
            baseTime = CACurrentMediaTime()
        }
        if r.playing != isPlaying { isPlaying = r.playing }
        if r.repeating != repeating { repeating = r.repeating }
        if r.shuffling != shuffling { shuffling = r.shuffling }
    }

    // MARK: Commands

    private func send(_ cmd: String) {
        if LaunchOptions.demo { return }      // demo: controls only change local state
        let src = source
        guard src.isRunning else { return }
        queue.async { [weak self] in
            var err: NSDictionary?
            NSAppleScript(source: "tell application \"\(src.appName)\" to \(cmd)")?.executeAndReturnError(&err)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.poll() }
        }
    }

    func playPause() {
        if isPlaying { basePos = position }
        baseTime = CACurrentMediaTime()
        isPlaying.toggle()
        send("playpause")
    }
    func next() { send("next track") }
    func previous() { send("previous track") }
    func seek(to seconds: Double) {
        basePos = seconds
        baseTime = CACurrentMediaTime()
        objectWillChange.send()
        send("set player position to \(seconds)")
    }
    func toggleRepeat() {
        repeating.toggle()
        send(source == .spotify ? "set repeating to \(repeating)" : "set song repeat to \(repeating ? "all" : "off")")
    }
    func toggleShuffle() {
        shuffling.toggle()
        send(source == .spotify ? "set shuffling to \(shuffling)" : "set shuffle enabled to \(shuffling)")
    }

    // MARK: Artwork

    /// Spotify gives a web link to its image server. Music hands over the image itself (some
    /// streamed songs have none; they show the placeholder).
    private func loadArtwork(for t: Track) {
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            var data: Data?
            if let url = t.artworkURL {
                // PRIVACY: network call 2 of 2. Downloads the cover image from the URL Spotify
                // itself gives (Spotify's image server). Sends nothing about you; kept in memory only.
                data = try? await Net.session.data(from: url).0
            } else if t.source == .music {
                data = await Self.musicArtwork()
            }
            guard !Task.isCancelled else { return }
            guard let data, let img = NSImage(data: data) else {
                await MainActor.run { self?.artwork = nil; self?.blurredArtwork = nil }
                return
            }
            let pal = Palette.extract(from: img)
            let blur = Palette.blurred(img)
            if devFlag("--log-player") {   // debug
                NSLog("BororeaHalo player: artwork \(Int(img.size.width))x\(Int(img.size.height)) for \(t.name)")
            }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.9)) {
                    self?.artwork = img
                    self?.blurredArtwork = blur
                    self?.palette = pal
                }
            }
        }
    }

    private static func musicArtwork() async -> Data? {
        await withCheckedContinuation { cont in
            shared.queue.async {
                var err: NSDictionary?
                let d = NSAppleScript(source: """
                    tell application "Music"
                        try
                            return raw data of artwork 1 of current track
                        on error
                            return ""
                        end try
                    end tell
                    """)?.executeAndReturnError(&err).data
                cont.resume(returning: (d?.count ?? 0) > 100 ? d : nil)
            }
        }
    }
}

// MARK: - Colours from album art

struct PaletteColor: Equatable {
    var h: Double, s: Double, b: Double
}

enum Palette {
    static let fallback: [PaletteColor] = [
        .init(h: 0.99, s: 0.85, b: 0.75), .init(h: 0.0, s: 0.9, b: 0.45),
        .init(h: 0.97, s: 0.7, b: 0.6), .init(h: 0.02, s: 0.8, b: 0.3)
    ]

    static func extract(from image: NSImage) -> [PaletteColor] {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return fallback }
        let n = 16
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return fallback }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))

        var cols: [PaletteColor] = []
        for i in 0..<(n * n) {
            let c = NSColor(srgbRed: CGFloat(px[i * 4]) / 255, green: CGFloat(px[i * 4 + 1]) / 255,
                            blue: CGFloat(px[i * 4 + 2]) / 255, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            cols.append(.init(h: h, s: s, b: b))
        }
        func hueDist(_ a: Double, _ b: Double) -> Double { let d = abs(a - b); return min(d, 1 - d) }
        let sorted = cols.sorted { ($0.s * 0.7 + 0.3) * $0.b > ($1.s * 0.7 + 0.3) * $1.b }
        var picked: [PaletteColor] = []
        for c in sorted where picked.count < 4 {
            if picked.allSatisfy({ hueDist($0.h, c.h) > 0.05 || abs($0.b - c.b) > 0.25 || abs($0.s - c.s) > 0.3 }) {
                picked.append(c)
            }
        }
        if picked.isEmpty { return fallback }
        while picked.count < 4 { picked.append(picked[picked.count % max(picked.count, 1)]) }
        return picked
    }

    /// Small, pre-blurred, saturated copy of the artwork — cheap to show full screen.
    static func blurred(_ image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let src = CIImage(cgImage: cg)
        let scale = 180 / max(src.extent.width, 1)
        let small = src.transformed(by: .init(scaleX: scale, y: scale))
        let out = small.clampedToExtent()
            .applyingGaussianBlur(sigma: 16)
            .cropped(to: small.extent)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.6, kCIInputBrightnessKey: -0.04])
        guard let res = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: res, size: .init(width: res.width, height: res.height))
    }
}

// MARK: - Demo mode (--demo)

extension Player {
    /// A built-in placeholder track with generated gradient artwork. No music app is asked
    /// and nothing is downloaded, so footage contains no copyrighted art or lyrics.
    fileprivate func startDemo() {
        let t = Track(id: "demo", name: "Glasslight", artist: "Bororea Halo demo", album: "Demo",
                      duration: 96, artworkURL: nil, source: .music)
        track = t
        isPlaying = true
        basePos = 0
        baseTime = CACurrentMediaTime()
        let img = Self.demoArtwork()
        artwork = img
        blurredArtwork = Palette.blurred(img)
        palette = Palette.extract(from: img)
        BeatMeter.shared.setMusicPlaying(true)
        // Loop the track.
        timer = .onMain(every: 1, tolerance: 0.2) { [weak self] in
            guard let self, self.position >= t.duration - 0.5 else { return }
            self.basePos = 0
            self.baseTime = CACurrentMediaTime()
            self.objectWillChange.send()
        }
    }

    private static func demoArtwork() -> NSImage {
        NSImage(size: NSSize(width: 600, height: 600), flipped: false) { r in
            let g = NSGradient(colors: [NSColor(red: 0.98, green: 0.36, blue: 0.62, alpha: 1),
                                        NSColor(red: 0.55, green: 0.27, blue: 0.95, alpha: 1),
                                        NSColor(red: 0.12, green: 0.55, blue: 0.98, alpha: 1)])
            g?.draw(in: r, angle: -45)
            NSColor.white.withAlphaComponent(0.85).setFill()
            let heights: [CGFloat] = [0.18, 0.33, 0.47, 0.31, 0.22]
            let w = r.width * 0.07, gap = r.width * 0.045
            var x = (r.width - (w * 5 + gap * 4)) / 2
            for h in heights {
                let bh = r.height * h
                NSBezierPath(roundedRect: NSRect(x: x, y: r.midY - bh / 2, width: w, height: bh), xRadius: w / 2, yRadius: w / 2).fill()
                x += w + gap
            }
            return true
        }
    }
}
