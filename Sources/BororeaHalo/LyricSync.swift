import AppKit
import SwiftUI
import CryptoKit
import Combine

// MARK: - Sync Lyrics: time untimed lyrics yourself, optionally share them with LRCLIB

/// Your own timings for untimed songs, saved in the app's preferences (removed by Uninstall).
/// Only numbers are stored: the song is a fingerprint (a hash of its title, artist, album and
/// length) and the lyrics are another hash, so no song names or lyrics are written to disk.
enum LyricSyncStore {
    private static let key = "userLyricTimings"

    static func fingerprint(_ t: Track) -> String {
        hash("\(t.name)|\(t.artist)|\(t.album)|\(Int(t.duration.rounded()))")
    }
    static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The lines to time: the untimed lyrics without blank lines.
    static func sungLines(_ plain: String) -> [String] {
        plain.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func save(_ times: [Double], for t: Track, plain: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        all[fingerprint(t)] = ["lyrics": hash(plain), "times": times]
        UserDefaults.standard.set(all, forKey: key)
    }

    /// Debug (--test-reload-timing): pretend there's no saved timing until a live reload, to test it.
    static var hideForTest = devFlag("--test-reload-timing")

    static func times(for t: Track, plain: String) -> [Double]? {
        if hideForTest { return nil }
        guard let entry = (UserDefaults.standard.dictionary(forKey: key) ?? [:])[fingerprint(t)] as? [String: Any],
              entry["lyrics"] as? String == hash(plain),          // the lyrics changed: the old timing no longer fits
              let times = entry["times"] as? [Double], times.count == sungLines(plain).count else { return nil }
        return times
    }

    /// The song's lyrics with your timing, or nil if you haven't timed it.
    static func lines(for t: Track, plain: String) -> [LyricLine]? {
        guard let times = times(for: t, plain: plain) else { return nil }
        return LyricsFetcher.tidy(Array(zip(times, sungLines(plain))))
    }

    /// Timed lyrics in the LRC format LRCLIB uses: "[mm:ss.xx]line".
    static func lrc(_ times: [Double], _ lines: [String]) -> String {
        zip(times, lines).map { t, line in
            String(format: "[%02d:%05.2f]", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) + line
        }.joined(separator: "\n")
    }
}

/// One go at timing a song: you press Space as each line starts.
final class LyricSyncSession: ObservableObject {
    static let shared = LyricSyncSession()

    enum Phase: Equatable { case ready, tapping, done, sharing, shared, failed(String) }
    @Published private(set) var phase: Phase = .ready
    @Published private(set) var marks: [Double] = []
    /// Shown on the start screen after timing had to stop.
    @Published private(set) var notice: String?
    private(set) var lines: [String] = []
    private(set) var track: Track?
    private var plain = ""
    private var songWatch: Any?

    /// Taps land a moment after you hear a line start; this pulls them back by a typical reaction time.
    private static let reaction = 0.12

    var canSync: Bool { LyricsModel.shared.plainText != nil && Player.shared.track != nil }

    func prepare() {
        let t = Player.shared.track, p = LyricsModel.shared.plainText
        track = p == nil ? nil : t; plain = p ?? ""
        lines = p.map(LyricSyncStore.sungLines) ?? []
        marks = []
        notice = nil
        phase = .ready
    }

    func start() {
        guard track != nil else { return }
        marks = []
        notice = nil
        phase = .tapping
        Player.shared.seek(to: 0)
        if !Player.shared.isPlaying { Player.shared.playPause() }
    }

    func tap() {
        guard phase == .tapping, marks.count < lines.count else { return }
        // A song change mid-sync would mix two songs' timing: stop instead.
        guard Player.shared.track?.id == track?.id else {
            marks = []; phase = .ready
            notice = "The song changed, so timing stopped. Go back to the song and press Start again."
            return
        }
        let t = max(Player.shared.position - Self.reaction, marks.last.map { $0 + 0.05 } ?? 0)
        marks.append(t)
        if marks.count == lines.count { finish() }
    }

    func undo() {
        guard phase == .tapping, !marks.isEmpty else { return }
        marks.removeLast()
        Player.shared.seek(to: max((marks.last ?? 0) - 1, 0))   // back to just before the line you're redoing
    }

    private func finish() {
        guard let track else { return }
        LyricSyncStore.save(marks, for: track, plain: plain)
        LyricsModel.shared.reloadTiming()
        phase = .done
    }

    /// Sends your timing to LRCLIB so everyone gets it. Only when you press Share.
    /// Debug (--show-thanks): pretend sharing just worked, to see the thank-you card.
    func debugShared() { if devTools { marks = lines.map { _ in 0 }; phase = .shared } }

    func share() {
        guard let track, marks.count == lines.count, phase != .sharing, phase != .shared else { return }
        phase = .sharing
        let synced = LyricSyncStore.lrc(marks, lines), plain = self.plain
        Task { @MainActor in
            do {
                try await LRCLIBPublisher.publish(track: track, plain: plain, synced: synced)
                phase = .shared
            } catch {
                phase = .failed("Couldn't share right now: \(error.localizedDescription) Your timing is still saved on this Mac.")
            }
        }
    }
}

// MARK: - Sharing with LRCLIB

enum LRCLIBPublisher {
    struct Failure: LocalizedError { let errorDescription: String? }
    private struct Challenge: Decodable { let prefix: String; let target: String }
    private struct ErrorBody: Decodable { let message: String? }

    // PRIVACY: network call 3 of 3. Only when you press "Share with LRCLIB" in Sync Lyrics.
    // Sends the song's title, artist, album and length, its lyrics, and your timing, with the
    // app's User-Agent. Anonymous: no account, ID or personal details. https://lrclib.net/docs
    static func publish(track: Track, plain: String, synced: String) async throws {
        let challenge = try JSONDecoder().decode(Challenge.self, from: await post("https://lrclib.net/api/request-challenge", body: nil, token: nil))
        let nonce = try await Task.detached(priority: .userInitiated) { try solve(challenge) }.value
        let body: [String: Any] = ["trackName": track.name, "artistName": track.artist, "albumName": track.album,
                                   "duration": track.duration.rounded(), "plainLyrics": plain, "syncedLyrics": synced]
        _ = try await post("https://lrclib.net/api/publish", body: body, token: "\(challenge.prefix):\(nonce)")
    }

    /// LRCLIB's anti-spam puzzle: find the number that, written after the prefix, gives a
    /// SHA-256 hash at or below the target (compared byte by byte). Takes a few seconds.
    private static func solve(_ c: Challenge) throws -> String {
        let hex = Array(c.target.uppercased().utf8)
        guard hex.count == 64 else { throw Failure(errorDescription: "LRCLIB sent a puzzle this app doesn't understand.") }
        var target = [UInt8](repeating: 0, count: 32)
        func nibble(_ x: UInt8) -> UInt8 { x >= 65 ? x - 55 : x - 48 }
        for i in 0..<32 { target[i] = nibble(hex[i * 2]) << 4 | nibble(hex[i * 2 + 1]) }
        let started = Date()
        var nonce = 0
        while true {
            let digest = SHA256.hash(data: Data((c.prefix + String(nonce)).utf8))
            var ok = true
            for (i, b) in digest.enumerated() {
                if b > target[i] { ok = false; break }
                if b < target[i] { break }
            }
            if ok { return String(nonce) }
            nonce += 1
            if nonce % 100_000 == 0, Date().timeIntervalSince(started) > 240 {      // the puzzle expires after 5 minutes
                throw Failure(errorDescription: "LRCLIB's puzzle took too long.")
            }
        }
    }

    private static func post(_ url: String, body: [String: Any]?, token: String?) async throws -> Data {
        var r = URLRequest(url: URL(string: url)!, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue(LyricsFetcher.userAgent, forHTTPHeaderField: "User-Agent")
        if let token { r.setValue(token, forHTTPHeaderField: "X-Publish-Token") }
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await Net.session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let msg = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.message
            throw Failure(errorDescription: (msg ?? "LRCLIB answered with error \(code).") + (msg?.hasSuffix(".") == false ? "." : ""))
        }
        return data
    }
}

extension Notification.Name {
    /// Closes the menu bar's settings panel (e.g. when Sync Lyrics opens from it).
    static let hideSettingsDropdown = Notification.Name("BororeaHaloHideSettingsDropdown")
}

// MARK: - The Sync Lyrics window

final class LyricSyncWindow {
    static let shared = LyricSyncWindow()
    private var window: NSWindow?

    func show() {
        LyricSyncSession.shared.prepare()
        if devFlag("--show-thanks") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { LyricSyncSession.shared.debugShared() }
        }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Sync Lyrics"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.level = .floating
            w.contentView = NSHostingView(rootView: LyricSyncView().environment(\.colorScheme, .dark))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct LyricSyncView: View {
    @ObservedObject private var session = LyricSyncSession.shared
    @ObservedObject private var player = Player.shared
    @ObservedObject private var lyrics = LyricsModel.shared
    @FocusState private var focused: Bool
    @Local private var thanks = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.track?.name ?? player.track?.name ?? "Nothing playing").font(.system(size: 17, weight: .bold))
                Text(session.track?.artist ?? player.track?.artist ?? "").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            }
            switch session.phase {
            case .ready: ready
            case .tapping: tapping
            case .done, .sharing, .shared, .failed: finished
            }
        }
        .padding(.horizontal, 22).padding(.bottom, 20).padding(.top, 34)
        .frame(width: 460, height: 560, alignment: .topLeading)
        .overlay {
            if thanks {
                ThankYouCard { withAnimation(.easeOut(duration: 0.25)) { thanks = false } }
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .onChange(of: session.phase) { _, p in
            if p == .shared { withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { thanks = true } }
        }
        .background(Color(white: 0.11))
        .foregroundStyle(.white)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        // Lyrics still loading when the window opened, or a new song: pick it up while waiting to start.
        .onChange(of: lyrics.plainText) { if session.phase == .ready { session.prepare() } }
        .onChange(of: player.track?.id) { if session.phase == .ready { session.prepare() } }
        .onKeyPress(.space) { session.tap(); return .handled }
        .onKeyPress(.return) { session.tap(); return .handled }
        .onKeyPress(.delete) { session.undo(); return .handled }
    }

    @ViewBuilder private var ready: some View {
        if session.lines.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(lyrics.status == .loading ? "Loading this song's lyrics…"
                     : lyrics.timedByYou || lyrics.status == .synced ? "This song's lyrics are already timed, so there's nothing to do here."
                     : "There are no lyrics to time for this song. Play a song whose lyrics aren't timed yet (with Settings → Lyrics → Show on), and this window will pick it up.")
                    .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
        } else {
            readyToStart
        }
    }

    private var readyToStart: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(lyrics.timedByYou
                 ? "You've already timed this song. Doing it again replaces your timing."
                 : "These lyrics aren't timed yet, so they just sit there instead of following the song. You can fix that in one listen.")
                .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            Text("Press Start and the song goes back to the beginning. Then press Space for each line as it comes up. Made a mistake? Press Delete to redo the last line.")
                .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            // The one mistake that ruins a sync: tapping when a line ends instead of when it starts.
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 15)).foregroundStyle(.yellow)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Press Space as the singer starts a line")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Tap the moment you hear the first word, not once they've finished singing it. If you wait until the end of each line, every line will show up one line late.")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Tip: the highlighted line is the one coming up next, so get ready to tap as soon as it starts.")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(.yellow.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.yellow.opacity(0.35), lineWidth: 1))
            if let notice = session.notice {
                Text(notice).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Text("\(session.lines.count) lines to time")
                .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5))
            Spacer()
            Button("Start") { session.start(); focused = true }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(session.lines.isEmpty)
        }
    }

    private var tapping: some View {
        let next = session.marks.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(next) of \(session.lines.count) lines")
                Spacer()
                Text(String(format: "%d:%02d", Int(player.position) / 60, Int(player.position) % 60))
                    .monospacedDigit()
            }
            .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
            Label("Tap as the singer starts the highlighted line, not when they finish it.", systemImage: "lightbulb.fill")
                .font(.system(size: 11)).foregroundStyle(.yellow.opacity(0.85))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(session.lines.enumerated()), id: \.offset) { i, line in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(i < next ? String(format: "%d:%05.2f", Int(session.marks[i]) / 60, session.marks[i].truncatingRemainder(dividingBy: 60)) : "")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.45))
                                    .frame(width: 44, alignment: .trailing)
                                Text(line)
                                    .font(.system(size: i == next ? 17 : 13.5, weight: i == next ? .bold : .medium))
                                    .foregroundStyle(.white.opacity(i == next ? 1 : i < next ? 0.4 : 0.65))
                            }
                            .id(i)
                        }
                    }
                    .padding(.vertical, 120)
                }
                .scrollIndicators(.never)
                .onChange(of: next, initial: true) { _, n in
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) { proxy.scrollTo(n, anchor: .center) }
                }
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15),
                                         .init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            HStack {
                Button("Start over") { session.start(); focused = true }
                Button("Undo  ⌫") { session.undo(); focused = true }.disabled(session.marks.isEmpty)
                Spacer()
                Button("Tap  (Space)") { session.tap(); focused = true }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
    }

    @ViewBuilder private var finished: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("All \(session.lines.count) lines timed", systemImage: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.green)
            Text("Saved on this Mac, so this song follows along from now on.")
                .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.8))
            VStack(alignment: .leading, spacing: 8) {
                Text("Share with LRCLIB?").font(.system(size: 13.5, weight: .semibold))
                Text("LRCLIB is the free, community-run lyrics library this app uses. Sharing your timing means everyone gets this song in time, including people using other apps.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                Text("It sends the song's title, artist, album and length, the lyrics and your timing. It's anonymous: no account or personal details.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                switch session.phase {
                case .sharing:
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Sharing… (solving LRCLIB's anti-spam puzzle, a few seconds)").font(.system(size: 11.5)) }
                case .shared:
                    Label("Shared. Thank you for helping out!", systemImage: "heart.fill")
                        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.pink)
                case .failed(let why):
                    Text(why).font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { session.share() }
                default:
                    Button("Share with LRCLIB") { session.share() }.buttonStyle(.borderedProminent)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.06)))
            Spacer()
            Button("Redo the timing") { session.prepare() }
        }
    }
}

// MARK: - Invitation to time an untimed song

/// When a song with untimed lyrics starts, a small card slides down from the menu bar icon
/// asking whether you'd like to time it (and give it back to LRCLIB). Once per song, at most
/// every 10 minutes, only while the Mac is unlocked, and never again if you say so.
final class SyncInvite {
    /// Settings → Lyrics → Reminders (on by default); "Never remind me again" turns it off.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "syncReminders") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "syncReminders") }
    }

    private let anchor: () -> NSRect?          // the menu bar icon, in screen coordinates
    private var panel: NSPanel?
    private var asked: Set<String> = []        // songs already asked about (this run only)
    private var lastShown = Date.distantPast
    private var pending: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var subs: [Any] = []

    init(anchor: @escaping () -> NSRect?) {
        self.anchor = anchor
        let lyrics = LyricsModel.shared
        // Check whenever the lyrics settle on something new.
        subs.append(lyrics.$status.combineLatest(lyrics.$timedByYou).receive(on: RunLoop.main).sink { [weak self] _ in self?.consider() })
        if devFlag("--show-sync-invite") {      // debug: show the card straight away, to see it
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.show(song: Player.shared.track?.name ?? "Kaczka i zając") }
        }
    }

    private static var screenLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private func consider() {
        pending?.cancel(); pending = nil
        guard Self.enabled, LyricsModel.enabled, let id = Player.shared.track?.id, !asked.contains(id) else { return }
        // A few seconds in, so skipping through songs doesn't pop it up.
        let work = DispatchWorkItem { [weak self] in
            guard let self, Self.enabled, Player.shared.track?.id == id, Player.shared.isPlaying,
                  LyricsModel.shared.status == .plain, !LyricsModel.shared.timedByYou,
                  !Self.screenLocked, !AppState.shared.onLockScreen,
                  Date().timeIntervalSince(self.lastShown) > 600 else { return }
            self.asked.insert(id)
            self.show(song: Player.shared.track?.name ?? "This song")
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    private func show(song: String) {
        guard let icon = anchor(), let screen = NSScreen.screens.first(where: { $0.frame.intersects(icon) }) ?? NSScreen.main else { return }
        lastShown = Date()
        let view = SyncInviteView(song: song,
            sync: { [weak self] in self?.hide(); LyricSyncWindow.shared.show() },
            later: { [weak self] in self?.hide() },
            never: { [weak self] in Self.enabled = false; self?.hide() })
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) - 1)
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return p
        }()
        panel = p
        p.contentView = host
        let visible = screen.visibleFrame
        let x = min(max(icon.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let final = NSRect(x: x, y: visible.maxY - 6 - size.height, width: size.width, height: size.height)
        p.setFrame(final.offsetBy(dx: 0, dy: 40), display: false)
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            p.animator().setFrame(final, display: true)
            p.animator().alphaValue = 1
        }
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: w)
    }

    func hide() {
        hideWork?.cancel(); hideWork = nil
        guard let p = panel, p.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            p.animator().alphaValue = 0
        }, completionHandler: { p.orderOut(nil) })
    }
}

private struct SyncInviteView: View {
    let song: String
    let sync: () -> Void, later: () -> Void, never: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "text.badge.checkmark").font(.system(size: 15, weight: .semibold))
                Text("Help time these lyrics?").font(.system(size: 13.5, weight: .bold))
            }
            Text("“\(song)” has lyrics, but nobody's timed them yet, so they won't follow along. Time them in one listen, then share them with LRCLIB so everyone gets them.")
                .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Sync now", action: sync)
                    .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(.white.opacity(0.9))).foregroundStyle(.black)
                Button("Not now", action: later)
                    .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(.white.opacity(0.12)))
                Spacer(minLength: 4)
                Button("Never remind me again", action: never)
                    .buttonStyle(.plain).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(width: 330)
        .appGlass(.rect(cornerRadius: 18), role: .settings)
        .padding(8)
    }
}


// MARK: - Thank-you card (after sharing with LRCLIB)

private struct ThankYouCard: View {
    let done: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            Confetti()
            VStack(spacing: 12) {
                Image(systemName: "party.popper.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.yellow, .pink)
                    .symbolEffect(.bounce, options: .repeat(2))
                Text("You legend!")
                    .font(.system(size: 22, weight: .heavy))
                Text("You've just made \(Brand.name), and every other app that uses LRCLIB, a little bit better.")
                    .font(.system(size: 13, weight: .medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Next time anyone, anywhere plays this song, the lyrics will follow along. That's down to you.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Nice one", action: done)
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .padding(.top, 4)
            }
            .padding(24)
            .frame(width: 340)
            .background(RoundedRectangle(cornerRadius: 22).fill(Color(white: 0.14)))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.12)))
        }
        .foregroundStyle(.white)
    }
}

/// A burst of confetti that falls for a few seconds, then stops (no endless animation).
private struct Confetti: View {
    private struct Piece {
        let x: Double, vx: Double, vy: Double, spin: Double, size: Double, color: Color, round: Bool
    }
    private static let colors: [Color] = [.pink, .yellow, .orange, .mint, .cyan, .purple, .red, .green]
    @Local private var pieces: [Piece] = (0..<140).map { _ in
        Piece(x: .random(in: 0.3...0.7), vx: .random(in: -0.55...0.55), vy: .random(in: -1.25 ... -0.55),
              spin: .random(in: -9...9), size: .random(in: 5...10),
              color: Confetti.colors.randomElement()!, round: .random(in: 0...1) < 0.3)
    }
    @Local private var start = Date()

    var body: some View {
        TimelineView(.animation(paused: Date().timeIntervalSince(start) > 4.5)) { ctx in
            Canvas { g, size in
                let t = ctx.date.timeIntervalSince(start)
                guard t < 4.5 else { return }
                for p in pieces {
                    // Thrown up and out from the middle, then gravity and a little air drag.
                    let x = (p.x + p.vx * t * 0.55) * size.width
                    let y = size.height * (0.55 + p.vy * t + 0.55 * t * t)
                    guard y < size.height + 20 else { continue }
                    var piece = g
                    piece.opacity = min(1, max(0, 4.5 - t))
                    piece.translateBy(x: x, y: y)
                    piece.rotate(by: .radians(p.spin * t))
                    let rect = CGRect(x: -p.size / 2, y: -p.size / 4, width: p.size, height: p.size / (p.round ? 1 : 2))
                    piece.fill(p.round ? Path(ellipseIn: rect) : Path(rect), with: .color(p.color))
                }
            }
        }
        .allowsHitTesting(false)
    }
}
