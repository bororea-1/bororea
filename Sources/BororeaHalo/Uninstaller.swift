import AppKit

/// Menu bar → "Uninstall the app…": removes everything the app put on the Mac, then quits.
enum Uninstaller {
    static func run() {
        NSApp.activate(ignoringOtherApps: true)
        let ask = NSAlert()
        ask.messageText = "Uninstall \(Brand.name)?"
        ask.informativeText = """
            This puts your icon tint back, stops \(Brand.name) opening at login, deletes \(Brand.name)'s settings \
            and caches, resets its Spotify, Music and audio permissions, and moves \(Brand.name) to the Bin.
            """
        ask.alertStyle = .warning
        ask.addButton(withTitle: "Uninstall")
        ask.addButton(withTitle: "Cancel")
        guard ask.runModal() == .alertFirstButtonReturn else { return }

        IconTinter.shared.restoreNow()
        LoginItem.setEnabled(false)
        BeatMeter.shared.shutdown()

        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        for id in [Housekeeping.id] + Brand.legacyIDs {   // this name and the earlier ones
            for path in ["Library/Caches/\(id)", "Library/HTTPStorages/\(id)", "Library/HTTPStorages/\(id).binarycookies",
                         "Library/Saved Application State/\(id).savedState", "Library/LaunchAgents/\(id).plist"] {
                try? fm.removeItem(at: home.appendingPathComponent(path))
            }
            UserDefaults.standard.removePersistentDomain(forName: id)
            // Forget the app's permissions (Automation, audio), so nothing is left in Privacy & Security.
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            p.arguments = ["reset", "All", id]
            try? p.run()
            p.waitUntilExit()
        }
        UserDefaults.standard.synchronize()

        // Bin the app itself if it's installed in an Applications folder; otherwise just show it.
        let app = Bundle.main.bundleURL
        var binned = false
        if app.path.hasPrefix("/Applications/") || app.path.hasPrefix(home.appendingPathComponent("Applications").path + "/") {
            binned = (try? fm.trashItem(at: app, resultingItemURL: nil)) != nil
        }
        let done = NSAlert()
        done.messageText = "\(Brand.name) has been removed"
        done.informativeText = binned
            ? "\(Brand.name) is in the Bin. Thanks for trying it."
            : "\(Brand.name)'s settings and login item are gone. Drag \(Brand.name).app to the Bin to finish."
        done.runModal()
        if !binned { NSWorkspace.shared.activateFileViewerSelecting([app]) }
        exit(0)
    }
}
