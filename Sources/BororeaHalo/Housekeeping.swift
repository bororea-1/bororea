import AppKit

/// Start-up chores that must run before anything reads settings.
enum Housekeeping {
    static var id: String { Bundle.main.bundleIdentifier ?? Brand.bundleID }
    private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// Returns false if another copy is already running (this one should quit).
    static func run() -> Bool {
        // Developer test runs (launch flags) leave real settings and the login item alone.
        if !(devTools && CommandLine.arguments.count > 1) { migrateFromLegacyIDs() }
        return isOnlyCopy()
    }

    /// Carry settings and Open at Login over from the app's earlier bundle IDs (see
    /// `Brand.legacyIDs`), then tidy up after them. macOS treats a new ID as a new app, so
    /// Spotify/Music/audio permission is asked once more.
    private static func migrateFromLegacyIDs() {
        let d = UserDefaults.standard
        let fm = FileManager.default
        for oldID in Brand.legacyIDs where oldID != id {
            if let old = d.persistentDomain(forName: oldID) {
                // Permissions belong to the app ID, so "audio already granted" doesn't carry over.
                for (k, v) in old where d.object(forKey: k) == nil && k != "audioTapGranted" { d.set(v, forKey: k) }
                d.removePersistentDomain(forName: oldID)
            }
            let oldAgent = home.appendingPathComponent("Library/LaunchAgents/\(oldID).plist")
            if fm.fileExists(atPath: oldAgent.path) {
                try? fm.removeItem(at: oldAgent)          // still loaded until logout; harmless
                LoginItem.setEnabled(true)                // same choice, under the new name
            }
            // Old caches: early versions let URLSession keep responses on disk.
            for dir in ["Library/Caches/\(oldID)", "Library/HTTPStorages/\(oldID)", "Library/HTTPStorages/\(oldID).binarycookies",
                        "Library/Saved Application State/\(oldID).savedState"] {
                try? fm.removeItem(at: home.appendingPathComponent(dir))
            }
        }
    }

    /// Only one copy at a time: two would fight over the lock screen, audio tap and icon tint.
    /// A copy under an earlier ID is asked to quit; a second copy of this one quits itself.
    private static func isOnlyCopy() -> Bool {
        let me = ProcessInfo.processInfo.processIdentifier
        if LaunchOptions.demo {   // recording demo footage: the demo takes over from a running copy
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) where app.processIdentifier != me { app.terminate() }
            return true                     // the other copy is quitting; don't wait for it
        }
        for oldID in Brand.legacyIDs where oldID != id {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: oldID) { app.terminate() }
        }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { $0.processIdentifier != me }
    }
}

/// All of the app's internet requests (LRCLIB lyrics, Spotify cover art). Nothing is written to
/// disk: no URL cache, no cookies, no stored credentials.
enum Net {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()
}

/// Help when macOS permission for the app is turned off.
enum Permissions {
    private static var told: Set<Source> = []

    /// Spotify/Music refused the app's request (AppleScript error -1743). Explain once per launch,
    /// and never over the lock screen.
    static func automationDenied(_ src: Source) {
        guard !told.contains(src), !AppState.shared.onLockScreen, !(devTools && CommandLine.arguments.count > 1) else { return }
        told.insert(src)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "\(Brand.name) can't see what \(src.appName) is playing"
        alert.informativeText = """
            macOS is blocking \(Brand.name) from \(src.appName). To show the song, lyrics and controls, \
            open System Settings → Privacy & Security → Automation, find \(Brand.name) and turn on \(src.appName). \
            Then quit and reopen \(Brand.name).
            """
        alert.addButton(withTitle: "Open Automation Settings")
        alert.addButton(withTitle: "Not Now")
        if alert.runModal() == .alertFirstButtonReturn { open("Privacy_Automation") }
    }

    /// System Settings → Privacy & Security, at the given section.
    static func open(_ section: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(section)") {
            NSWorkspace.shared.open(url)
        }
    }
}
