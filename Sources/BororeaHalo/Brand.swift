import Foundation

/// The app's name and identity in one place, so a future rename is a one-line change here
/// (plus Info.plist and the build scripts, which read `APP_NAME` from `scripts/config.sh`).
enum Brand {
    /// Always the full name in user-facing text. Never just "Halo": other Mac apps use that.
    static let name = "Bororea Halo"
    /// Short form, only where space is tight (menu bar icon label).
    static let shortName = "Bororea"
    static let developer = "Bororea"
    static let bundleID = "com.bororea.halo"
    static let website = "https://bororea.com"
    static let issuesURL = "https://github.com/bororea-1/bororea/issues"
    /// Earlier bundle IDs (the app was called Lyra before its public release). Settings and
    /// Open at Login are carried over from these, and the uninstaller removes them too.
    static let legacyIDs = ["local.lyra.lockscreen", "io.github.bororea-1.lyra"]

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}
