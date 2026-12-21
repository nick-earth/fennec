import AppKit

/// Fennec's fennec: the smallest fox with the biggest ears, side-on and looking right like Giraffe's giraffe, its neck
/// running off the bottom of the tile. The menu bar shows its face from the front, where the ears say the most.
/// Drawn on the icon's 1024 tile, y down.
enum Art {
    static let name = "Fennec"
    static let palette = Palette(base: [150, 82, 136])       // plum, the desert just after sunset
    static let tileTop: CGFloat = 0.1, tileBottom: CGFloat = -0.14

    static let darkTile: (CGFloat, CGFloat) = (-0.68, -0.82)
    static func dark(_ a: CGFloat) -> CGFloat { a > 0 ? a * 0.72 : a * 0.65 }
    static func tintedGray(_ a: CGFloat) -> CGFloat { min(0.95, max(0.1, 0.36 + 0.6 * a)) }

    // MARK: The icon

    static let body = Shape.smooth([(190, 1100), (190, 1100), (232, 900), (268, 740), (330, 620), (440, 548), (560, 540), (650, 586), (722, 648),
                                    (806, 690), (858, 712), (866, 742), (838, 768), (756, 786), (672, 806), (626, 850), (632, 940), (668, 1100), (668, 1100)])
    /// The pale cheek, throat and chest.
    static let bib = Shape.smooth([(842, 766), (842, 766), (740, 752), (650, 742), (584, 770), (540, 840), (520, 950), (516, 1100), (516, 1100),
                                   (740, 1100), (740, 1100), (660, 900), (690, 800), (780, 782)]).intersection(body)
    static let farEar = Shape.smooth([(500, 580), (500, 580), (520, 400), (590, 250), (704, 130), (704, 130), (724, 290), (706, 450), (640, 600), (640, 600)])
    static let nearEar = Shape.smooth([(300, 690), (300, 690), (236, 560), (206, 400), (224, 240), (282, 92), (282, 92), (400, 200), (488, 350), (520, 490), (500, 600), (420, 660)])
    static let nearEarInside = Shape.smooth([(356, 630), (356, 630), (290, 520), (262, 400), (268, 280), (296, 186), (296, 186), (376, 280), (436, 390), (456, 500), (438, 580)])
    static let eye = Shape.oval(640, 660, 27, 30)
    static let nose = Shape.oval(848, 722, 28, 23, 20)

    static func iconParts() -> [Part] {
        [Part(name: "far-ear", path: farEar, tint: 0.46),
         Part(name: "body", path: body, tint: 0.68),
         Part(name: "bib", path: bib, tint: 0.92),
         Part(name: "near-ear", path: nearEar, tint: 0.8),
         Part(name: "near-ear-inside", path: nearEarInside, tint: 0.5),
         Part(name: "eye", path: eye, tint: -0.78),
         Part(name: "nose", path: nose, tint: -0.78)]
    }

    // MARK: Menu bar (one colour, like the system's own icons)

    static let barSize = CGSize(width: 24, height: 17)
    private static let face = Shape.smooth([(120, 168), (108, 158), (92, 136), (72, 118), (70, 96), (90, 80), (120, 76), (150, 80), (170, 96), (168, 118), (148, 136), (132, 158)])
    private static let ear = Shape.smooth([(128, 96), (128, 96), (132, 56), (152, 24), (186, 2), (186, 2), (194, 40), (186, 78), (164, 108), (164, 108)])
    private static let inside = Shape.smooth([(146, 82), (146, 82), (150, 58), (160, 42), (176, 26), (176, 26), (179, 46), (174, 66), (162, 86), (162, 86)])
    private static let eyes = [Shape.oval(98, 110, 8.5, 8.5), Shape.oval(142, 110, 8.5, 8.5)]
    /// A 240 × 170 drawing. `perk` is 1 with the ears up, listening, and 0 with them lying out to the sides.
    static func drawBar(_ c: CGContext, ink: CGColor, perk: CGFloat) {
        let turn = CGAffineTransform(translationX: 148, y: 100).rotated(by: (1 - perk) * 0.62).scaledBy(x: 1, y: 0.86 + 0.14 * perk).translatedBy(x: -148, y: -100)
        let mirror = CGAffineTransform(translationX: 240, y: 0).scaledBy(x: -1, y: 1)
        func both(_ p: CGPath) { let r = Shape.moved(p, turn); for ear in [r, Shape.moved(r, mirror)] { c.addPath(ear); c.fillPath() } }
        c.saveGState()
        c.scaleBy(x: barSize.width / 240, y: barSize.height / 170)
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        c.setFillColor(ink)
        both(ear)
        c.setBlendMode(.clear)
        both(inside)
        c.setBlendMode(.normal)
        c.addPath(face); c.fillPath()
        c.setBlendMode(.clear)
        for eye in eyes { c.addPath(eye); c.fillPath() }
        c.endTransparencyLayer()
        c.restoreGState()
    }
}
