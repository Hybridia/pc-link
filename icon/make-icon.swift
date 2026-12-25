// Draws the PC Link icon: a laptop and a monitor joined by a glowing link.
// Usage: swift make-icon.swift <output folder>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
func rgb(_ h: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}
func shadow(_ c: NSColor, _ blur: CGFloat, _ dy: CGFloat = 0) {
    let s = NSShadow(); s.shadowColor = c; s.shadowBlurRadius = blur; s.shadowOffset = NSSize(width: 0, height: dy); s.set()
}
func scoped(_ f: () -> Void) { NSGraphicsContext.saveGraphicsState(); f(); NSGraphicsContext.restoreGraphicsState() }

// Drawn on a 1024 grid; margin is the empty border around the tile.
func png(_ px: Int, margin: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let k = CGFloat(px) / 1024, z = (1024 - 2 * margin) / 824
    ctx.cgContext.scaleBy(x: k, y: k)
    ctx.cgContext.translateBy(x: 512, y: 512); ctx.cgContext.scaleBy(x: z, y: z); ctx.cgContext.translateBy(x: -512, y: -512)

    let tile = box(100, 100, 824, 824, 186)
    NSGradient(colors: [rgb(0x0B1B3F), rgb(0x1B4B8F), rgb(0x1FA6A0)])!.draw(in: tile, angle: 60)
    scoped {
        tile.addClip()
        NSGradient(colors: [rgb(0xFFFFFF, 0.20), rgb(0xFFFFFF, 0)])!.draw(in: NSRect(x: 100, y: 560, width: 824, height: 364), angle: -90)
    }
    let white = rgb(0xF6FAFF), screen = rgb(0x0E2348)
    // Monitor, upper right
    scoped {
        shadow(rgb(0x000000, 0.35), 34 * k, -14 * k)
        white.setFill()
        let m = box(500, 520, 334, 252, 34); m.append(box(642, 456, 50, 80, 4)); m.append(box(574, 436, 186, 34, 17)); m.fill()
    }
    screen.setFill(); box(526, 546, 282, 200, 16).fill()
    // Laptop, lower left
    scoped {
        shadow(rgb(0x000000, 0.35), 34 * k, -14 * k)
        white.setFill()
        let l = box(218, 280, 300, 212, 30); l.append(box(174, 244, 388, 44, 22)); l.fill()
    }
    screen.setFill(); box(242, 304, 252, 164, 14).fill()
    // Link
    let a = NSPoint(x: 368, y: 386), b = NSPoint(x: 667, y: 646)
    let link = NSBezierPath(); link.move(to: a)
    link.curve(to: b, controlPoint1: NSPoint(x: 368, y: 646), controlPoint2: NSPoint(x: 470, y: 646))
    link.lineWidth = 30; link.lineCapStyle = .round
    scoped { shadow(rgb(0x4DFFB0, 0.9), 40 * k); rgb(0x4DF0A0).setStroke(); link.stroke() }
    for p in [a, b] {
        scoped { shadow(rgb(0x4DFFB0, 0.9), 36 * k); rgb(0x4DF0A0).setFill(); NSBezierPath(ovalIn: NSRect(x: p.x - 44, y: p.y - 44, width: 88, height: 88)).fill() }
        white.setFill(); NSBezierPath(ovalIn: NSRect(x: p.x - 18, y: p.y - 18, width: 36, height: 36)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = out.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    try png(s, margin: 100).write(to: set.appendingPathComponent("icon_\(s)x\(s).png"))
    try png(s * 2, margin: 100).write(to: set.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
// Windows .ico holding PNG images
let sizes = [16, 24, 32, 48, 64, 128, 256], images = sizes.map { png($0, margin: 24) }
var ico = Data()
func le(_ v: Int, _ n: Int) { for i in 0..<n { ico.append(UInt8(v >> (8 * i) & 255)) } }
le(0, 2); le(1, 2); le(sizes.count, 2)
var offset = 6 + 16 * sizes.count
for (s, d) in zip(sizes, images) { le(s & 255, 1); le(s & 255, 1); le(0, 2); le(1, 2); le(32, 2); le(d.count, 4); le(offset, 4); offset += d.count }
images.forEach { ico.append($0) }
try ico.write(to: out.appendingPathComponent("PCLink.ico"))
