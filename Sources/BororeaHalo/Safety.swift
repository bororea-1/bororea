import AppKit
import SwiftUI

/// Launch options that work in every build (developer-only flags live in Dev.swift).
///   --demo       built-in placeholder track, artwork, original demo lyrics and simulated
///                audio, for recording marketing footage. Talks to no music app and no server.
///   --safe-mode  never touches the lock screen (skips the private SkyLight calls).
enum LaunchOptions {
    static let demo = CommandLine.arguments.contains("--demo")
    static let safeMode = CommandLine.arguments.contains("--safe-mode")
}

// MARK: - Lock screen overlay: version gate and kill switch

/// The lock screen overlay uses private macOS calls (SkyLight) that a macOS update can break.
/// It only runs on macOS versions it has been tested on, and can always be switched off.
enum LockOverlay {
    /// The newest macOS major version the overlay has been tested on. Raise it after testing.
    static let lastTestedMacOS = 27

    static var osMajor: Int { ProcessInfo.processInfo.operatingSystemVersion.majorVersion }
    static var untestedOS: Bool { osMajor > lastTestedMacOS }
    /// Settings → Lock screen → Off, or menu bar → "Disable Lock Screen Overlay".
    static var userDisabled: Bool {
        get { UserDefaults.standard.bool(forKey: "lockOverlayDisabled") }
        set { UserDefaults.standard.set(newValue, forKey: "lockOverlayDisabled") }
    }
    /// Lets someone on a newer macOS opt in at their own risk:
    /// `defaults write com.bororea.halo allowUntestedMacOS -bool true`
    static var allowUntested: Bool { UserDefaults.standard.bool(forKey: "allowUntestedMacOS") }
    /// Set for this run if the private calls were missing or failed.
    static var failedThisRun = false

    static var enabled: Bool { reason == nil }

    /// Once per macOS version: say that the overlay is off until it's been tested.
    static func noteIfUntested() {
        guard untestedOS, !allowUntested, !userDisabled, !LaunchOptions.safeMode else { return }
        let d = UserDefaults.standard
        guard d.integer(forKey: "untestedOSNoted") != osMajor else { return }
        d.set(osMajor, forKey: "untestedOSNoted")
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Lock screen overlay paused on macOS \(osMajor)"
        alert.informativeText = """
            \(Brand.name) hasn't been tested on this version of macOS yet, so it won't draw on \
            the lock screen until an update says it's safe. The live wallpaper still works.
            """
        alert.runModal()
    }

    /// Why the overlay is off, in one line, or nil if it's on.
    static var reason: String? {
        if LaunchOptions.safeMode { return "Safe mode: the lock screen overlay is off." }
        if userDisabled { return "Lock screen overlay is turned off in Settings." }
        if untestedOS && !allowUntested {
            return "Lock screen overlay is off: not yet tested on macOS \(osMajor). The wallpaper still works."
        }
        if failedThisRun { return "Lock screen overlay is unavailable on this macOS. The wallpaper still works." }
        return nil
    }
}

// MARK: - Permissions

/// Whether macOS lets the app control Spotify / Music, checked without ever showing a prompt.
enum AutomationState: Equatable {
    case allowed, denied, notAsked, appNotRunning, unknown
    var label: String {
        switch self {
        case .allowed: "Allowed"
        case .denied: "Blocked"
        case .notAsked: "Not asked yet"
        case .appNotRunning: "App not open"
        case .unknown: "Unknown"
        }
    }
}

final class PermissionStatus: ObservableObject {
    static let shared = PermissionStatus()
    @Published private(set) var spotify: AutomationState = .unknown
    @Published private(set) var music: AutomationState = .unknown

    /// The check talks to the target app, so it runs off the main thread.
    func refresh() {
        DispatchQueue.global(qos: .utility).async {
            let s = Self.automation(Source.spotify.bundleID)
            let m = Self.automation(Source.music.bundleID)
            DispatchQueue.main.async { self.spotify = s; self.music = m }
        }
    }

    static func automation(_ bundleID: String) -> AutomationState {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else { return .appNotRunning }
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return .unknown }
        let status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, false)
        switch status {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        case OSStatus(procNotFound): return .appNotRunning
        default: return .unknown
        }
    }
}

// MARK: - Welcome (first run)

enum Welcome {
    /// One screen before macOS asks for anything: what the app does and why it needs permission.
    static func showIfNeeded() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "welcomeShown") else { return }
        d.set(true, forKey: "welcomeShown")
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Welcome to \(Brand.name)"
        alert.informativeText = """
            Lock your Mac while music plays and your lock screen becomes a music visualiser: \
            big album art, a halo that pulses to the beat, and the album's colours. It can also \
            run as a live wallpaper.

            macOS will now ask for two permissions:

            • Control Spotify or Music: to show what's playing and run the play controls.
            • System audio recording: to make the visuals move with the music. It only listens \
            to Spotify or Music, and nothing is ever recorded or saved.

            No accounts, no analytics, no tracking. Look for the five-bar icon in your menu bar.
            """
        alert.addButton(withTitle: "Get Started")
        alert.runModal()
    }
}

// MARK: - Diagnostics (local only, never sent automatically)

enum Diagnostics {
    /// App, macOS, chip and permission states. No song names, lyrics or personal details.
    static func text() -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let perms = PermissionStatus.self
        let d = UserDefaults.standard
        return """
            \(Brand.name) \(Brand.version) (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))
            macOS: \(os)
            Mac: \(sysctl("hw.model")), \(sysctl("machdep.cpu.brand_string"))
            Automation (Spotify): \(perms.automation(Source.spotify.bundleID).label)
            Automation (Music): \(perms.automation(Source.music.bundleID).label)
            Audio received: \(BeatMeter.granted ? "yes" : "not yet")
            Lock screen overlay: \(LockOverlay.reason ?? "on")
            Battery saver: \(d.string(forKey: "batterySaver") ?? "off"), Low Power Mode: \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : "off")
            Lyrics: \(LyricsModel.enabled ? "on" : "off"), Wallpaper: \(d.bool(forKey: "desktopMode") ? "on" : "off")
            """
    }

    static func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text(), forType: .string)
    }

    /// Opens a new GitHub issue in the browser, pre-filled with the diagnostic info.
    /// Nothing is sent until the user reviews it and clicks Submit on GitHub.
    static func reportProblem() {
        var c = URLComponents(string: Brand.issuesURL + "/new")!
        c.queryItems = [
            .init(name: "template", value: "bug_report.yml"),
            .init(name: "app-version", value: Brand.version),
            .init(name: "macos", value: ProcessInfo.processInfo.operatingSystemVersionString),
            .init(name: "diagnostics", value: text())
        ]
        if let url = c.url { NSWorkspace.shared.open(url) }
    }

    private static func sysctl(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return "?" }
        return String(cString: buf)
    }
}
