import SwiftUI
import WidgetKit

enum Harbor {
    static let night = Color(hex: 0x111028)
    static let ink = Color(hex: 0x1B1B38)
    static let dusk = Color(hex: 0x29284D)
    static let mist = Color(hex: 0xC2C5E6)
    static let surf = Color(hex: 0x6CE1FF)
    static let warm = Color(hex: 0xFFCE76)
    static let coral = Color(hex: 0xFF8895)
    static let mint = Color(hex: 0x6FE5C3)
    static let lilac = Color(hex: 0xC3AEFF)
    static let text = Color(hex: 0xF9F8FF)
    static let base = Color(light: 0xF3F4FB, dark: 0x101023)
    static let card = Color(light: 0xFFFFFF, dark: 0x1B1B38)
    static let secondary = Color(light: 0x545776, dark: 0xBCBEDD)
    static let accent = Color(light: 0x5143BD, dark: 0xC3AEFF)
    static let rule = Color(light: 0xE2E4F0, dark: 0x343451)
    static let caution = Color(light: 0x834811, dark: 0xFFCE76)
    static let focus = Color(light: 0x14558B, dark: 0x6CE1FF)
}

private extension UIColor {
    convenience init(rgb: Int) {
        self.init(red: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: Int) { self.init(uiColor: UIColor(rgb: hex)) }
    init(light: Int, dark: Int) {
        self.init(uiColor: UIColor { traits in UIColor(rgb: traits.userInterfaceStyle == .dark ? dark : light) })
    }
}

extension MobileState {
    var glow: Color {
        switch self {
        case .working: Harbor.surf
        case .waiting, .blocked: Harbor.warm
        case .done: Harbor.mint
        case .error: Harbor.coral
        case .unknown: Harbor.mist
        }
    }

    var tint: Color {
        switch self {
        case .waiting, .blocked: Harbor.caution
        case .working: Harbor.focus
        case .done: Color(light: 0x11684D, dark: 0x6FE5C3)
        case .error: Color(light: 0xA42748, dark: 0xFF8895)
        case .unknown: Harbor.secondary
        }
    }
}

struct HarborImage: View {
    var alignment: Alignment = .center
    // Both bundles reference the site's pixel art directly, outside Assets.xcassets.
    private static let image = Bundle.main.path(forResource: "harbor", ofType: "png")
        .flatMap { UIImage(contentsOfFile: $0) }

    var body: some View {
        GeometryReader { geo in
            if let image = Self.image {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height, alignment: alignment)
                    .clipped()
            } else {
                Harbor.dusk
            }
        }
        .accessibilityHidden(true)
    }
}

/// Same silhouettes used in Agent Notch's Pixel theme on the Mac.
struct AgentPixel: View {
    let agent: MobileAgent
    var size: CGFloat = 24

    private var grid: [String] {
        switch agent.provider.lowercased() {
        case "claude": [".oo.oo.", "ohffffo", "offfffo", "offfffo", ".offfo.", "..ofo..", "...o..."]
        case "codex": ["..ooo..", ".ohffo.", "ohffffo", "offfffo", ".offfo.", "..ofo..", "...o..."]
        case "glm": [".ooooo.", "ohffffo", "...ofo.", "..ofo..", ".ofo...", "offffho", ".ooooo."]
        default: ["..ooo..", ".ohffo.", "oofffoo", "offfffo", "oofffoo", ".offfo.", "..ooo.."]
        }
    }

    private var fill: Color {
        if agent.state.needsAttention { return agent.state.glow }
        if agent.state == .done { return Harbor.mint }
        switch agent.provider.lowercased() {
        case "claude": return Harbor.coral
        case "codex": return Harbor.surf
        case "glm": return Harbor.mint
        default: return Harbor.lilac
        }
    }

    var body: some View {
        ZStack {
            Pixels(grid: grid, key: "o").fill(Color(hex: 0x08091E))
            Pixels(grid: grid, key: "f").fill(fill).widgetAccentable()
            Pixels(grid: grid, key: "h").fill(Color.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private struct Pixels: Shape {
        let grid: [String]
        let key: Character

        func path(in rect: CGRect) -> Path {
            let width = rect.width / 7
            var path = Path()
            for (row, line) in grid.enumerated() {
                for (column, marker) in line.enumerated() where marker == key {
                    path.addRect(CGRect(x: rect.minX + CGFloat(column) * width, y: rect.minY + CGFloat(row) * width,
                                        width: width, height: width))
                }
            }
            return path
        }
    }
}

struct StatusText: View {
    let agent: MobileAgent
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: agent.state.symbol)
                .font(.caption2.weight(.bold)).accessibilityHidden(true)
            Text(agent.status).fontWeight(.semibold)
        }
        .foregroundStyle(agent.state.tint)
        .accessibilityElement(children: .combine)
    }
}
