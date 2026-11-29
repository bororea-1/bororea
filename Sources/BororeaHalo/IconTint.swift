import AppKit
import ObjectiveC

/// Tints macOS's app and folder icons with the album colour while the desktop wallpaper
/// shows, if the icon style is "Tinted" (System Settings → Appearance). Uses SkyLight's
/// private `SLSIconAppearanceConfiguration`, the same object System Settings changes:
/// tint choice 10 = "Other" with a custom colour. Your own tint is saved first and put back
/// afterwards, including on the next launch if the app ever quits without restoring it.
final class IconTinter {
    static let shared = IconTinter()

    private static let otherTint = 10                       // "Other" (custom colour)
    private static let savedName = "iconTintSavedName"      // our backup of your settings
    private static let savedColor = "iconTintSavedColor"
    private let cls: NSObject.Type? = {
        _ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
        return NSClassFromString("SLSIconAppearanceConfiguration") as? NSObject.Type
    }()
    private var active = false
    /// Developer test runs (launch flags) can run beside the real the app; they must never touch
    /// the system tint, or the two copies undo each other (and the real one switches tint off).
    private let testRun = devTools && CommandLine.arguments.count > 1
    private var lastColor: CGColor?
    /// Every private method the app calls. If a macOS update renames any of them, icon tint
    /// switches itself off instead of crashing (calling a missing method would).
    private lazy var supported: Bool = {
        guard let cls, (cls as AnyObject).responds(to: NSSelectorFromString("fetchCurrentIconAppearanceConfiguration")),
              let cfg = cls.perform(NSSelectorFromString("fetchCurrentIconAppearanceConfiguration"))?.takeUnretainedValue() as? NSObject
        else { NSLog("BororeaHalo: icon tint unavailable on this macOS"); return false }
        let needed = ["iconTintColorName", "setIconTintColorName:", "otherIconTintColor", "setOtherIconTintColor:", "save"]
        let missing = needed.filter { !cfg.responds(to: NSSelectorFromString($0)) }
        if !missing.isEmpty { NSLog("BororeaHalo: icon tint unavailable on this macOS (missing \(missing))") }
        return missing.isEmpty
    }()
    /// Saving changes a system setting, which fires the app's "settings changed" listener, which
    /// calls back in here. This stops that loop (it crashed the app before it was added).
    private var busy = false

    /// Setting: Wallpaper → Icon tint (off by default: it changes a system-wide setting).
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "iconTint") }

    /// A backup of your own tint is waiting to be put back.
    var hasBackup: Bool { UserDefaults.standard.object(forKey: Self.savedName) != nil }

    /// Icon style is Tinted (light or dark)?
    private var iconsAreTinted: Bool {
        (UserDefaults(suiteName: ".GlobalPreferences")?.string(forKey: "AppleIconAppearanceTheme") ?? "").hasPrefix("Tinted")
    }

    /// Tint the icons with this colour (call again when the song changes).
    func apply(_ color: NSColor) {
        guard !busy, Self.enabled, iconsAreTinted, let cfg = fetch() else { return }
        let c = (color.usingColorSpace(.sRGB) ?? color).cgColor
        if let last = lastColor, last == c { return }       // same song colour: nothing to do
        busy = true
        defer { busy = false }
        if active, !stillOurs(cfg) {
            // You picked a different tint while the app was tinting: keep yours, stop tinting.
            NSLog("BororeaHalo: icon tint changed by you (\(describe(cfg)) vs our \(lastColor.map(describe) ?? "none")); keeping it and turning our icon tint off")
            forget()
            UserDefaults.standard.set(false, forKey: "iconTint")
            return
        }
        if !active, hasBackup, !stillOurs(cfg) {
            forget()                                        // stale backup: you've chosen a new tint since
        }
        if !active {
            backUp(cfg)
            active = true
        }
        lastColor = c                                       // record first: saving re-enters
        set(cfg, name: Self.otherTint, color: c)
        if devTools, let now = fetch() {                    // debug: does macOS hand back what we set?
            NSLog("BororeaHalo tint: set \(describe(c)), reads back \(describe(now)) → ours=\(stillOurs(now))")
        }
    }

    /// Put your own tint back, unless you've since chosen a different one yourself.
    func restore() {
        let d = UserDefaults.standard
        guard !busy, active || hasBackup, let cfg = fetch() else { return }
        busy = true
        defer { busy = false }
        guard stillOurs(cfg) else { forget(); return }
        active = false
        lastColor = nil
        let name = d.integer(forKey: Self.savedName)
        let comps = (d.array(forKey: Self.savedColor) as? [Double])?.map { CGFloat($0) }
        let color = comps.flatMap { $0.count == 4 ? CGColor(srgbRed: $0[0], green: $0[1], blue: $0[2], alpha: $0[3]) : nil }
        set(cfg, name: name, color: color)
        d.removeObject(forKey: Self.savedName)
        d.removeObject(forKey: Self.savedColor)
    }

    /// Menu bar → "Restore My Icon Tint": turn the feature off and put your tint back.
    func restoreNow() {
        UserDefaults.standard.set(false, forKey: "iconTint")
        restore()
    }

    /// Is the system tint still the one the app set? (After a crash we don't know the app's last
    /// colour, so any "Other" colour counts as ours.)
    private func stillOurs(_ cfg: NSObject) -> Bool {
        guard (cfg.value(forKey: "iconTintColorName") as? NSNumber)?.intValue == Self.otherTint else { return false }
        guard let mine = lastColor else { return true }
        guard let now = otherColor(cfg) else { return false }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let a = mine.converted(to: srgb, intent: .defaultIntent, options: nil)?.components,
              let b = now.converted(to: srgb, intent: .defaultIntent, options: nil)?.components,
              a.count == b.count else { return true }
        return zip(a, b).allSatisfy { abs($0 - $1) < 0.03 }
    }

    private func describe(_ c: CGColor) -> String {
        let comps = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? []
        return comps.map { String(format: "%.3f", $0) }.joined(separator: ",")
    }
    private func describe(_ cfg: NSObject) -> String {
        let name = (cfg.value(forKey: "iconTintColorName") as? NSNumber)?.intValue ?? -1
        return "tint \(name) colour \(otherColor(cfg).map(describe) ?? "none")"
    }

    /// Drop the backup without touching the system setting.
    private func forget() {
        active = false
        lastColor = nil
        UserDefaults.standard.removeObject(forKey: Self.savedName)
        UserDefaults.standard.removeObject(forKey: Self.savedColor)
    }

    // MARK: SkyLight

    private func fetch() -> NSObject? {
        guard supported, !testRun else { return nil }
        return cls?.perform(NSSelectorFromString("fetchCurrentIconAppearanceConfiguration"))?.takeUnretainedValue() as? NSObject
    }

    /// Saves your current choice and custom colour, unless an earlier backup is still pending.
    private func backUp(_ cfg: NSObject) {
        let d = UserDefaults.standard
        guard d.object(forKey: Self.savedName) == nil else { return }
        d.set((cfg.value(forKey: "iconTintColorName") as? NSNumber)?.intValue ?? 0, forKey: Self.savedName)
        if let c = otherColor(cfg), let comps = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components {
            d.set(comps.map { Double($0) }, forKey: Self.savedColor)
        } else {
            d.removeObject(forKey: Self.savedColor)
        }
    }

    private func set(_ cfg: NSObject, name: Int, color: CGColor?) {
        cfg.setValue(NSNumber(value: name), forKey: "iconTintColorName")
        typealias SetColor = @convention(c) (AnyObject, Selector, CGColor?) -> Void
        let sel = NSSelectorFromString("setOtherIconTintColor:")
        if let imp = class_getMethodImplementation(type(of: cfg), sel) {
            unsafeBitCast(imp, to: SetColor.self)(cfg, sel, color)
        }
        cfg.perform(NSSelectorFromString("save"))            // applies it system-wide (Dock, Finder…)
    }

    private func otherColor(_ cfg: NSObject) -> CGColor? {
        typealias GetColor = @convention(c) (AnyObject, Selector) -> Unmanaged<CGColor>?
        let sel = NSSelectorFromString("otherIconTintColor")
        guard let imp = class_getMethodImplementation(type(of: cfg), sel) else { return nil }
        return unsafeBitCast(imp, to: GetColor.self)(cfg, sel)?.takeUnretainedValue()
    }
}

extension PaletteColor {
    /// A rich, mid-bright version of the album colour that reads well as an icon tint.
    var iconTint: NSColor { NSColor(hue: h, saturation: max(s, 0.5), brightness: 0.85, alpha: 1) }
}
