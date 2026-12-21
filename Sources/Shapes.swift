import AppKit

/// Shared drawing helpers, for the same flat, tinted style as Giraffe and Meerkat.
enum Shape {
    /// A smooth closed outline through the points (Catmull-Rom). A point given twice makes a sharp corner there.
    static func smooth(_ q: [(CGFloat, CGFloat)]) -> CGPath {
        let pts = q.map { CGPoint(x: $0.0, y: $0.1) }, n = pts.count, m = CGMutablePath()
        m.move(to: pts[0])
        for i in 0..<n {
            let p0 = pts[(i - 1 + n) % n], p1 = pts[i], p2 = pts[(i + 1) % n], p3 = pts[(i + 2) % n]
            if p1 == p2 { continue }
            let c1 = p1 == p0 ? p1 : CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = p2 == p3 ? p2 : CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            m.addCurve(to: p2, control1: c1, control2: c2)
        }
        m.closeSubpath()
        return m
    }
    /// A smooth open line through the points, as a filled shape `width` wide with round ends (legs, tails).
    static func limb(_ q: [(CGFloat, CGFloat)], _ width: CGFloat) -> CGPath {
        let pts = q.map { CGPoint(x: $0.0, y: $0.1) }, n = pts.count, m = CGMutablePath()
        m.move(to: pts[0])
        for i in 0..<(n - 1) {
            let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, n - 1)]
            m.addCurve(to: p2, control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                       control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
        }
        return m.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4)
    }
    static func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ degrees: CGFloat = 0) -> CGPath {
        var t = CGAffineTransform(translationX: x, y: y).rotated(by: degrees * .pi / 180)
        return CGPath(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2), transform: &t)
    }
    static func moved(_ path: CGPath, _ t: CGAffineTransform) -> CGPath { var t = t; return path.copy(using: &t)! }
    static func union(_ paths: [CGPath]) -> CGPath { paths.dropFirst().reduce(paths[0]) { $0.union($1) } }
}

/// One colour moved towards white (above 0) or black (below 0), like Meerkat's `tint`.
struct Palette {
    let base: [CGFloat]   // 0...255
    func tint(_ a: CGFloat) -> CGColor {
        let c = base.map { v in (a >= 0 ? v + (255 - v) * min(a, 1) : v * (1 + max(a, -1))) / 255 }
        return CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
    }
    var swiftUI: (CGFloat) -> NSColor { { NSColor(cgColor: tint($0))! } }
}

/// One flat piece of an icon: one shape in one colour, given as how far it sits from the base colour.
struct Part { let name: String; let path: CGPath; let tint: CGFloat }

/// An icon look (light, dark or tinted), as macOS 26 shows them.
struct Look {
    let tile: (CGColor, CGColor)
    let color: (CGFloat) -> CGColor
    static func light(_ p: Palette, top: CGFloat, bottom: CGFloat) -> Look { Look(tile: (p.tint(top), p.tint(bottom)), color: p.tint) }
    static func dark(_ p: Palette) -> Look { Look(tile: (p.tint(-0.6), p.tint(-0.78)), color: { p.tint($0 * 0.8 - 0.36) }) }
    static let tinted = Look(tile: (CGColor(gray: 0.23, alpha: 1), CGColor(gray: 0.1, alpha: 1)),
                             color: { CGColor(gray: min(1, max(0.12, 0.3 + 0.62 * ($0 + 0.7) / 1.68)), alpha: 1) })
}

/// The icon in a context `size` pixels square with y down, on Giraffe's grid: a 1024 canvas with the tile in the
/// 824 square in the middle, the parts drawn on the tile's own 1024 square.
func drawIcon(_ c: CGContext, size: CGFloat, parts: [Part], look: Look) {
    c.saveGState()
    c.scaleBy(x: size / 1024, y: size / 1024)
    c.translateBy(x: 100, y: 100)
    c.scaleBy(x: 824.0 / 1024, y: 824.0 / 1024)
    c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1024, height: 1024), cornerWidth: 231, cornerHeight: 231, transform: nil))
    c.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [look.tile.0, look.tile.1] as CFArray, locations: nil)!
    c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 1024), options: [])
    for part in parts { c.setFillColor(look.color(part.tint)); c.addPath(part.path); c.fillPath() }
    c.restoreGState()
}

/// A y-down NSImage drawn by `body`.
func picture(_ size: CGSize, template: Bool = false, _ body: @escaping (CGContext) -> Void) -> NSImage {
    let image = NSImage(size: size, flipped: true) { _ in
        guard let c = NSGraphicsContext.current?.cgContext else { return false }
        body(c); return true
    }
    image.isTemplate = template
    return image
}
