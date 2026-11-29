import Foundation
import SwiftUI
import Combine

struct LyricLine: Identifiable, Equatable {
    let id: Int
    let time: Double   // seconds; -1 for unsynced
    let text: String
}

final class LyricsModel: ObservableObject {
    static let shared = LyricsModel()
    enum Status { case idle, loading, synced, plain, missing }

    @Published private(set) var status: Status = .idle
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var current: Int = -1

    /// The current song's lyrics only, in memory (never on disk, never logged). Replaced as
    /// soon as the song changes. Only definite answers are kept, so network trouble is retried.
    private var cached: (id: String, status: Status, lines: [LyricLine])?
    private var enabledSub: NSObjectProtocol?

    /// Settings → Lyrics → Show. Off by default: while it's off, nothing is sent to LRCLIB.
    static var enabled: Bool { LaunchOptions.demo || UserDefaults.standard.bool(forKey: "lyricsEnabled") }
    private var wasEnabled = LyricsModel.enabled
    private var retries = 0
    private var sub: AnyCancellable?
    private var timer: Timer?
    private var task: Task<Void, Never>?
    /// Show the next line slightly early, like Apple Music does.
    private let lead = 0.25
    private static let logLines = devFlag("--log-halo")  // debug

    private weak var player: Player?
    private var live = false
    private var playerSub: AnyCancellable?

    func start(player: Player) {
        sub = player.$track
            .removeDuplicates { $0?.id == $1?.id }
            .receive(on: RunLoop.main)
            .sink { [weak self] t in self?.load(t) }
        self.player = player
        // Turning lyrics on or off takes effect straight away for the current song.
        enabledSub = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, Self.enabled != self.wasEnabled else { return }
            self.wasEnabled = Self.enabled
            self.load(self.player?.track)
        }
    }

    /// Instead of checking 10× a second, wake exactly when the next line is due (at least
    /// once a second as a safety net), and straight away when playback changes (seek, skip…).
    func setLive(_ on: Bool) {
        guard on != live else { return }
        live = on
        if on {
            playerSub = player?.objectWillChange.sink { [weak self] _ in
                DispatchQueue.main.async { self?.schedule(after: 0) }
            }
            schedule(after: 0)
        } else {
            playerSub = nil
            timer?.invalidate()
            timer = nil
        }
    }

    private func schedule(after seconds: Double) {
        timer?.invalidate()
        guard live else { timer = nil; return }
        timer = .onMain(every: max(seconds, 0.001), repeats: false, tolerance: 0.01) { [weak self] in self?.wake() }
    }

    private func wake() {
        guard let player else { return }
        // Debug (-debugLineEvery 1.5): step a line at a fixed pace, for repeatable measurements.
        let step = devTools ? UserDefaults.standard.double(forKey: "debugLineEvery") : 0
        if step > 0, status == .synced, !lines.isEmpty {
            current = (current + 1) % lines.count
            schedule(after: step)
            return
        }
        tick(player)
        var wait = 1.0
        if player.isPlaying, status == .synced, current + 1 < lines.count {
            wait = min(max(lines[current + 1].time - (player.position + lead), 0.01), 1.0)
        }
        schedule(after: wait)
    }

    private func tick(_ player: Player) {
        guard status == .synced, !lines.isEmpty else { return }
        let t = player.position + lead
        var idx = -1
        for (i, l) in lines.enumerated() { if l.time <= t { idx = i } else { break } }
        if idx != current {
            current = idx
            if Self.logLines, idx >= 0 { NSLog("BororeaHalo line \(idx) due \(String(format: "%.2f", lines[idx].time)) shown at \(String(format: "%.2f", t))") }
        }
    }

    private func load(_ track: Track?) {
        task?.cancel()
        current = -1
        retries = 0
        guard let track, Self.enabled else { cached = nil; status = .idle; lines = []; return }
        if LaunchOptions.demo { status = .synced; lines = DemoLyrics.lines; schedule(after: 0); return }
        if let c = cached, c.id == track.id { status = c.status; lines = c.lines; schedule(after: 0); return }
        cached = nil                                 // a different song: forget the last one's lyrics
        status = .loading
        lines = []
        fetch(track)
    }

    /// Network trouble (offline, server error, rate limit) isn't cached as "no lyrics":
    /// it tries again a few times while the same song plays.
    private func fetch(_ track: Track, after delay: Double = 0) {
        task = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            let result = await LyricsFetcher.fetch(track)
            guard let self, !Task.isCancelled else { return }
            if result.definite { self.cached = (track.id, result.status, result.lines) }
            let retrying = !result.definite && self.retries < 3
            // While retrying with nothing to show, keep "loading" rather than flashing "no lyrics".
            let status: LyricsModel.Status = retrying && result.status == .missing ? .loading : result.status
            if status != self.status || result.lines != self.lines {
                withAnimation(.easeOut(duration: 0.4)) {
                    self.status = status
                    self.lines = result.lines
                }
            }
            self.schedule(after: 0)
            if retrying {
                self.retries += 1
                self.fetch(track, after: max(LyricsFetcher.waitBeforeRetry, Double(self.retries) * 30))
            }
        }
    }
}

// MARK: - Fetching

enum LyricsFetcher {
    /// LRCLIB requires clients to identify themselves: app name, version and a project URL
    /// (https://lrclib.net/docs). The URL is the public issue tracker, not a personal contact.
    private static let userAgent = "\(Brand.name) v\(Brand.version) (\(Brand.issuesURL))"
    /// Set when LRCLIB says "too many requests"; no requests are sent before then.
    private static var pausedUntil = Date.distantPast
    static var waitBeforeRetry: Double { max(pausedUntil.timeIntervalSinceNow, 0) }

    /// Order: LRCLIB synced → LRCLIB plain → nothing. (Only LRCLIB's public, free API is used.)
    /// `definite` is false when the answer came from network trouble rather than LRCLIB.
    static func fetch(_ t: Track) async -> (status: LyricsModel.Status, lines: [LyricLine], definite: Bool) {
        let lr = await lrclib(t)
        if let synced = lr.synced, !synced.isEmpty { return (.synced, synced, true) }
        if let plain = lr.plain, !plain.isEmpty { return (.plain, plain, true) }
        return (.missing, [], lr.definite)
    }

    private struct LRCResult: Decodable {
        let syncedLyrics: String?
        let plainLyrics: String?
        let duration: Double?
    }

    // PRIVACY: network call 1 of 2. Sends the song title, artist, album and length to
    // LRCLIB (plus the User-Agent above). Nothing else: no account, ID or listening history.
    // Only runs while Settings → Lyrics → Show is on. Responses are never written to disk.
    static func lrclib(_ t: Track) async -> (synced: [LyricLine]?, plain: [LyricLine]?, definite: Bool) {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        c.queryItems = [
            .init(name: "track_name", value: t.name),
            .init(name: "artist_name", value: t.artist),
            .init(name: "album_name", value: t.album),
            .init(name: "duration", value: String(Int(t.duration.rounded())))
        ]
        let exact: Reply<LRCResult> = await get(c.url!)
        var best = exact.value
        var definite = exact.definite
        if best?.syncedLyrics == nil {
            // Fall back to a looser search
            var s = URLComponents(string: "https://lrclib.net/api/search")!
            s.queryItems = [.init(name: "track_name", value: t.name), .init(name: "artist_name", value: t.artist)]
            let search: Reply<[LRCResult]> = await get(s.url!)
            if let results = search.value {
                let close = results.filter { abs(($0.duration ?? t.duration) - t.duration) < 4 }
                best = close.first(where: { $0.syncedLyrics != nil }) ?? best ?? close.first
            }
            definite = definite && search.definite
        }
        let synced = best?.syncedLyrics.map(parseLRC)
        let plain = best?.plainLyrics.map { txt in
            txt.components(separatedBy: .newlines).enumerated().map { LyricLine(id: $0.offset, time: -1, text: $0.element) }
        }
        return (synced, plain, definite)        // a failed search might have found synced lyrics
    }

    /// A reply, and whether it's LRCLIB's real answer (found / not found) or a failure.
    private struct Reply<T> { var value: T?; var definite: Bool }

    private static func get<T: Decodable>(_ url: URL) async -> Reply<T> {
        guard Date() >= pausedUntil else { return Reply(value: nil, definite: false) }
        var r = URLRequest(url: url, timeoutInterval: 8)
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await Net.session.data(for: r), let http = resp as? HTTPURLResponse else {
            return Reply(value: nil, definite: false)                  // offline, timeout…
        }
        switch http.statusCode {
        case 200:
            let v = try? JSONDecoder().decode(T.self, from: d)
            return Reply(value: v, definite: v != nil)
        case 404:
            return Reply(value: nil, definite: true)                    // LRCLIB has no lyrics for it
        case 429, 503:
            // Too many requests / overloaded: wait as long as LRCLIB asks (default a minute,
            // at most an hour), plus up to 30% random jitter as their docs ask.
            let wait = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 60
            let jittered = min(max(wait, 1), 3600) * Double.random(in: 1...1.3)
            pausedUntil = Date().addingTimeInterval(jittered)
            return Reply(value: nil, definite: false)
        default:
            return Reply(value: nil, definite: false)                   // server trouble
        }
    }

    static func parseLRC(_ s: String) -> [LyricLine] {
        let re = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:[.:]\d+)?)\]"#)
        var out: [(Double, String)] = []
        for raw in s.components(separatedBy: .newlines) {
            let ns = raw as NSString
            let ms = re.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard let last = ms.last else { continue }
            let text = ns.substring(from: last.range.location + last.range.length).trimmingCharacters(in: .whitespaces)
            for m in ms {
                let mins = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let secs = Double(ns.substring(with: m.range(at: 2)).replacingOccurrences(of: ":", with: ".")) ?? 0
                out.append((mins * 60 + secs, text))
            }
        }
        return tidy(out)
    }

    /// Sorts, merges repeated gaps and adds an intro gap so the "• • •" shows before the first line.
    static func tidy(_ raw: [(Double, String)]) -> [LyricLine] {
        var merged: [(Double, String)] = []
        for l in raw.sorted(by: { $0.0 < $1.0 }) where !(l.1.isEmpty && merged.last?.1.isEmpty == true) { merged.append(l) }
        while merged.last?.1.isEmpty == true { merged.removeLast() }
        if let first = merged.first, first.0 > 4, !first.1.isEmpty { merged.insert((0, ""), at: 0) }
        return merged.enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }
}

// MARK: - Demo lyrics (--demo)

/// Original placeholder text written for the demo, not lyrics from any real song.
enum DemoLyrics {
    static let lines: [LyricLine] = {
        let text: [(Double, String)] = [
            (0, ""),
            (5, "Lock the screen and let the colours run"),
            (11, "Every beat a ring around the sun"),
            (17, "Glass and light are spinning into view"),
            (23, "The room goes quiet, the music carries through"),
            (30, ""),
            (34, "Words arrive the moment they are sung"),
            (40, "Letter after letter, one by one"),
            (46, "Hold the tempo, let the halo glow"),
            (52, "Press play again and watch it flow"),
            (59, ""),
            (63, "Lock the screen and let the colours run"),
            (69, "Every beat a ring around the sun"),
            (75, "Glass and light are spinning into view"),
            (81, "The room goes quiet, the music carries through"),
            (88, "")
        ]
        return text.enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }()
}
