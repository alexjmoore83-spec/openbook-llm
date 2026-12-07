import AppKit

// Draws the OpenBook LLM icon: an open book on a deep indigo-to-teal tile, with a warm glow and a spark.
let out = CommandLine.arguments[1]
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let cs = CGColorSpaceCreateDeviceRGB()
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }

let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: c(0, 0, 0, 0.35))
ctx.addPath(tile); ctx.setFillColor(c(0, 0, 0)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tile); ctx.clip()
let bg = CGGradient(colorsSpace: cs, colors: [c(0.08, 0.09, 0.27), c(0.20, 0.22, 0.62), c(0.07, 0.55, 0.60)] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 160, y: 924), end: CGPoint(x: 880, y: 100), options: [])
let glow = CGGradient(colorsSpace: cs, colors: [c(1.0, 0.80, 0.42, 0.55), c(1.0, 0.80, 0.42, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 640), startRadius: 0, endCenter: CGPoint(x: 512, y: 640), endRadius: 360, options: [])
ctx.restoreGState()

// Book cover (gold) under the pages
func pagePath(left: Bool, inset: CGFloat, lift: CGFloat) -> CGPath {
    let s: CGFloat = left ? -1 : 1
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 512, y: 300 - lift))
    p.addCurve(to: CGPoint(x: 512 + s * (268 + inset), y: 350 - lift),
               control1: CGPoint(x: 512 + s * 90, y: 340 - lift), control2: CGPoint(x: 512 + s * 180, y: 330 - lift))
    p.addLine(to: CGPoint(x: 512 + s * (268 + inset), y: 650 + inset - lift))
    p.addCurve(to: CGPoint(x: 512, y: 610 - lift),
               control1: CGPoint(x: 512 + s * 180, y: 668 + inset - lift), control2: CGPoint(x: 512 + s * 80, y: 660 - lift))
    p.closeSubpath()
    return p
}
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 26, color: c(0, 0, 0, 0.35))
for left in [true, false] {
    ctx.addPath(pagePath(left: left, inset: 18, lift: 26))
}
ctx.setFillColor(c(0.93, 0.67, 0.24)); ctx.fillPath()
ctx.restoreGState()

// Pages
for left in [true, false] {
    ctx.saveGState()
    ctx.addPath(pagePath(left: left, inset: 0, lift: 0)); ctx.clip()
    let pg = CGGradient(colorsSpace: cs, colors: [c(1, 1, 1), c(0.90, 0.91, 0.98)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(pg, start: CGPoint(x: left ? 250 : 774, y: 650), end: CGPoint(x: 512, y: 320), options: [])
    // text lines
    ctx.setStrokeColor(c(0.36, 0.40, 0.66, 0.35)); ctx.setLineWidth(9); ctx.setLineCap(.round)
    for i in 0..<5 {
        let y: CGFloat = 575 - CGFloat(i) * 46
        let x1: CGFloat = left ? 300 : 560
        let x2: CGFloat = left ? 462 : 724 - (i == 4 ? 70 : 0)
        ctx.move(to: CGPoint(x: x1, y: y + (left ? 6 : -2))); ctx.addLine(to: CGPoint(x: x2, y: y + (left ? -2 : 6)))
    }
    ctx.strokePath()
    ctx.restoreGState()
}
// Spine shadow
ctx.saveGState()
let spine = CGGradient(colorsSpace: cs, colors: [c(0.2, 0.2, 0.4, 0), c(0.2, 0.2, 0.4, 0.28), c(0.2, 0.2, 0.4, 0)] as CFArray, locations: [0, 0.5, 1])!
ctx.addRect(CGRect(x: 482, y: 300, width: 60, height: 320)); ctx.clip()
ctx.drawLinearGradient(spine, start: CGPoint(x: 482, y: 0), end: CGPoint(x: 542, y: 0), options: [])
ctx.restoreGState()

// Spark rising from the book
func star(_ center: CGPoint, _ r: CGFloat) -> CGPath {
    let p = CGMutablePath(); let k: CGFloat = 0.18
    p.move(to: CGPoint(x: center.x, y: center.y + r))
    p.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: CGPoint(x: center.x + r * k, y: center.y + r * k))
    p.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: CGPoint(x: center.x + r * k, y: center.y - r * k))
    p.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: CGPoint(x: center.x - r * k, y: center.y - r * k))
    p.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: CGPoint(x: center.x - r * k, y: center.y + r * k))
    p.closeSubpath(); return p
}
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 30, color: c(1, 0.85, 0.45, 0.95))
ctx.setFillColor(c(1, 0.93, 0.70))
ctx.addPath(star(CGPoint(x: 512, y: 770), 92)); ctx.fillPath()
ctx.setFillColor(c(1, 0.86, 0.50))
ctx.addPath(star(CGPoint(x: 650, y: 740), 34)); ctx.fillPath()
ctx.addPath(star(CGPoint(x: 380, y: 728), 24)); ctx.fillPath()
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("icon ok")
