import AppKit

/// "Open at Login" without scripts: a per-user LaunchAgent (the same one `install-login.sh`
/// writes) pointing at this copy of the app. It starts the app at login and relaunches it if it
/// ever crashes, so the lock screen is always covered. It takes effect from the next login;
/// the app is already running now.
enum LoginItem {
    private static var label: String { Housekeeping.id }
    private static var plist: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plist.path) }

    static func setEnabled(_ on: Bool) {
        if on {
            guard let exe = Bundle.main.executablePath else { return }
            let job: [String: Any] = [
                "Label": label,
                "ProgramArguments": [exe],
                "RunAtLoad": true,
                "KeepAlive": ["Crashed": true],
                "ThrottleInterval": 10,
                "LimitLoadToSessionType": "Aqua",
                "ProcessType": "Interactive"
            ]
            try? FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
            (job as NSDictionary).write(to: plist, atomically: true)
        } else {
            try? FileManager.default.removeItem(at: plist)
        }
    }

    /// First launch: make sure the app lives somewhere permanent, then offer Open at Login.
    /// Returns false if the app should quit (it's running from the disk image or a temporary copy).
    static func firstLaunchSetup() -> Bool {
        let path = Bundle.main.bundlePath
        if path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Move \(Brand.name) to Applications first"
            alert.informativeText = """
                \(Brand.name) is running from \(path.hasPrefix("/Volumes/") ? "the installer disk image" : "a temporary location"). \
                Drag \(Brand.name) into your Applications folder, then open it from there so it can start \
                automatically and show on your lock screen.
                """
            alert.addButton(withTitle: "Show Applications Folder")
            alert.addButton(withTitle: "Quit")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
            }
            return false
        }
        Welcome.showIfNeeded()
        LockOverlay.noteIfUntested()
        let d = UserDefaults.standard
        if !d.bool(forKey: "loginItemSetUp") {
            d.set(true, forKey: "loginItemSetUp")    // ask once; the menu bar icon can change it later
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Open \(Brand.name) when you log in?"
            alert.informativeText = """
                \(Brand.name) can only show on your lock screen while it's running. If you choose Open at Login, \
                it starts when you log in (and restarts if it ever crashes). You can change this any time \
                by right-clicking \(Brand.name)'s menu bar icon.
                """
            alert.addButton(withTitle: "Open at Login")
            alert.addButton(withTitle: "Not Now")
            if alert.runModal() == .alertFirstButtonReturn { setEnabled(true) }
        }
        return true
    }
}
