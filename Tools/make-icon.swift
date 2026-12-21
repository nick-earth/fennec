import AppKit

@main struct MakeIcon {
    static func main() throws {
        // make-icon glyph <png>: the menu bar face in black, 1024 pixels wide, for Tools/dmg/make-volume-icon.py
        if CommandLine.arguments[1] == "glyph" {
            let zoom = 1024 / Art.barSize.width
            let c = CGContext(data: nil, width: 1024, height: Int(Art.barSize.height * zoom), bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.translateBy(x: 0, y: CGFloat(c.height)); c.scaleBy(x: zoom, y: -zoom)
            Art.drawBar(c, ink: CGColor(gray: 0, alpha: 1), perk: 1)
            return try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
                .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
        // make-icon layers <Fennec.icon>: the icon as an Icon Composer file, one layer per piece, each with its light,
        // dark and tinted colour, for actool to build the icon macOS 26 shows in light, dark and tinted mode.
        if CommandLine.arguments[1] == "layers" { return try writeLayers(CommandLine.arguments[2]) }
        // make-icon themes <png>: the light, dark and tinted icons side by side, to check the colours.
        if CommandLine.arguments[1] == "themes" {
            let c = CGContext(data: nil, width: 1536, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.translateBy(x: 0, y: 512); c.scaleBy(x: 1, y: -1)
            for (i, theme) in Theme.all.enumerated() {
                c.saveGState(); c.translateBy(x: CGFloat(i) * 512, y: 0)
                drawIcon(c, size: 512, parts: Art.iconParts(), look: Look(tile: (theme.tile.top, theme.tile.bottom), color: theme.color))
                c.restoreGState()
            }
            return try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
                .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        // No 16 or 32 point versions: macOS sets those on a grey plate, but scales the larger ones down cleanly.
        for (points, scale) in [(128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
            let px = points * scale
            let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.translateBy(x: 0, y: CGFloat(px)); c.scaleBy(x: 1, y: -1)
            drawIcon(c, size: CGFloat(px), parts: Art.iconParts(), look: Look(tile: (Theme.light.tile.top, Theme.light.tile.bottom), color: Theme.light.color))
            let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
            try png.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
        }
    }
}

/// The icon in each of macOS 26's looks. Light is the icon as drawn. Dark keeps the pieces in the same order of
/// lightness on a deep plum tile. Tinted is the same in greys, which macOS colours with the tint someone picked.
struct Theme {
    let tile: (top: CGColor, bottom: CGColor)
    let color: (CGFloat) -> CGColor
    static let light = Theme(tile: (Art.palette.tint(Art.tileTop), Art.palette.tint(Art.tileBottom)), color: Art.palette.tint)
    static let dark = Theme(tile: (Art.palette.tint(Art.darkTile.0), Art.palette.tint(Art.darkTile.1)), color: { Art.palette.tint(Art.dark($0)) })
    static let tinted = Theme(tile: (CGColor(gray: 0.23, alpha: 1), CGColor(gray: 0.1, alpha: 1)),
                              color: { CGColor(gray: Art.tintedGray($0), alpha: 1) })
    static let all = [light, dark, tinted]
}

/// Writes <dir>/icon.json and <dir>/Assets/*.svg. The canvas is the tile itself (macOS adds the corners and margin),
/// which is the 1024 square Art draws the icon on.
func writeLayers(_ dir: String) throws {
    func hex(_ c: CGColor) -> String {
        let s = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)!.components!
        let rgb = s.count >= 3 ? Array(s.prefix(3)) : [s[0], s[0], s[0]]
        return String(format: "srgb:%.5f,%.5f,%.5f,1.00000", rgb[0], rgb[1], rgb[2])
    }
    func svgColor(_ c: CGColor) -> String {
        let s = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)!.components!
        return String(format: "#%02X%02X%02X", Int((s[0] * 255).rounded()), Int((s[1] * 255).rounded()), Int((s[2] * 255).rounded()))
    }
    func svg(_ path: CGPath, _ fill: CGColor) -> String {
        var d = ""
        func n(_ v: CGFloat) -> String { String(format: "%.2f", v) }
        path.applyWithBlock { e in
            let q = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: d += "M\(n(q[0].x)) \(n(q[0].y))"
            case .addLineToPoint: d += "L\(n(q[0].x)) \(n(q[0].y))"
            case .addQuadCurveToPoint: d += "Q\(n(q[0].x)) \(n(q[0].y)) \(n(q[1].x)) \(n(q[1].y))"
            case .addCurveToPoint: d += "C\(n(q[0].x)) \(n(q[0].y)) \(n(q[1].x)) \(n(q[1].y)) \(n(q[2].x)) \(n(q[2].y))"
            case .closeSubpath: d += "Z"
            @unknown default: break
            }
        }
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1024\" height=\"1024\" viewBox=\"0 0 1024 1024\">\n<path d=\"\(d)\" fill=\"\(svgColor(fill))\"/>\n</svg>\n"
    }
    func versions(_ pick: (Theme) -> Any) -> [[String: Any]] {
        [["value": pick(.light)], ["appearance": "dark", "value": pick(.dark)], ["appearance": "tinted", "value": pick(.tinted)]]
    }
    try FileManager.default.createDirectory(atPath: dir + "/Assets", withIntermediateDirectories: true)
    for part in Art.iconParts() { try svg(part.path, Art.palette.tint(part.tint)).write(toFile: "\(dir)/Assets/\(part.name).svg", atomically: true, encoding: .utf8) }
    let doc: [String: Any] = [
        "fill-specializations": versions { ["linear-gradient": [hex($0.tile.top), hex($0.tile.bottom)],
                                            "orientation": ["start": ["x": 0.5, "y": 0], "stop": ["x": 0.5, "y": 1]]] },
        "groups": [[
            "layers": Art.iconParts().reversed().map { part -> [String: Any] in           // front first
                ["name": part.name, "image-name": part.name + ".svg", "glass": false,
                 "fill-specializations": versions { ["solid": hex($0.color(part.tint))] }] },
            "shadow": ["kind": "neutral", "opacity": 0], "translucency": ["enabled": false, "value": 0]] as [String: Any]],
        "supported-platforms": ["squares": ["macOS"]]]
    try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        .write(to: URL(fileURLWithPath: dir + "/icon.json"))
}
