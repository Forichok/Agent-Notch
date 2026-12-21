import SwiftUI
import NotchCore

enum ThemeArtwork { case panel, island, islandMuted, gallery }

/// The same print on the swatch and the live surface. Keep it independent of the session list and its clock.
struct ThemeIllustration: View, Equatable {
    let id: ThemeID
    let artwork: ThemeArtwork

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            // One swatch is about 106 × 56 points. Keep circles round on wider and taller canvases.
            let scale = min(size.height / 56, size.width / 96, 3.5)
            context.scaleBy(x: scale, y: scale)
            Illustration(g: context, w: size.width / scale, h: size.height / scale, scale: scale, mode: artwork).paint(id)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

private func line(_ points: CGPoint...) -> Path {
    var path = Path()
    path.addLines(points)
    return path
}

private func circle(_ center: CGPoint, _ r: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
}

private func blend(_ colors: [Color], _ from: CGPoint, _ to: CGPoint) -> GraphicsContext.Shading {
    .linearGradient(Gradient(colors: colors), startPoint: from, endPoint: to)
}

private struct Illustration {
    let g: GraphicsContext
    let w: CGFloat
    let h: CGFloat
    let scale: CGFloat
    let mode: ThemeArtwork

    private var field: Path { Path(CGRect(x: 0, y: 0, width: w, height: h)) }
    private var island: Bool { mode == .island || mode == .islandMuted }
    private var focus: CGFloat { island ? w * 0.71 : w * 0.65 }

    func paint(_ id: ThemeID) {
        let paper: UInt32
        switch id {
        case .aurora:      aurora();      paper = 0x091C2D
        case .kintsugi:    kintsugi();    paper = 0x1C1A18
        case .reef:        reef();        paper = 0x03263F
        case .risograph:   risograph();   paper = 0xFFF4DC
        case .cassette:    cassette();    paper = 0x262221
        case .sakura:      sakura();      paper = 0xFFF0EB
        case .observatory: observatory(); paper = 0x0F1935
        case .metro:       metro();       paper = 0xFBF6E8
        case .cathedral:   cathedral();   paper = 0x281632
        case .matcha:      matcha();      paper = 0xE9F1D8
        default: return
        }
        if mode != .gallery { wash(paper, id: id) }
    }

    /// Keep a full-colour bleed at the edges. On the island the subject sits between the two labels.
    private func wash(_ rgb: UInt32, id: ThemeID) {
        let x = min(0.17, 12 / (w * scale))
        let y = min(0.2, 8 / (h * scale))
        let color = pigment(rgb)
        var mask = g
        let stops: [Gradient.Stop] = [.init(color: .black.opacity(0.12), location: 0), .init(color: .black, location: x),
                                      .init(color: .black, location: 1 - x), .init(color: .black.opacity(0.12), location: 1)]
        mask.clipToLayer { layer in
            layer.fill(field, with: .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: p(w, 0)))
            if mode == .island {
                // IslandPreview reserves this gap for the drawing. Long labels and toasts use islandMuted.
                let sharp = id == .cassette || id == .cathedral
                layer.blendMode = .destinationOut
                layer.fill(field, with: .radialGradient(Gradient(colors: [.white, .clear]),
                                                       center: p(focus, h / 2), startRadius: w * (sharp ? 0.06 : 0.025),
                                                       endRadius: w * 0.09))
            }
        }
        let tint = color.opacity(mode == .islandMuted ? 0.84 : 0.89)
        let veil = Gradient(stops: [.init(color: color.opacity(0.08), location: 0), .init(color: tint, location: y),
                                    .init(color: tint, location: 1 - y), .init(color: color.opacity(0.08), location: 1)])
        mask.fill(field, with: .linearGradient(veil, startPoint: .zero, endPoint: p(0, h)))
    }

    private func sky(_ colors: Color...) {
        g.fill(field, with: blend(colors, .zero, p(0, h)))
    }

    private func stroke(_ path: Path, _ color: Color, _ width: CGFloat) {
        g.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private func dot(_ at: CGPoint, _ radius: CGFloat, _ color: Color) {
        g.fill(circle(at, radius), with: .color(color))
    }

    private func stars(_ ink: Color, height: CGFloat) {
        var path = Path()
        for i in 0..<76 {
            let at = p(w * CGFloat((i * 61) % 79) / 79, height * CGFloat((i * 17 + i * i) % 83) / 83)
            path.addPath(circle(at, i % 4 == 0 ? 0.55 : 0.28))
        }
        g.fill(path, with: .color(ink))
    }

    private func aurora() {
        sky(pigment(0x070E2B), pigment(0x152B54), pigment(0x268B96))
        stars(.white.opacity(0.75), height: h - 12)
        // Each curtain folds along a different arc. The sharp leading edge fades towards the zenith.
        for (dy, ink) in [(CGFloat(-8), pigment(0xAA70FF)), (0, pigment(0x48F9E2)), (4, pigment(0x92FFAD))] {
            var curtain = Path()
            curtain.move(to: p(-1, 21 + dy))
            curtain.addCurve(to: p(focus, 18 + dy), control1: p(focus * 0.55, -12 + dy), control2: p(focus - 24, 49 + dy))
            curtain.addCurve(to: p(w + 1, 29 + dy), control1: p(focus + 17, -4 + dy), control2: p(w - 18, 30 + dy))
            g.stroke(curtain, with: .color(ink.opacity(0.84)), lineWidth: 0.75)
            curtain.addLine(to: p(w + 1, -10))
            curtain.addLine(to: p(-1, -10))
            g.fill(curtain, with: blend([ink.opacity(0.04), ink.opacity(0.24), ink.opacity(0.73)], p(0, -5 + dy), p(0, 27 + dy)))
        }
        let peaks = line(p(0, h), p(0, h - 16), p(w * 0.13, h - 8), p(w * 0.21, h - 13),
                         p(w * 0.37, h - 5), p(focus - 12, h - 15), p(focus, h - 9), p(focus + 12, h - 21),
                         p(focus + 20, h - 15), p(w, h - 20), p(w, h))
        g.fill(peaks, with: .color(pigment(0x172753)))
        g.fill(line(p(focus, h - 9), p(focus + 12, h - 21), p(focus + 7, h - 12), p(focus + 7, h - 15)),
               with: .color(pigment(0x8AB4CF)))
        g.fill(line(p(0, h - 10), p(w * 0.19, h - 4), p(w * 0.3, h - 10), p(w * 0.52, h - 3),
                    p(w * 0.73, h - 6), p(w, h - 14), p(w, h), p(0, h)), with: .color(pigment(0x090F29)))
    }

    private func kintsugi() {
        sky(pigment(0x252327), pigment(0x101115))
        let joint = p(focus - 6, 0.52 * h)
        let a = p(focus + 8, 0.38 * h)
        let b = p(w * 0.26, 0.64 * h)
        let c = p(w * 0.38, 0.24 * h)
        let gold = blend([pigment(0xA25C1C), pigment(0xFFE7A3), pigment(0xB67A2F), pigment(0xFFF0BC), pigment(0xCB8F42)],
                         p(0, h), p(w, 0))
        let main = line(p(-1, h * 0.42), p(9, h * 0.51), p(14, h * 0.48), b, p(w * 0.31, h * 0.62),
                        p(w * 0.36, h * 0.68), p(focus - 17, h * 0.55), joint, p(focus - 3, h * 0.41),
                        a, p(focus + 17, h * 0.28), p(w - 6, h * 0.29), p(w + 2, h * 0.16))
        var shard = main
        shard.addLine(to: p(w + 2, h))
        shard.addLine(to: p(0, h))
        g.fill(shard, with: blend([pigment(0x3A393A), pigment(0x18161A)], .zero, p(w, h)))
        g.fill(line(b, p(w * 0.18, h), p(0, h), p(0, h * 0.78)), with: .color(pigment(0x16171B)))
        var veins = line(joint, p(focus - 11, 0.42 * h), c, p(w * 0.35, h * 0.13), p(w * 0.29, -1))
        veins.addPath(line(c, p(w * 0.21, 0.3 * h), p(w * 0.17, h * 0.25), p(-1, 0.27 * h)))
        veins.addPath(line(b, p(w * 0.24, h * 0.74), p(w * 0.21, h * 0.78), p(w * 0.18, h + 1)))
        veins.addPath(line(a, p(focus + 4, h * 0.18), p(focus + 9, h * 0.13), p(focus + 6, -1)))
        veins.addPath(line(joint, p(focus + 9, h * 0.66), p(focus + 10, h * 0.75), p(w - 8, h + 1)))
        veins.addPath(line(p(focus + 10, h * 0.75), p(w - 13, h * 0.64), p(w + 1, h * 0.7)))
        g.stroke(main, with: gold, lineWidth: 1.8)
        g.stroke(veins, with: gold, lineWidth: 0.85)
        g.fill(line(p(focus - 11, h * 0.5), joint, p(focus - 3, h * 0.41), p(focus + 1, h * 0.58)), with: gold)
        for i in 1...17 {
            let offset = CGFloat(i)
            dot(p(joint.x + sin(offset * 21) * offset, joint.y + cos(offset * 8) * offset * 0.6),
                i % 4 == 0 ? 0.8 : 0.4, pigment(0xE1BC76))
        }
    }

    private func reef() {
        sky(pigment(0x10BAC3), pigment(0x075986), pigment(0x071842))
        let light = pigment(0xA8FFFF)
        var rays = Path()
        for x: CGFloat in [0.19, 0.32, 0.35, 0.43, 0.79, 0.84] {
            rays.addPath(line(p(w * x, 0), p(w * x + 5, 0), p(w * x - 12, 41), p(w * x - 24, 41)))
        }
        g.fill(rays, with: blend([light.opacity(0.48), .clear], .zero, p(0, 40)))
        stars(light.opacity(0.58), height: h)
        for (x, y, size) in [(focus - 18, h / 2 - 7, CGFloat(1)), (focus - 5, h / 2, 0.72), (focus + 4, h / 2 - 10, 0.51)] {
            let fish = Path(ellipseIn: CGRect(x: x, y: y, width: 10 * size, height: 5 * size))
            g.fill(fish, with: .color(pigment(0xFFD87D)))
            g.fill(line(p(x + size, y + 2.5 * size), p(x - 4 * size, y), p(x - 4 * size, y + 5 * size)),
                   with: .color(pigment(0xFF917C)))
            dot(p(x + size * 8, y + size * 2), size * 0.7, pigment(0x1C2850))
        }
        for (x, zoom, color) in [(CGFloat(20), -0.75, pigment(0x14A8A7)), (w - 8, 1.18, pigment(0xF76672)),
                                  (CGFloat(6), -1.35, pigment(0xFE9179)), (w - 30, 0.65, pigment(0x45E6CE))] {
            var coral = line(p(0, 1), p(-3, -9), p(-1, -15), p(-2, -25))
            coral.addPath(line(p(-2, -7), p(-9, -12), p(-9, -20)))
            coral.addPath(line(p(-9, -13), p(-14, -15), p(-15, -20)))
            coral.addPath(line(p(-1, -16), p(5, -20), p(6, -28)))
            coral.addPath(line(p(-1, -19), p(-5, -22), p(-6, -26)))
            let t = CGAffineTransform(translationX: x, y: h).scaledBy(x: zoom, y: abs(zoom))
            stroke(coral.applying(t), color, 2.65 * abs(zoom))
        }
        for x: CGFloat in [0.2, 0.26, 0.83, 0.81] {
            stroke(circle(p(w * x, 13 + 8 * sin(x * 31)), x < 0.5 ? 2 : 1.4), light.opacity(0.8), 0.6)
        }
    }

    private func risograph() {
        let blue = pigment(0x203FAF), red = pigment(0xED166B), orange = pigment(0xFF721F)
        sky(pigment(0xFFF4D9))
        dot(p(focus, 21), 17, orange)
        dot(p(focus - 6, 24), 14, red.opacity(0.74))
        let hill = line(p(w * 0.16, h), p(focus + 9, h - 29), p(w - 12, h - 16), p(w, h - 21), p(w, h))
        g.fill(hill, with: .color(blue.opacity(0.95)))
        g.fill(line(p(0, h - 21), p(18, h - 33), p(focus + 25, h), p(0, h)), with: .color(red.opacity(0.86)))
        var dots = Path()
        for row in 0..<18 {
            for col in 0..<(21 - row) {
                let x = CGFloat(col) * 2.7 + CGFloat(row % 2) * 1.35
                let y = CGFloat(row) * 2.7
                dots.addPath(circle(p(x, y), 1.27 - CGFloat(row + col) * 0.046))
            }
        }
        g.fill(dots, with: .color(blue))
        var lines = Path()
        for i in 0...6 {
            let x = focus + 2 + CGFloat(i) * 5
            lines.addPath(line(p(x, h), p(x + 25, h - 22)))
        }
        stroke(lines, pigment(0xFFEB93), 1.1)
    }

    private func cassette() {
        let black = pigment(0x141314), cream = pigment(0xFFE0A1)
        sky(pigment(0x403C39), black)
        for (index, color) in [0xFFD17A, 0xFF8836, 0xEC4227].enumerated() {
            let y = h * 0.53 + CGFloat(index) * 4
            stroke(line(p(0, y - 14), p(w * 0.32, y - 14), p(w * 0.32 + 14, y), p(w, y)), pigment(UInt32(color)), 4.1)
        }
        let x = island ? focus : w / 2
        let box = Path(roundedRect: CGRect(x: x - 36, y: h / 2 - 14, width: 72, height: 28), cornerRadius: 6)
        g.fill(box, with: .color(black))
        stroke(box, cream, 1)
        for sign: CGFloat in [-1, 1] {
            let c = p(x + sign * 21, h / 2)
            dot(c, 11, pigment(0x48322B))
            dot(c, 8.3, cream)
            dot(c, 6.4, black)
            for i in 0..<6 {
                let angle = CGFloat(i) * .pi / 3
                dot(p(c.x + 5.9 * cos(angle), c.y + 5.9 * sin(angle)), 1.6, cream)
            }
        }
        let tape = Path(roundedRect: CGRect(x: x - 8, y: h / 2 - 5, width: 16, height: 10), cornerRadius: 1.5)
        g.fill(tape, with: blend([pigment(0x935335), pigment(0xE38446), pigment(0x6B3426)], p(x - 8, 0), p(x + 8, 0)))
        for i in -3...3 {
            let xx = x + CGFloat(i) * 2.2
            stroke(line(p(xx, h / 2 - 4), p(xx, h / 2 - (i == 0 ? 0 : 2))), cream, 0.6)
        }
        for dx in [CGFloat(7), w - 7] {
            for dy in [CGFloat(7), h - 7] {
                dot(p(dx, dy), 2.6, black)
                stroke(line(p(dx - 1, dy + 1), p(dx + 1, dy - 1)), cream.opacity(0.76), 0.8)
            }
        }
        stroke(line(p(x - 22, h - 6), p(x + 22, h - 6)), cream.opacity(0.4), 1)
    }

    private func sakura() {
        sky(pigment(0xFFD9DB), pigment(0xFFF4E4), pigment(0xF9BDC8))
        let branch = pigment(0x6B3844)
        let sun = island ? focus : w * 0.63
        dot(p(sun, h * 0.53), 17, pigment(0xF67772))
        let x = island ? focus - 14 : w * 0.3
        stroke(line(p(-2, h - 4), p(x - 16, 29), p(x - 4, 25), p(x + 4, 15), p(x + 29, 6)), branch, 2.4)
        stroke(line(p(x - 16, 29), p(x - 19, 17), p(x - 10, 4)), branch, 1.4)
        stroke(line(p(x - 4, 25), p(x + 8, 24), p(x + 16, 31)), branch, 1.2)
        stroke(line(p(w, h - 18), p(w - 18, h - 9), p(w - 42, h - 5)), branch, 1.9)
        var petal = Path()
        petal.move(to: .zero)
        petal.addCurve(to: p(-0.9, -6.8), control1: p(-2.8, -1.6), control2: p(-3.2, -5.9))
        petal.addLine(to: p(0, -5.5))
        petal.addLine(to: p(0.9, -6.8))
        petal.addCurve(to: .zero, control1: p(3.2, -5.9), control2: p(2.8, -1.6))
        for (c, size) in [(p(x - 16, 25), 1.05), (p(x - 10, 12), 0.8), (p(x + 2, 15), 1.4),
                          (p(x + 13, 30), 0.94), (p(x + 20, 9), 0.71), (p(w - 22, h - 10), 0.95),
                          (p(w - 8, h - 18), 1.26), (p(w - 36, h - 6), 0.64)] {
            var blossom = Path()
            for i in 0..<5 {
                let t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: CGFloat(i) * .pi / 2.5).scaledBy(x: size, y: size)
                blossom.addPath(petal.applying(t))
            }
            g.fill(blossom, with: blend([pigment(0xFFFCF1), pigment(0xFFAEC2)], p(c.x, c.y - 5), p(c.x, c.y + 6)))
            stroke(blossom, pigment(0xD44875), 0.5)
            dot(c, 1.64 * size, pigment(0xBA305C))
            dot(c, 0.75 * size, pigment(0xFFE2A4))
        }
        for i in 0..<8 {
            let at = p(w * CGFloat(i * 5 % 9) / 9 + 4, h * (0.53 + 0.3 * sin(CGFloat(i) * 4)))
            let t = CGAffineTransform(translationX: at.x, y: at.y).rotated(by: CGFloat(i) * 0.75).scaledBy(x: 0.67, y: 0.52)
            g.fill(petal.applying(t), with: .color(pigment(0xEE5A85, 0.85)))
        }
    }

    private func observatory() {
        sky(pigment(0x070D26), pigment(0x1C3272), pigment(0x815975))
        stars(.white.opacity(0.75), height: h)
        let gold = pigment(0xFFD988)
        let c = p(focus, h * 0.47)
        for radius: CGFloat in [18, 30, 44] {
            stroke(circle(c, radius), gold.opacity(0.44), 0.42)
        }
        let points = [p(c.x - 56, c.y + 7), p(c.x - 45, c.y - 6), p(c.x - 36, c.y - 8),
                      p(c.x - 26, c.y - 15), p(c.x - 20, c.y - 8), p(c.x - 9, c.y - 11), p(c.x - 7, c.y - 19)]
        var trail = Path()
        trail.addLines(points + [points[3]])
        stroke(trail, gold.opacity(0.85), 0.65)
        for at in points {
            dot(at, 1.4, .white)
            dot(at, 3.2, gold.opacity(0.18))
        }
        let planet = circle(c, 11)
        g.fill(planet, with: blend([pigment(0xFFEAAB), pigment(0xF9AC76), pigment(0x834A76)], p(c.x - 3, c.y - 9), p(c.x + 3, c.y + 10)))
        var orbit = Path()
        orbit.addArc(center: .zero, radius: 21, startAngle: .degrees(-60), endAngle: .degrees(240), clockwise: false)
        orbit = orbit.applying(CGAffineTransform(translationX: c.x, y: c.y).rotated(by: -0.38).scaledBy(x: 1, y: 0.215))
        stroke(orbit, gold, 1.6)
        stroke(orbit, pigment(0xA56D6D), 0.45)
        for at in [p(w - 11, h - 16), p(12, 8), p(w * 0.34, h - 11)] {
            g.fill(line(p(at.x, at.y - 4), p(at.x + 1, at.y - 1), p(at.x + 3, at.y), p(at.x + 1, at.y + 1),
                        p(at.x, at.y + 4), p(at.x - 1, at.y + 1), p(at.x - 3, at.y), p(at.x - 1, at.y - 1)), with: .color(gold))
        }
    }

    private func metro() {
        let paper = pigment(0xFFFAE9)
        sky(paper)
        let x = island ? focus : w * 0.53
        let y = h / 2
        let hub = p(x, y)
        let west = p(x - 26, y)
        let east = p(x + 14, y - 14)
        let south = p(x + 12, y + 12)
        stroke(line(p(0, y - 14), p(x - 40, y - 14), west, hub, east, p(w, y - 14)), pigment(0xE74330), 4.2)
        stroke(line(p(x - 13, 0), p(x - 13, y - 13), hub, south, p(x + 18, y + 18), p(w, y + 18)), pigment(0x0873C8), 4.2)
        stroke(line(p(-1, h - 9), p(x - 35, h - 9), p(x - 26, h - 18), west,
                    p(x - 26, 13), p(x - 39, 0)), pigment(0x00A476), 4.2)
        stroke(line(p(x + 31, 0), p(x + 31, y - 7), south, p(x - 3, y + 12),
                    p(x - 19, y + 28), p(x - 19, h)), pigment(0xFFAC15), 4.2)
        let transfers = [west, hub, south, p(x + 31, y - 14)]
        for at in transfers + [p(10, y - 14), p(x - 13, 8), p(w - 11, y + 18), p(x - 10, y),
                               p(x - 26, 13), p(x - 39, h - 9), east] {
            let transfer = transfers.contains(at)
            dot(at, transfer ? 4.5 : 2.8, pigment(0x152B46))
            dot(at, transfer ? 2.9 : 1.5, paper)
        }
    }

    private func cathedral() {
        let lead = pigment(0x160D28)
        let glass = [pigment(0xE94A76), pigment(0x7137BD), pigment(0x126BC0), pigment(0x24BFA9)]
        sky(lead)
        let c = p(island ? focus : w * 0.5, h * 0.5)
        for i in 0..<12 {
            let angle = CGFloat(i) * .pi / 6
            let t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: angle)
            let shard = line(.zero, p(-0.26795 * w, -w), p(0.26795 * w, -w)).applying(t)
            g.fill(shard, with: blend([glass[i % 4], lead], c, p(0, -70).applying(t)))
            stroke(shard, lead, 1.4)
            let jewel = line(p(0, -26), p(4, -33), p(0, -41), p(-4, -33), p(0, -26)).applying(t)
            g.fill(jewel, with: .color(pigment(0xFFBD4F)))
            stroke(jewel, lead, 1.3)
        }
        dot(c, 26, lead)
        stroke(circle(c, 24), pigment(0xFBD085), 1.1)
        for i in 0..<12 {
            let t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: CGFloat(i) * .pi / 6)
            var rose = Path()
            rose.move(to: p(0, -5))
            rose.addCurve(to: p(0, -22.5), control1: p(-3, -13), control2: p(-7, -16))
            rose.addCurve(to: p(0, -5), control1: p(7, -16), control2: p(3, -13))
            let colors = i % 2 == 0 ? [pigment(0xFFB63D), pigment(0xE22D8A)] : [pigment(0x66F4D6), pigment(0x3A57F6)]
            g.fill(rose.applying(t), with: blend(colors, p(0, -22.5).applying(t), p(0, -6).applying(t)))
        }
        dot(c, 6, lead)
        dot(c, 5, pigment(0xFFD063))
        dot(c, 3.2, pigment(0xED4076))
    }

    private func matcha() {
        sky(pigment(0xCBDEAA), pigment(0xFFF3C9))
        dot(p(focus, h - 38), 11, pigment(0xFFAD54))
        let colors: [UInt32] = [0x95BE83, 0x5FA37C, 0x287B63, 0x155B4C, 0x103C36]
        for (i, fill) in colors.enumerated() {
            let y = h - 32 + CGFloat(i) * 7
            let direction: CGFloat = i % 2 == 0 ? 1 : -1
            var hill = Path()
            hill.move(to: p(-1, y - 9 * direction))
            let x = island ? focus : w * 0.45
            hill.addCurve(to: p(x, y), control1: p(x * 0.28, y - 12 * direction),
                          control2: p(x - 21, y - 12 * direction))
            hill.addCurve(to: p(w + 1, y + 10 * direction), control1: p(x + 21, y + 12 * direction),
                          control2: p(w - 11, y + 13 * direction))
            hill.addLine(to: p(w + 1, h + 18))
            hill.addLine(to: p(-1, h + 18))
            g.fill(hill, with: .color(pigment(fill)))
            if i > 0 {
                for j: CGFloat in [1.5, 3.7, 6.4] {
                    stroke(hill.applying(CGAffineTransform(translationX: 0, y: j)), pigment(0xD6EE97, 0.52), 0.55)
                }
            }
        }
        for (x, y) in [(focus - 25, CGFloat(10)), (focus - 17, 7), (focus + 17, 16)] {
            stroke(line(p(x - 3, y - 1), p(x, y + 0.4), p(x + 2.5, y - 1.4)), pigment(0x2F5947), 0.75)
        }
    }
}
