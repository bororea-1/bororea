import AppKit
// App icon, drawn from scratch: glass-pink-to-violet squircle, faint halo rings, five rounded bars.
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
func c(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
// Tile with a soft shadow (macOS icon grid: 824pt tile inside 1024)
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.35).cgColor)
c(0x2a1460).setFill(); shape.fill()
ctx.restoreGState()
ctx.saveGState()
shape.addClip()
NSGradient(colors: [c(0xff5a7e), c(0xc23cc9), c(0x4a24b8), c(0x1c0f45)], atLocations: [0, 0.35, 0.72, 1], colorSpace: .sRGB)!
    .draw(in: tile, angle: -70)
// Glow behind the bars
NSGradient(colors: [c(0xffffff, 0.28), c(0xffffff, 0)])!.draw(in: NSBezierPath(ovalIn: NSRect(x: 182, y: 182, width: 660, height: 660)), relativeCenterPosition: .zero)
// Halo rings
for (r, a) in [(262.0, 0.30), (300.0, 0.18), (338.0, 0.09)] {
    let ring = NSBezierPath(ovalIn: NSRect(x: 512 - r, y: 512 - r, width: 2 * r, height: 2 * r))
    ring.lineWidth = 7
    c(0xffffff, a).setStroke(); ring.stroke()
}
// Glass sheen on the top half
NSGradient(colors: [c(0xffffff, 0.16), c(0xffffff, 0)])!.draw(in: NSRect(x: 100, y: 560, width: 824, height: 364), angle: -90)
// Bars
let heights: [CGFloat] = [170, 300, 420, 290, 190]
let w: CGFloat = 62, gap: CGFloat = 32
var x = 512 - (w * 5 + gap * 4) / 2
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: c(0x1c0f45, 0.55).cgColor)
for h in heights {
    let bar = NSBezierPath(roundedRect: NSRect(x: x, y: 512 - h / 2, width: w, height: h), xRadius: w / 2, yRadius: w / 2)
    ctx.saveGState(); bar.addClip()
    NSGradient(colors: [c(0xffffff), c(0xffe3f0)])!.draw(in: bar.bounds, angle: -90)
    ctx.restoreGState()
    x += w + gap
}
ctx.restoreGState()
// Hairline edge
let edge = NSBezierPath(roundedRect: tile.insetBy(dx: 1.5, dy: 1.5), xRadius: 184, yRadius: 184)
edge.lineWidth = 3; c(0xffffff, 0.22).setStroke(); edge.stroke()
NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
