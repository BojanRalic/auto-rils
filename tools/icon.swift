// Draws the app icon: swift tools/icon.swift <out.iconset>
// Three 9:16 frames, the front one with a copper sound wave: footage stacked to the rhythm of a voice.
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func rgb(_ v: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a) }
for (n, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: rep)!; NSGraphicsContext.current = g
    let c = g.cgContext, k = CGFloat(px) / 1024; c.scaleBy(x: k, y: k)
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ q: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: q, yRadius: q) }
    // Shadow offsets and blur ignore the transform, so they are scaled by hand.
    func shadow(_ y: CGFloat, _ blur: CGFloat, _ a: CGFloat) { c.setShadow(offset: CGSize(width: 0, height: -y * k), blur: blur * k, color: NSColor(white: 0, alpha: a).cgColor) }
    let base = r(100, 100, 824, 824, 186)
    c.saveGState(); shadow(12, 28, 0.35); rgb(0x1b1a1d).setFill(); base.fill(); c.restoreGState()
    NSGradient(starting: rgb(0x3a363b), ending: rgb(0x141316))!.draw(in: base, angle: -90)
    c.saveGState(); base.addClip()
    NSGradient(starting: rgb(0xe08a4a, 0.34), ending: rgb(0xe08a4a, 0))!.draw(fromCenter: NSPoint(x: 512, y: 470), radius: 0, toCenter: NSPoint(x: 512, y: 470), radius: 430, options: [])
    c.restoreGState()
    if px > 16 {
        for (side, tone) in [(-1.0, 0xb8693a), (1.0, 0x8b6fc4)] { // copper and violet, one per profile
            c.saveGState(); c.translateBy(x: 512, y: 300); c.rotate(by: -side * 0.23); c.translateBy(x: side * 118, y: -300)
            shadow(8, 26, 0.45); rgb(tone).setFill(); r(-150, 238, 300, 534, 50).fill(); c.restoreGState()
        }
    }
    c.saveGState(); shadow(14, 40, 0.5); rgb(0xf7f4f0).setFill(); r(342, 212, 340, 604, 58).fill(); c.restoreGState()
    NSGradient(starting: rgb(0xffffff), ending: rgb(0xe9e4de))!.draw(in: r(342, 212, 340, 604, 58), angle: -90)
    // Few, thick bars at small sizes, so the wave stays readable in the Dock and in lists.
    let bars: [CGFloat] = px <= 32 ? [170, 340, 220] : [120, 250, 370, 210, 300, 140], step: CGFloat = px <= 32 ? 84 : 44, w: CGFloat = px <= 32 ? 50 : 27
    for (i, h) in bars.enumerated() {
        let x = 512 + (CGFloat(i) - CGFloat(bars.count - 1) / 2) * step - w / 2
        NSGradient(starting: rgb(0xf0a060), ending: rgb(0xc4672c))!.draw(in: r(x, 514 - h / 2, w, h, w / 2), angle: -90)
    }
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(n).png"))
}
