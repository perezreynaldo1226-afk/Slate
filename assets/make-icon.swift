// Draws Slate's icon (sketch option A: one big screen, three on deck, an amber live dot) into Slate.icns.
import AppKit
func png(_ px: Int, _ path: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024, k = 824 * s / 120, o = 100 * s
    // design is in a 120-pt top-down box; flip to AppKit's bottom-up
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: o + x * k, y: CGFloat(px) - o - (y + h) * k, width: w * k, height: h * k) }
    let c = NSColor.init(srgbRed:green:blue:alpha:)
    let card = NSBezierPath(roundedRect: r(0, 0, 120, 120), xRadius: 26 * k, yRadius: 26 * k)
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.45); sh.shadowBlurRadius = 20 * s; sh.shadowOffset = NSSize(width: 0, height: -10 * s); sh.set()
    c(0.07, 0.075, 0.09, 1).setFill(); card.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: c(0.165, 0.176, 0.208, 1), ending: c(0.07, 0.075, 0.09, 1))!.draw(in: card, angle: -70)
    c(1, 1, 1, 0.12).setStroke(); let edge = NSBezierPath(roundedRect: r(0.5, 0.5, 119, 119), xRadius: 25.5 * k, yRadius: 25.5 * k); edge.lineWidth = max(1, 1.5 * s); edge.stroke()
    func tile(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rad: CGFloat, _ col: NSColor) {
        col.setFill(); NSBezierPath(roundedRect: r(x, y, w, h), xRadius: rad * k, yRadius: rad * k).fill()
    }
    tile(22, 30, 50, 60, 9, c(0.953, 0.957, 0.965, 1))
    for y in [30, 51.5, 73] as [CGFloat] { tile(78, y, 20, 17, 5, c(0.42, 0.447, 0.502, 1)) }
    tile(31, 39, 10, 10, 5, c(1, 0.69, 0.125, 1))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
let dir = CommandLine.arguments[1]
for (n, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] { png(px, "\(dir)/icon_\(n).png") }
