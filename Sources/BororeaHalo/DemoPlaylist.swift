import AppKit

// MARK: - Demo playlist (--demo)

/// Made-up songs in different genres for demo footage: original names, artwork drawn in
/// code, original lyrics and a generated beat for each. No real music, art or lyrics, and
/// nothing is downloaded. Each plays for `length` seconds, then the next one starts.
struct DemoSong {
    let name: String
    let genre: String
    let lyrics: [(Double, String)]
    let art: DemoArt
    let beat: DemoBeat
}

/// How a demo song's generated beat sounds (read by the beat meter's demo signal).
struct DemoBeat {
    var bpm: Float
    var kick: Float = 0.9            // loudness of each part
    var snare: Float = 0.35
    var hat: Float = 0.12
    var hatsPerBeat = 2              // 2 = eighth notes, 4 = sixteenths
    var pad: Float = 0.05
    var bass: Float = 0              // a low sliding 808 under the kick
    var guitar: Float = 0            // buzzy chord stabs, for rock
    var fourOnTheFloor = false       // a kick on every beat
    var chord: [Float] = [220, 277.2, 329.6]
}

enum DemoArt { case sunset, garden, bolt, rain, waves, heart }

enum DemoPlaylist {
    /// Seconds each song plays in the demo.
    static let length: Double = 6

    static let songs: [DemoSong] = [
        DemoSong(name: "Neon Coastline", genre: "Synthwave",
                 lyrics: [(0.15, "Chrome lights racing down the coast"), (3.0, "We drive until the night runs out")],
                 art: .sunset,
                 beat: DemoBeat(bpm: 118, snare: 0.4, pad: 0.07, chord: [196, 246.9, 293.7])),
        DemoSong(name: "Concrete Garden", genre: "Hip-hop",
                 lyrics: [(0.15, "Concrete blooming where the bassline hits"), (3.0, "Every block's alive when the rhythm sits")],
                 art: .garden,
                 beat: DemoBeat(bpm: 90, kick: 1.1, snare: 0.45, hat: 0.1, hatsPerBeat: 4, pad: 0.02, bass: 0.55)),
        DemoSong(name: "Static Bloom", genre: "Rock",
                 lyrics: [(0.15, "Turn it up until the windows shake"), (3.0, "Every chord's a promise we won't break")],
                 art: .bolt,
                 beat: DemoBeat(bpm: 150, kick: 1.0, snare: 0.6, hat: 0.18, pad: 0, guitar: 0.22)),
        DemoSong(name: "Rain on Tuesday", genre: "Lo-fi",
                 lyrics: [(0.15, "Rain on the window, tea going cold"), (3.0, "Slow afternoons that never get old")],
                 art: .rain,
                 beat: DemoBeat(bpm: 76, kick: 0.6, snare: 0.18, hat: 0.06, pad: 0.09, chord: [174.6, 220, 261.6, 329.6])),
        // Spanish, to show lyric translation (Settings → Lyrics → Translate). Original lines.
        DemoSong(name: "Luna de Agosto", genre: "Latin pop",
                 lyrics: [(0.15, "Bailamos bajo la luna llena"), (3.0, "El ritmo nos lleva hasta el amanecer")],
                 art: .waves,
                 beat: DemoBeat(bpm: 96, kick: 1.0, snare: 0.42, hat: 0.1, pad: 0.05, bass: 0.35, fourOnTheFloor: true,
                                chord: [220, 261.6, 329.6])),
        DemoSong(name: "Golden Hour Heart", genre: "Pop",
                 lyrics: [(0.15, "Dancing in the gold of the afternoon"), (3.0, "Every heartbeat sings a brighter tune")],
                 art: .heart,
                 beat: DemoBeat(bpm: 124, kick: 0.95, snare: 0.4, hat: 0.13, pad: 0.06, fourOnTheFloor: true,
                                chord: [261.6, 329.6, 392])),
    ]

    /// The song playing now. Main thread writes; the demo signal reads `beat` (a plain copy).
    private(set) static var index = 0
    private(set) static var beat = songs[0].beat
    /// Bumped on every song change, so the demo signal restarts its beat from the top.
    private(set) static var generation = 0

    static var current: DemoSong { songs[index] }

    static func select(_ i: Int) {
        index = (i % songs.count + songs.count) % songs.count
        beat = songs[index].beat
        generation &+= 1
    }

    // MARK: Artwork

    static func artwork(_ art: DemoArt) -> NSImage {
        NSImage(size: NSSize(width: 600, height: 600), flipped: false) { r in
            func c(_ hex: UInt32) -> NSColor {
                NSColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                        blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
            }
            switch art {
            case .sunset:      // striped sun over a perspective grid
                NSGradient(colors: [c(0x1B0B3A), c(0x6A1B6E), c(0xF2546C)])?.draw(in: r, angle: -90)
                let sun = NSRect(x: 150, y: 220, width: 300, height: 300)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(ovalIn: sun).addClip()
                NSGradient(colors: [c(0xFFD36E), c(0xFF5E8A)])?.draw(in: sun, angle: -90)
                c(0x6A1B6E).setFill()
                for (i, y) in [250, 285, 315, 340, 362].enumerated() {
                    NSRect(x: 150, y: CGFloat(y), width: 300, height: CGFloat(6 + i * 2)).fill()
                }
                NSGraphicsContext.restoreGraphicsState()
                c(0x150A2E).setFill(); NSRect(x: 0, y: 0, width: 600, height: 240).fill()
                c(0xE548C8).withAlphaComponent(0.8).setStroke()
                for i in 0...12 {
                    let p = NSBezierPath(); p.lineWidth = 2
                    p.move(to: NSPoint(x: 300, y: 240)); p.line(to: NSPoint(x: CGFloat(i) * 100 - 300, y: 0)); p.stroke()
                }
                var y: CGFloat = 238, step: CGFloat = 8
                while y > 0 { NSBezierPath.strokeLine(from: NSPoint(x: 0, y: y), to: NSPoint(x: 600, y: y)); y -= step; step *= 1.35 }
            case .garden:      // bold green and gold circles
                c(0x0F2A1D).setFill(); r.fill()
                for (x, y, d, col) in [(80, 330, 300, 0x1F7A4D), (290, 120, 260, 0xE0B341), (330, 360, 170, 0x2FA36B),
                                       (120, 90, 150, 0xF2D27A), (440, 440, 110, 0xE0B341)] as [(CGFloat, CGFloat, CGFloat, UInt32)] {
                    c(col).setFill(); NSBezierPath(ovalIn: NSRect(x: x, y: y, width: d, height: d)).fill()
                }
                c(0x0F2A1D).setStroke()
                for i in 0..<6 { let p = NSBezierPath(); p.lineWidth = 7
                    p.move(to: NSPoint(x: 0, y: 60 + i * 95)); p.line(to: NSPoint(x: 600, y: 20 + i * 95)); p.stroke() }
            case .bolt:        // black and red with a jagged lightning bolt
                NSGradient(colors: [c(0x120607), c(0x5E0B0F)])?.draw(in: r, angle: -60)
                c(0xFF3B30).withAlphaComponent(0.25).setFill()
                NSBezierPath(ovalIn: NSRect(x: 60, y: 60, width: 480, height: 480)).fill()
                let bolt = NSBezierPath()
                for (x, y) in [(340, 560), (200, 300), (300, 300), (230, 40), (420, 340), (310, 340), (400, 560)] as [(CGFloat, CGFloat)] {
                    bolt.isEmpty ? bolt.move(to: NSPoint(x: x, y: y)) : bolt.line(to: NSPoint(x: x, y: y))
                }
                bolt.close(); c(0xFFE24D).setFill(); bolt.fill()
                c(0xFFFFFF).withAlphaComponent(0.9).setStroke(); bolt.lineWidth = 6; bolt.stroke()
            case .rain:        // soft blue night, moon and rain streaks
                NSGradient(colors: [c(0x1E3A52), c(0x4E7C8C), c(0x9BB7B5)])?.draw(in: r, angle: -90)
                c(0xF4EBD0).setFill(); NSBezierPath(ovalIn: NSRect(x: 360, y: 380, width: 140, height: 140)).fill()
                c(0x1E3A52).withAlphaComponent(0.9).setFill(); NSBezierPath(ovalIn: NSRect(x: 395, y: 400, width: 130, height: 130)).fill()
                c(0xE6F0F0).withAlphaComponent(0.55).setStroke()
                var seed: UInt32 = 7
                for _ in 0..<70 {
                    seed = seed &* 1664525 &+ 1013904223; let x = CGFloat(seed % 600)
                    seed = seed &* 1664525 &+ 1013904223; let y = CGFloat(seed % 600)
                    let p = NSBezierPath(); p.lineWidth = 2.5
                    p.move(to: NSPoint(x: x, y: y)); p.line(to: NSPoint(x: x - 10, y: y - 34)); p.stroke()
                }
                c(0x16293A).setFill(); NSRect(x: 0, y: 0, width: 600, height: 90).fill()
            case .waves:       // a summer moon over rolling teal waves
                NSGradient(colors: [c(0x0E3B5C), c(0x1B7F8C), c(0xF0896A)])?.draw(in: r, angle: -90)
                c(0xFFE7B8).setFill(); NSBezierPath(ovalIn: NSRect(x: 190, y: 300, width: 220, height: 220)).fill()
                for (i, col) in [0x24A6A0, 0x15807F, 0x0B5E66, 0x073F4A].enumerated() {
                    let base = CGFloat(250 - i * 60), w = NSBezierPath()
                    w.move(to: NSPoint(x: 0, y: 0)); w.line(to: NSPoint(x: 0, y: base))
                    for k in 0..<4 {
                        let x0 = CGFloat(k) * 150
                        w.curve(to: NSPoint(x: x0 + 150, y: base),
                                controlPoint1: NSPoint(x: x0 + 50, y: base + 40), controlPoint2: NSPoint(x: x0 + 100, y: base - 40))
                    }
                    w.line(to: NSPoint(x: 600, y: 0)); w.close()
                    c(UInt32(col)).setFill(); w.fill()
                }
            case .heart:       // pink and gold rays around a heart
                NSGradient(colors: [c(0xFF8FB1), c(0xFFC46B)])?.draw(in: r, angle: -45)
                c(0xFFFFFF).withAlphaComponent(0.22).setFill()
                for i in 0..<12 {
                    let a = CGFloat(i) * .pi / 6, ray = NSBezierPath()
                    ray.move(to: NSPoint(x: 300, y: 300))
                    ray.line(to: NSPoint(x: 300 + cos(a - 0.12) * 500, y: 300 + sin(a - 0.12) * 500))
                    ray.line(to: NSPoint(x: 300 + cos(a + 0.12) * 500, y: 300 + sin(a + 0.12) * 500))
                    ray.close(); ray.fill()
                }
                let h = NSBezierPath()
                h.move(to: NSPoint(x: 300, y: 150))
                h.curve(to: NSPoint(x: 160, y: 380), controlPoint1: NSPoint(x: 230, y: 220), controlPoint2: NSPoint(x: 140, y: 300))
                h.curve(to: NSPoint(x: 300, y: 400), controlPoint1: NSPoint(x: 180, y: 470), controlPoint2: NSPoint(x: 280, y: 470))
                h.curve(to: NSPoint(x: 440, y: 380), controlPoint1: NSPoint(x: 320, y: 470), controlPoint2: NSPoint(x: 420, y: 470))
                h.curve(to: NSPoint(x: 300, y: 150), controlPoint1: NSPoint(x: 460, y: 300), controlPoint2: NSPoint(x: 370, y: 220))
                c(0xE8326E).setFill(); h.fill()
                c(0xFFFFFF).withAlphaComponent(0.85).setStroke(); h.lineWidth = 8; h.stroke()
            }
            return true
        }
    }
}

/// Debug (--record-mode, developer builds): for recording demo footage. Every animation runs
/// at 60 fps (some normally run slower to save power), the controls never fade out, and each
/// demo song change is announced so a screen recorder can start and stop on a song boundary.
enum RecordMode {
    static let on = devFlag("--record-mode")
    static let songChanged = Notification.Name("com.bororea.halo.demoSong")
    /// The clock shows this time while recording (it's evening: lock screen hours).
    static let clock = Calendar.current.date(bySettingHour: 21, minute: 30, second: 0, of: Date()) ?? Date()
}
