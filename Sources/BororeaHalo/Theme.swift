import SwiftUI

// MARK: - Themes (Settings → Customise)

/// The look of the settings panel, and optionally the widget and round buttons.
enum AppTheme: String, CaseIterable, Identifiable {
    case glass, albumGlow, neonRings, nightClub
    var id: String { rawValue }

    var title: String {
        switch self {
        case .glass: "Glass"
        case .albumGlow: "Album glow"
        case .neonRings: "Neon rings"
        case .nightClub: "Night club"
        }
    }

    var blurb: String {
        switch self {
        case .glass: "Clean frosted glass that lets whatever's behind it shine through. The original look."
        case .albumGlow: "Borrows its colour from the song that's playing, so it changes with every track."
        case .neonRings: "Every page gets its own neon colour, like a different sign in each room."
        case .nightClub: "Warm and moody, with gold highlights and classy serif titles. Dressed up for a night out."
        }
    }

    static var current: AppTheme { AppTheme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .glass }

    /// The colours, worked out for the current song (Album glow follows the artwork).
    func colors(palette: [PaletteColor]) -> ThemeColors {
        switch self {
        case .glass:
            return ThemeColors()
        case .albumGlow:
            let p = palette.first ?? PaletteColor(h: 0.99, s: 0.85, b: 0.75)
            let accent = Color(hue: p.h, saturation: min(max(p.s, 0.35), 0.7), brightness: max(p.b, 0.85))
            return ThemeColors(
                wash: Color(hue: p.h, saturation: min(p.s, 0.6), brightness: 0.24).opacity(0.72),
                sidebar: Color(hue: p.h, saturation: min(p.s, 0.6), brightness: 0.16).opacity(0.55),
                card: Color(hue: p.h, saturation: min(p.s, 0.5), brightness: 0.38).opacity(0.45),
                accent: accent,
                onAccent: Color(hue: p.h, saturation: 0.8, brightness: 0.18),
                muted: Color(hue: p.h, saturation: 0.15, brightness: 0.85).opacity(0.75),
                glassTint: Color(hue: p.h, saturation: min(p.s, 0.7), brightness: 0.45).opacity(0.55),
                solid: Color(hue: p.h, saturation: min(p.s, 0.55), brightness: 0.2))
        case .neonRings:
            return ThemeColors(
                wash: Color(red: 0.086, green: 0.094, blue: 0.165).opacity(0.78),
                sidebar: Color(red: 0.063, green: 0.071, blue: 0.125).opacity(0.6),
                card: Color(red: 0.149, green: 0.161, blue: 0.29).opacity(0.75),
                accent: Color(red: 0.498, green: 0.467, blue: 0.867),
                onAccent: .white,
                muted: Color(red: 0.663, green: 0.671, blue: 0.788),
                tiles: true,
                glassTint: Color(red: 0.25, green: 0.24, blue: 0.55).opacity(0.5),
                solid: Color(red: 0.086, green: 0.094, blue: 0.165))
        case .nightClub:
            return ThemeColors(
                wash: Color(red: 0.11, green: 0.102, blue: 0.09).opacity(0.85),
                sidebar: Color(red: 0.082, green: 0.075, blue: 0.063).opacity(0.6),
                card: Color(red: 0.149, green: 0.137, blue: 0.118).opacity(0.9),
                accent: Color(red: 0.937, green: 0.624, blue: 0.153),
                onAccent: Color(red: 0.255, green: 0.141, blue: 0.008),
                muted: Color(red: 0.725, green: 0.69, blue: 0.612),
                serif: true,
                cardBorder: Color(red: 0.227, green: 0.208, blue: 0.173),
                glassTint: Color(red: 0.36, green: 0.27, blue: 0.12).opacity(0.5),
                solid: Color(red: 0.11, green: 0.102, blue: 0.09))
        }
    }
}

/// One theme's colours. The defaults are the plain glass look.
struct ThemeColors: Equatable {
    var wash: Color? = nil                  // over the settings panel's glass
    var sidebar: Color? = nil               // behind the sidebar
    var card: Color = .white.opacity(0.06)
    var accent: Color = .white.opacity(0.24)     // chosen segment, chosen page
    var onAccent: Color = .white
    var muted: Color = .white.opacity(0.55)      // descriptions
    var serif = false                       // page titles in a serif face
    var tiles = false                       // a coloured tile behind each page's icon
    var cardBorder: Color? = nil
    var glassTint: Color? = nil             // the widget and round buttons, when themed
    var solid = Color(white: 0.13)          // Glass effect off: the panels' solid colour

    var themed: Bool { wash != nil }

    /// Neon rings: each page's own colour.
    static func tile(_ page: SettingsPage) -> Color {
        switch page {
        case .general: Color(red: 0.498, green: 0.467, blue: 0.867)
        case .customise: Color(red: 0.831, green: 0.325, blue: 0.494)
        case .appearance: Color(red: 0.847, green: 0.353, blue: 0.188)
        case .visualizer: Color(red: 0.114, green: 0.62, blue: 0.459)
        case .lyrics: Color(red: 0.216, green: 0.541, blue: 0.867)
        case .lockScreen: Color(red: 0.937, green: 0.624, blue: 0.153)
        case .wallpaper: Color(red: 0.365, green: 0.792, blue: 0.647)
        case .power: Color(red: 0.388, green: 0.6, blue: 0.133)
        case .permissions: Color(red: 0.533, green: 0.529, blue: 0.502)
        }
    }
}

private struct ThemeColorsKey: EnvironmentKey { static let defaultValue = ThemeColors() }
extension EnvironmentValues {
    var themeColors: ThemeColors {
        get { self[ThemeColorsKey.self] }
        set { self[ThemeColorsKey.self] = newValue }
    }
}
