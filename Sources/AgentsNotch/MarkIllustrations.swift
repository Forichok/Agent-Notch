import SwiftUI
import NotchCore

/// Small vector illustrations on a 24-unit grid. Each vendor has its own silhouette.
enum IllustratedMotif: String {
    case aurora, kintsugi, reef, risograph, cassette, sakura, observatory, metro, cathedral, matcha

    init?(_ theme: ThemeID) { self.init(rawValue: theme.rawValue) }

    var moves: Bool {
        switch self {
        case .aurora, .reef, .cassette, .observatory: true
        default: false
        }
    }
}

struct IllustratedMark: View {
    let motif: IllustratedMotif
    let vendor: Vendor
    let state: AgentState
    let light: Bool
    let darkSurface: Bool
    let secondFrame: Bool

    var body: some View {
        Canvas { context, size in
            var scaled = context
            scaled.scaleBy(x: size.width / 24, y: size.height / 24)
            let art = MarkDrawing(ctx: scaled, vendor: vendor, light: light, dark: darkSurface, tick: secondFrame)
            var figure = art
            if state == .done { figure.ctx.opacity = 0.65 }
            if state == .working || size.width > 7 {
                switch motif {
                case .aurora: figure.aurora()
                case .kintsugi: figure.kintsugi()
                case .reef: figure.reef()
                case .risograph: figure.risograph()
                case .cassette: figure.cassette()
                case .sakura: figure.sakura()
                case .observatory: figure.observatory()
                case .metro: figure.metro()
                case .cathedral: figure.cathedral()
                case .matcha: figure.matcha()
                }
            }
            art.status(state, small: size.width <= 7)
        }
    }
}

private typealias Vertex = (CGFloat, CGFloat)

private func point(_ v: Vertex) -> CGPoint { CGPoint(x: v.0, y: v.1) }

private func polygon(_ points: [Vertex], closed: Bool = true) -> Path {
    Path { p in
        guard let first = points.first else { return }
        p.move(to: point(first))
        for vertex in points.dropFirst() { p.addLine(to: point(vertex)) }
        if closed { p.closeSubpath() }
    }
}

private func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h))
}

private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 0) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
}

private func star(_ center: Vertex, radius: CGFloat, points: Int, inner: CGFloat) -> Path {
    polygon((0..<(points * 2)).map { i in
        let a = CGFloat(i) * .pi / CGFloat(points) - .pi / 2
        let r = i.isMultiple(of: 2) ? radius : inner
        return (center.0 + r * cos(a), center.1 + r * sin(a))
    })
}

private struct MarkDrawing {
    var ctx: GraphicsContext
    let vendor: Vendor
    let light: Bool
    let dark: Bool
    let tick: Bool

    var ground: Color { dark ? pigment(0x171724) : pigment(0xFFF4DC) }

    func color(_ onDark: UInt32, _ onLight: UInt32) -> Color { pigment(dark ? onDark : onLight) }
    func fill(_ shape: Path, _ c: Color) { ctx.fill(shape, with: .color(c)) }
    func stroke(_ shape: Path, _ c: Color, _ w: CGFloat) {
        ctx.stroke(shape, with: .color(c), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
    }
    func line(_ points: [Vertex], _ c: Color, _ w: CGFloat) { stroke(polygon(points, closed: false), c, w) }
    func body(_ shape: Path, _ c: Color) {
        fill(shape, light ? ground : c)
        stroke(shape, c, light ? 1.8 : 0.9)
    }

    /// The smallest wing marks use the entire box for an alert. Bigger marks keep the vendor portrait.
    func status(_ state: AgentState, small: Bool) {
        guard state != .working else { return }
        var badge = self
        if !small {
            badge.ctx.translateBy(x: 10, y: 10)
            badge.ctx.scaleBy(x: 0.60, y: 0.60)
        }
        let shape: Path
        let bg: Color
        switch state {
        case .waiting:
            shape = box(1.7, 1.7, 20.6, 20.6, 5)
            bg = small && light ? color(0xFFD05A, 0x855815) : pigment(0xFFD05A)
        case .error:
            shape = polygon([(6,2),(18,2),(22,6),(22,18),(18,22),(6,22),(2,18),(2,6)])
            bg = pigment(0xCC364B)
        case .done:
            shape = oval(2, 2, 20, 20)
            bg = color(0xD4DDD9, 0x37534B)
        case .working: return
        }
        let plate: Path
        if small {
            plate = switch vendor {
            case .claude: oval(0.5, 0.5, 23, 23)
            case .codex: box(1, 1, 22, 22, 2)
            case .glm: polygon([(12,0.5),(23.5,12),(12,23.5),(0.5,12)])
            }
        } else {
            plate = shape
        }
        let hollow = small && light
        badge.fill(plate, hollow ? ground : bg)
        badge.stroke(plate, hollow ? bg : ground, 2)
        let solidInk: Color = state == .waiting || (state == .done && dark) ? .black : .white
        let symbol = hollow ? bg : solidInk
        switch state {
        case .waiting:
            badge.fill(box(7, 6, 3.5, 12, 0.8), symbol)
            badge.fill(box(13.5, 6, 3.5, 12, 0.8), symbol)
        case .error:
            badge.line([(8,8),(16,16)], symbol, 3)
            badge.line([(8,16),(16,8)], symbol, 3)
        case .done:
            badge.line([(6.5,12),(10.5,16),(17.5,8)], symbol, 3)
        case .working: break
        }
    }

    /// A folded auroral curtain. The three cuts are a single ridge, a saddle and a sawtooth.
    func aurora() {
        let cyan = color(0x6BFFC5, 0x00875C), violet = color(0xA899FF, 0x6941B7)
        let ridge: [Vertex] = switch vendor {
        case .claude: [(1,16),(6,12),(12,4),(16,8),(22,5)]
        case .codex: [(1,8),(7,4),(12,11),(17,6),(22,9)]
        case .glm: [(1,13),(6,6),(10,9),(15,3),(18,8),(22,5)]
        }
        let edge = ridge.map { ($0.0, $0.1 + (tick ? 6 : 8)) }
        let curtain = polygon(ridge + edge.reversed())
        if !light {
            ctx.fill(curtain, with: .linearGradient(Gradient(colors: [cyan, violet]), startPoint: point((4,5)), endPoint: point((18,20))))
        }
        line(ridge, cyan, 2)
        line(edge, violet, light ? 1.6 : 1)
        for i in [1,3] { line([ridge[i], edge[i]], cyan.opacity(0.75), 1.4) }
        fill(star((4, 3), radius: 2.4, points: 4, inner: 0.75), color(0xF6F1B3, 0x524267))
    }

    /// Gold lacquer follows the break across a bowl, a narrow-necked vase or a handled cup.
    func kintsugi() {
        let gold = color(0xFFCD76, 0x8B550D), glaze = color(0x626476, 0x363745)
        let vessel: Path
        switch vendor {
        case .claude:
            vessel = Path { p in
                p.move(to: point((1.5,7))); p.addLine(to: point((22.5,7)))
                p.addQuadCurve(to: point((15,18)), control: point((21.5,15.5)))
                p.addLine(to: point((9,18))); p.addQuadCurve(to: point((1.5,7)), control: point((2,15))); p.closeSubpath()
            }
            stroke(box(8,18,8,2,1), gold, 1.2)
        case .codex:
            vessel = polygon([(8,2),(16,2),(15,7),(20,13),(18,20),(6,20),(4,13),(9,7)])
        case .glm:
            stroke(oval(14,7,8,8), gold, 2.5)
            vessel = polygon([(2,5),(18,5),(16,17),(13,20),(6,20),(3,16)])
        }
        fill(vessel, light ? ground : glaze)
        stroke(vessel, gold, light ? 1.35 : 1.7)
        var clipped = self
        clipped.ctx.clip(to: vessel)
        clipped.line([(14,0),(10,8),(13,11),(9,14),(11,21)], gold, 2)
        clipped.line([(10,13),(5,11),(1,12)], gold, 1.4)
    }

    func reef() {
        let coral = color(0xFF9A80, 0xBF4D48), sea = color(0x79F5E0, 0x007E77)
        let n: CGFloat = tick ? 1 : 0
        switch vendor {
        case .claude:
            body(polygon([(1,7+n),(9,11),(1,18-n)]), coral)
            body(oval(6,5,16,13), coral)
            stroke(polygon([(12,6),(10,11),(11,17)], closed: false), light ? coral : .white, 2)
            fill(oval(17,8,2.7,2.7), light ? coral : .black)
        case .codex:
            for x: CGFloat in [5,10,15,19] {
                line([(x,12),(x+n,16),(x-1+n,19)], sea, 1.8)
            }
            let bell = Path { p in
                p.move(to: point((2,13))); p.addQuadCurve(to: point((12,3)), control: point((3,3)))
                p.addQuadCurve(to: point((22,13)), control: point((21,3))); p.closeSubpath()
            }
            body(bell, sea)
            stroke(oval(9,8,6,3), light ? sea : pigment(0x127A79), 1.3)
        case .glm:
            body(star((12,12), radius: 10.6, points: 5, inner: tick ? 5.3 : 4.8), coral)
            fill(oval(10,9.5,3.8,3.8), sea)
        }
    }

    /// Two misregistered ink passes with a short screen of dots in the overlap.
    func risograph() {
        let blue = color(0x759FFF, 0x2948C3), red = color(0xFF8F58, 0xE34B33)
        let print: Path = switch vendor {
        case .claude: oval(2,3,16,16)
        case .codex: polygon([(9,1.5),(19,18),(1,18)])
        case .glm: star((10,10), radius: 9, points: 8, inner: 6)
        }
        body(print, red)
        let shifted = print.applying(CGAffineTransform(translationX: 4, y: 3))
        body(shifted, blue)
        var screen = self
        screen.ctx.clip(to: print)
        screen.ctx.clip(to: shifted)
        for x in [6,10,14] {
            for y in [7,11,15] { screen.fill(oval(CGFloat(x),CGFloat(y),2,2), pigment(0xFFF0BE)) }
        }
    }

    func cassette() {
        let orange = color(0xFFA860, 0xAE4818), label = color(0xFFDBA8, 0xFFDAA6)
        let shell = pigment(0x332D39)
        switch vendor {
        case .claude:
            let tape = box(1,4,22,16,2.5)
            fill(tape, light ? ground : orange); stroke(tape, orange, 1.5)
            fill(box(3,6,18,8,2), light ? orange : shell)
            for x: CGFloat in [5,14] {
                fill(oval(x,8,4,4), label)
                fill(oval(x + (tick ? 2 : 1),9,1.5,1.5), shell)
            }
            line([(5,19),(7,16),(17,16),(19,19)], light ? orange : shell, 1.6)
        case .codex:
            body(oval(2,2,20,20), orange)
            let center = point((12,12))
            for i in 0..<3 {
                let a = CGFloat(i) * 2 * .pi / 3 - (tick ? 0.8 : 1.5)
                let x = center.x + 5.4 * cos(a), y = center.y + 5.4 * sin(a)
                fill(oval(x-2.5,y-2.5,5,5), light ? orange : shell)
            }
            fill(oval(10.7,10.7,2.6,2.6), light ? orange : label)
        case .glm:
            stroke(box(6,2,12,7,2), orange, 2)
            let deck = box(1,7,22,13,2)
            fill(deck, light ? ground : shell); stroke(deck, orange, 1.6)
            for x: CGFloat in [3.5,14.5] {
                fill(oval(x,11,6,6), orange); fill(oval(x+2,13,2,2), shell)
            }
            fill(box(8,8.5,tick ? 8 : 5,1.5), orange)
        }
    }

    func sakura() {
        let pink = color(0xFFA9CD, 0xC14979), gold = color(0xFFD389, 0x8B5224)
        switch vendor {
        case .claude:
            let petal = polygon([(0,0),(-3.7,-4),(-3.5,-8.7),(-1.6,-10),(0,-8),(1.6,-10),(3.5,-8.7),(3.7,-4)])
            for i in 0..<5 {
                var flower = self
                flower.ctx.translateBy(x: 12, y: 12)
                flower.ctx.rotate(by: .degrees(Double(i) * 72))
                flower.body(petal, pink)
            }
            fill(oval(10,10,4,4), gold)
        case .codex:
            line([(3,21),(11,12),(18,8)], gold, 2)
            let bud = Path { p in
                p.move(to: point((7,16))); p.addQuadCurve(to: point((12,4)), control: point((5,8)))
                p.addLine(to: point((14,6))); p.addLine(to: point((19,3)))
                p.addQuadCurve(to: point((7,16)), control: point((21,16))); p.closeSubpath()
            }
            body(bud, pink)
            line([(9,14),(14,9)], light ? pink : .white, 1.4)
        case .glm:
            line([(3,21),(9,14),(13,8),(20,4)], gold, 2)
            line([(10,13),(6,7)], gold, 1.6)
            for (x,y): Vertex in [(3,4),(12,4),(16,11)] {
                body(oval(x,y,5.5,6), pink)
            }
        }
    }

    func observatory() {
        let gold = color(0xFFDC8C, 0x976100), starlight = color(0xBBAFFF, 0x6550AD)
        switch vendor {
        case .claude:
            body(oval(5,5,14,14), starlight)
            let ring = oval(-11.5,-3.3,23,6.6)
                .applying(CGAffineTransform(rotationAngle: -0.42))
                .applying(CGAffineTransform(translationX: 12, y: 12))
            stroke(ring, gold, 1.6)
            fill(oval(tick ? 3 : 1,3,2,2), gold)
        case .codex:
            let end: CGFloat = tick ? 18 : 21
            line([(8,13),(end,3)], starlight, 2.8)
            line([(10,17),(21,9)], starlight, 1.6)
            body(star((8,15.5), radius: 7, points: 4, inner: 3), gold)
        case .glm:
            let stars: [Vertex] = [(2,15),(7,5),(13,12),(21,6),(17,19)]
            line(stars, starlight, 1.5)
            for (x,y) in stars { fill(oval(x-1.6,y-1.6,3.2,3.2), starlight) }
            body(star((13,12), radius: tick ? 5 : 4, points: 4, inner: 1.8), gold)
        }
    }

    func metro() {
        let route = color(0x5CDEC3, 0x007971), link = color(0xFF9974, 0xC8462D)
        let stops: [Vertex] = switch vendor {
        case .claude: [(2,17),(8,17),(16,9),(22,9)]
        case .codex: [(4,3),(4,10),(12,17),(21,17)]
        case .glm: [(2,18),(9,11),(14,11),(21,4)]
        }
        line(stops, route, light ? 2 : 3.8)
        let transfer = stops[2]
        let spur: [Vertex] = vendor == .codex ? [(18,3),(18,10),transfer] : [(4,3),(8,7),transfer,(21,19)]
        line(spur, link, light ? 1.5 : 2.6)
        for (x,y) in [stops[0], stops[3]] { fill(oval(x-1.7,y-1.7,3.4,3.4), route) }
        let hub = oval(transfer.0-3.5,transfer.1-3.5,7,7)
        fill(hub, ground); stroke(hub, route, 1.8)
    }

    func cathedral() {
        let lead = color(0xF5BF89, 0x62404F), ruby = color(0xFF6D88, 0xB83757)
        let blue = color(0x66D5F5, 0x087FAD), violet = color(0xAB8FFF, 0x7253AB)
        let window: Path
        switch vendor {
        case .claude: window = oval(2,2,20,20)
        case .codex:
            window = Path { p in
                p.move(to: point((4,22))); p.addLine(to: point((4,11)))
                p.addQuadCurve(to: point((12,1.5)), control: point((4,6)))
                p.addQuadCurve(to: point((20,11)), control: point((20,6)))
                p.addLine(to: point((20,22))); p.closeSubpath()
            }
        case .glm: window = polygon([(12,1),(22,10),(18,21),(6,21),(2,10)])
        }
        var glass = self
        glass.ctx.clip(to: window)
        glass.fill(window, light ? ground : violet)
        let panes = [
            (polygon([(12,0),(12,12),(1,7)]), ruby),
            (polygon([(12,12),(24,5),(24,18)]), blue),
            (polygon([(0,15),(12,12),(12,24)]), blue)
        ]
        for (pane, color) in panes {
            if !light { glass.fill(pane, color) }
            glass.stroke(pane, light ? color : ground, 1.35)
        }
        glass.body(polygon([(12,6),(16.5,11.5),(12,17),(7.5,11.5)]), lead)
        stroke(window, lead, light ? 2 : 1.5)
    }

    func matcha() {
        let jade = color(0xA7E28B, 0x537631), glaze = color(0x89DFBE, 0x327B62)
        switch vendor {
        case .claude:
            let bowl = Path { p in
                p.move(to: point((2,9))); p.addLine(to: point((22,9)))
                p.addQuadCurve(to: point((15,18)), control: point((21,15)))
                p.addLine(to: point((9,18))); p.addQuadCurve(to: point((2,9)), control: point((3,15))); p.closeSubpath()
            }
            body(bowl, glaze)
            stroke(oval(2,6,20,5), jade, 1.5)
            line([(8.5,20),(15.5,20)], glaze, 2)
            line([(9,4),(10,2)], jade, 1.5)
        case .codex:
            let bamboo = color(0xEBCD87, 0x815831)
            body(polygon([(5,4),(19,4),(16,14),(14,16),(14,22),(10,22),(10,16),(8,14)]), bamboo)
            for x: CGFloat in [7,10,14,17] {
                line([(x,4),(12+(x-12)*0.45,13)], light ? bamboo : ground, 1.15)
            }
            line([(9,15),(15,15)], jade, 2)
        case .glm:
            let leaf = Path { p in
                p.move(to: point((3,19))); p.addQuadCurve(to: point((21,3)), control: point((1,5)))
                p.addQuadCurve(to: point((3,19)), control: point((22,18))); p.closeSubpath()
            }
            body(leaf, jade)
            line([(2,21),(8,15),(16,8)], light ? jade : ground, 1.6)
            line([(8,15),(9,10)], light ? glaze : ground, 1.3)
        }
    }
}
