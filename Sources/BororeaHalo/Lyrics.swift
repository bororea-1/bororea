import Foundation
import SwiftUI
import Combine
import NaturalLanguage
import Translation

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
    /// The current song's untimed lyrics as LRCLIB sent them (memory only), for Sync Lyrics.
    @Published private(set) var plainText: String?
    /// The lines are timed by you (Sync Lyrics), not by LRCLIB.
    @Published private(set) var timedByYou = false
    /// Line id → its translation into the Mac's language (Settings → Lyrics → Translate).
    @Published private(set) var translations: [Int: String] = [:]
    /// Languages in the current song that aren't translated, and why (shown in Settings).
    @Published private(set) var translationNotes: [TranslationNote] = []

    /// The current song's lyrics only, in memory (never on disk, never logged). Replaced as
    /// soon as the song changes. Only definite answers are kept, so network trouble is retried.
    private var cached: (id: String, status: Status, lines: [LyricLine], plain: String?)?
    private var enabledSub: NSObjectProtocol?

    /// Settings → Lyrics → Show. Off by default: while it's off, nothing is sent to LRCLIB.
    static var enabled: Bool { LaunchOptions.demo || UserDefaults.standard.bool(forKey: "lyricsEnabled") }
    private var wasEnabled = LyricsModel.enabled
    /// Settings → Lyrics → Translate. Off by default. Translation runs on this Mac.
    static var translateEnabled: Bool { UserDefaults.standard.bool(forKey: "lyricsTranslate") }
    private var wasTranslating = LyricsModel.translateEnabled
    private var translateTask: Task<Void, Never>?
    private var translatedKey: String?
    private var lastTimingCheck = Date.distantPast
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
            guard let self else { return }
            if Self.enabled != self.wasEnabled {
                self.wasEnabled = Self.enabled
                self.load(self.player?.track)
            }
            if Self.translateEnabled != self.wasTranslating {
                self.wasTranslating = Self.translateEnabled
                self.translate()
            }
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
        // Safety net: untimed lyrics you've timed yourself switch over within a couple of seconds,
        // even if the switch when you finished syncing was missed.
        if status == .plain, plainText != nil, Date().timeIntervalSince(lastTimingCheck) > 2 {
            lastTimingCheck = Date()
            if let track = player.track, let plain = plainText, LyricSyncStore.times(for: track, plain: plain) != nil {
                reloadTiming(); return
            }
        }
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
        if LaunchOptions.demo {
            status = .synced
            lines = LyricsFetcher.tidy(DemoPlaylist.current.lyrics)
            // Debug (-debugLRC <file>): the demo track uses these synced lyrics instead.
            if devTools, let f = UserDefaults.standard.string(forKey: "debugLRC"),
               let text = try? String(contentsOfFile: f, encoding: .utf8) { lines = LyricsFetcher.parseLRC(text) }
            schedule(after: 0); translate(); return
        }
        if let c = cached, c.id == track.id {
            show(c.status, c.lines, plain: c.plain, track: track, animated: false)
            schedule(after: 0); translate(); return
        }
        cached = nil                                 // a different song: forget the last one's lyrics
        status = .loading
        lines = []
        plainText = nil
        timedByYou = false
        translate()
        fetch(track)
    }

    /// Shows lyrics; untimed ones you've timed yourself (Sync Lyrics) are shown with your timing.
    private func show(_ status: Status, _ lines: [LyricLine], plain: String?, track: Track, animated: Bool) {
        var status = status, lines = lines, mine = false
        if status == .plain, let plain, let timed = LyricSyncStore.lines(for: track, plain: plain) {
            status = .synced; lines = timed; mine = true
        }
        plainText = plain
        timedByYou = mine
        guard status != self.status || lines != self.lines else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.4)) { self.status = status; self.lines = lines }
        } else {
            self.status = status; self.lines = lines
        }
    }

    /// After Sync Lyrics saves new timing for the song that's playing.
    /// Rebuilds from the untimed lyrics on screen, so it works however the lyrics arrived.
    func reloadTiming() {
        guard let track = player?.track, let plain = plainText else { return }
        current = -1
        show(.plain, LyricsFetcher.plainLines(plain), plain: plain, track: track, animated: true)
        translatedKey = nil
        schedule(after: 0); translate()
    }

    /// Network trouble (offline, server error, rate limit) isn't cached as "no lyrics":
    /// it tries again a few times while the same song plays.
    private func fetch(_ track: Track, after delay: Double = 0) {
        task = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            let result = await LyricsFetcher.fetch(track)
            guard let self, !Task.isCancelled else { return }
            if result.definite { self.cached = (track.id, result.status, result.lines, result.plain) }
            let retrying = !result.definite && self.retries < 3
            // While retrying with nothing to show, keep "loading" rather than flashing "no lyrics".
            let status: LyricsModel.Status = retrying && result.status == .missing ? .loading : result.status
            self.show(status, result.lines, plain: result.plain, track: track, animated: true)
            self.schedule(after: 0)
            self.translate()
            if retrying {
                self.retries += 1
                self.fetch(track, after: max(LyricsFetcher.waitBeforeRetry, Double(self.retries) * 30))
            }
        }
    }
}

// MARK: - Translation

struct TranslationNote: Equatable, Identifiable {
    var id: String { source.minimalIdentifier }
    let source: Locale.Language
    let needsDownload: Bool
    let text: String
}

extension LyricsModel {
    /// Translates the current song's lyrics into the Mac's language, all lines at once, so
    /// each translation is ready before its line comes up. Kept in memory with the song only.
    func translate() {
        translateTask?.cancel()
        let target = Locale.current.language
        guard Self.translateEnabled, status == .synced || status == .plain, !lines.isEmpty,
              let id = player?.track?.id ?? (LaunchOptions.demo ? "demo" : nil) else {
            translations = [:]; translationNotes = []; translatedKey = nil
            return
        }
        let key = id + "|" + target.minimalIdentifier
        guard key != translatedKey else { return }
        translations = [:]
        translationNotes = []
        let lines = self.lines
        translateTask = Task { @MainActor [weak self] in
            let result = await LyricsTranslator.translate(lines, to: target)
            guard let self, !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.4)) { self.translations = result.lines }
            self.translationNotes = result.notes
            if Self.logLines { NSLog("BororeaHalo translate: \(result.lines.count) lines translated; missing: \(result.notes.map(\.id))") }
            self.translatedKey = result.notes.isEmpty ? key : nil     // a missing download: try again later
        }
    }

    /// After a language download finishes.
    func retranslate() { translatedKey = nil; translate() }
}

/// Apple's Translation framework, with languages downloaded to the Mac: the lyrics never
/// leave it. Songs can mix languages (German verses with a Russian chorus), so each line's
/// language is detected on its own, and each language is translated separately.
enum LyricsTranslator {
    struct Result { var lines: [Int: String] = [:]; var notes: [TranslationNote] = [] }

    static func translate(_ lines: [LyricLine], to target: Locale.Language) async -> Result {
        let sung = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard sung.count >= 2 else { return Result() }
        var groups: [NLLanguage: [LyricLine]] = [:]
        for (line, lang) in zip(sung, languages(of: sung)) {
            guard let lang, Locale.Language(identifier: lang.rawValue).languageCode != target.languageCode else { continue }
            groups[lang, default: []].append(line)
        }
        var result = Result()
        let availability = LanguageAvailability()
        for (lang, group) in groups.sorted(by: { $0.value.count > $1.value.count }) {
            let source = Locale.Language(identifier: lang.rawValue)
            let name = Locale.current.localizedString(forLanguageCode: lang.rawValue) ?? lang.rawValue
            switch await availability.status(from: source, to: target) {
            case .installed:
                break
            case .supported:
                result.notes.append(TranslationNote(source: source, needsDownload: true,
                    text: "Some of this song is in \(name). You'll need to download \(name) once, then it works for every song."))
                continue
            default:
                result.notes.append(TranslationNote(source: source, needsDownload: false,
                    text: "Some of this song is in \(name), and macOS can't translate that yet."))
                continue
            }
            let session = TranslationSession(installedSource: source, target: target)
            let requests = group.map { TranslationSession.Request(sourceText: $0.text, clientIdentifier: String($0.id)) }
            guard let responses = try? await session.translations(from: requests) else { continue }
            for r in responses {
                guard let id = r.clientIdentifier.flatMap(Int.init),
                      r.targetText.caseInsensitiveCompare(r.sourceText) != .orderedSame else { continue }
                result.lines[id] = r.targetText
            }
        }
        return result
    }

    /// Each line's language. Short lines are easy to mistake (a "la la la" can look Finnish),
    /// so first every line votes on its own, counting only confident answers from lines of
    /// three words or more (or in a non-Latin script). The song's languages are the most
    /// common one plus any other with at least four votes and a fifth of them. Then each line
    /// is decided again, choosing only between those languages.
    static func languages(of lines: [LyricLine]) -> [NLLanguage?] {
        var votes: [NLLanguage: Int] = [:]
        for line in lines {
            let r = NLLanguageRecognizer()
            r.processString(line.text)
            guard let lang = r.dominantLanguage, (r.languageHypotheses(withMaximum: 1)[lang] ?? 0) > 0.8,
                  line.text.split(separator: " ").count >= 3 || line.text.unicodeScalars.contains(where: { $0.value > 0x2FF })
            else { continue }
            votes[lang, default: 0] += 1
        }
        let total = votes.values.reduce(0, +)
        guard let main = votes.max(by: { $0.value < $1.value })?.key else { return lines.map { _ in nil } }
        let langs = votes.filter { $0.key == main || ($0.value >= 4 && Double($0.value) >= Double(total) * 0.2) }.map(\.key)
        guard langs.count > 1 else { return lines.map { _ in main } }
        let share = Dictionary(uniqueKeysWithValues: langs.map { ($0, Double(votes[$0] ?? 0) / Double(max(total, 1))) })
        return lines.map { line in
            let r = NLLanguageRecognizer()
            r.languageConstraints = langs
            r.languageHints = share
            r.processString(line.text)
            return r.dominantLanguage ?? main
        }
    }
}

// MARK: - Fetching

enum LyricsFetcher {
    /// LRCLIB requires clients to identify themselves: app name, version and a project URL
    /// (https://lrclib.net/docs). The URL is the public issue tracker, not a personal contact.
    static let userAgent = "\(Brand.name) v\(Brand.version) (\(Brand.issuesURL))"
    /// Set when LRCLIB says "too many requests"; no requests are sent before then.
    private static var pausedUntil = Date.distantPast
    static var waitBeforeRetry: Double { max(pausedUntil.timeIntervalSinceNow, 0) }

    /// Order: LRCLIB synced → LRCLIB plain → nothing. (Only LRCLIB's public, free API is used.)
    /// `definite` is false when the answer came from network trouble rather than LRCLIB.
    static func fetch(_ t: Track) async -> (status: LyricsModel.Status, lines: [LyricLine], definite: Bool, plain: String?) {
        let lr = await lrclib(t)
        if let synced = lr.synced, !synced.isEmpty { return (.synced, synced, true, nil) }
        if let plain = lr.plain, !plain.isEmpty { return (.plain, plain, true, lr.plainText) }
        return (.missing, [], lr.definite, nil)
    }

    private struct LRCResult: Decodable {
        let trackName: String?
        let albumName: String?
        let syncedLyrics: String?
        let plainLyrics: String?
        let duration: Double?
    }

    // PRIVACY: network call 1 of 3. Sends the song title, artist, album and length to
    // LRCLIB (plus the User-Agent above). Nothing else: no account, ID or listening history.
    // Only runs while Settings → Lyrics → Show is on. Responses are never written to disk.
    static func lrclib(_ t: Track) async -> (synced: [LyricLine]?, plain: [LyricLine]?, definite: Bool, plainText: String?) {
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
        if best?.syncedLyrics == nil {
            // Still untimed. The same song is sometimes filed under another spelling of the
            // artist's name, with timing. Search by title alone, and only take a result that is
            // clearly this song: same title, same length, and the same album or the same words.
            var s = URLComponents(string: "https://lrclib.net/api/search")!
            s.queryItems = [.init(name: "track_name", value: t.name)]
            let search: Reply<[LRCResult]> = await get(s.url!)
            let ours = best?.plainLyrics
            if let match = search.value?.first(where: { r in
                guard let synced = r.syncedLyrics, abs((r.duration ?? 0) - t.duration) < 3,
                      Self.same(r.trackName, t.name) else { return false }
                return Self.same(r.albumName, t.album) || ours.map { Self.wordsMatch($0, synced) } ?? false
            }) {
                best = match
            }
        }
        let synced = best?.syncedLyrics.map(parseLRC)
        let plain = best?.plainLyrics.map(plainLines)
        return (synced, plain, definite, best?.plainLyrics)        // a failed search might have found synced lyrics
    }

    /// Untimed lyrics as lines (time -1).
    static func plainLines(_ text: String) -> [LyricLine] {
        text.components(separatedBy: .newlines).enumerated().map { LyricLine(id: $0.offset, time: -1, text: $0.element) }
    }

    /// Same title or album, ignoring case and accents.
    private static func same(_ a: String?, _ b: String) -> Bool {
        guard let a else { return false }
        let fold = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines) }
        return !b.isEmpty && fold(a) == fold(b)
    }

    /// Whether untimed lyrics and timed lyrics are the same words (at least 80% shared).
    private static func wordsMatch(_ plain: String, _ synced: String) -> Bool {
        func words(_ s: String) -> Set<String> {
            let noTimes = s.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
            return Set(noTimes.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 1 })
        }
        let a = words(plain), b = words(synced)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return Double(a.intersection(b).count) / Double(min(a.count, b.count)) >= 0.8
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
