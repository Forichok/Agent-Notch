import SwiftUI
import NotchCore

/// Foregrounds for the desk's layered surfaces. Keep the original theme wherever its ink passes.
enum DeskInk {
    enum Surface: CaseIterable {
        case search, inspector, request, riskyRequest
    }

    private struct Palette {
        let surfaces: [Surface: Theme]
        let icon: Color
    }

    @MainActor private static var palettes: [ThemeID: Palette] = [:]

    @MainActor static func theme(_ id: ThemeID, on surface: Surface) -> Theme {
        palette(id).surfaces[surface] ?? .of(id)
    }

    @MainActor static func searchIcon(_ id: ThemeID) -> Color { palette(id).icon }

    @MainActor private static func palette(_ id: ThemeID) -> Palette {
        if let palette = palettes[id] { return palette }
        let theme = Theme.of(id)
        let surfaces = Dictionary(uniqueKeysWithValues: Surface.allCases.map { ($0, adjusted(theme, on: $0)) })
        let accent = theme.color(.accent)
        let icon = minimumContrast(accent, theme: theme, layers: [[]]) >= 3.1
            ? accent : (surfaces[.search] ?? theme).color(.secondary)
        let palette = Palette(surfaces: surfaces, icon: icon)
        palettes[id] = palette
        return palette
    }

    static func surfaceWash(_ id: ThemeID) -> Color {
        switch id {
        case .glass: pigment(0x0C101A, 0.78)
        case .blueprint: .black.opacity(0.40)
        default: .clear
        }
    }

    // Extremal samples from ThemeSurface inside the content margins, rounded outward.
    // The glass sample bounds bright desktop material after the desk wash.
    static func backdrop(_ id: ThemeID) -> Color {
        switch id {
        case .terminal: pigment(0x21252C)
        case .glass: pigment(0x35404B)
        case .paper: pigment(0xF5F1E9)
        case .midnight: pigment(0x2A2752)
        case .console: pigment(0xDEDEDE)
        case .phosphor: pigment(0x2A1B09)
        case .synthwave: pigment(0x942D77)
        case .blueprint: pigment(0x294975)
        case .brutal: pigment(0xC6B226)
        case .hologram: pigment(0x41574C)
        case .wasteland: pigment(0x092E13)
        case .pixel: pigment(0x2B2F5D)
        case .ducks: pigment(0x9CD4EF)
        case .aurora: pigment(0x21404A)
        case .kintsugi: pigment(0x3E3A34)
        case .reef: pigment(0x174252)
        case .risograph: pigment(0xBFC0CE)
        case .cassette: pigment(0x473F36)
        case .sakura: pigment(0xD4BBBB)
        case .observatory: pigment(0x2B334B)
        case .metro: pigment(0xB5D0DD)
        case .cathedral: pigment(0x412C3D)
        case .matcha: pigment(0xABBDA9)
        }
    }

    static let foregroundRoles: [InkRole] = [.text, .strong, .secondary, .dim, .waiting, .error, .working, .code, .accent]

    /// Layers are listed in painting order. These include the backgrounds inside shared request/card views.
    static func layers(_ surface: Surface, theme: Theme) -> [[Color]] {
        let c = theme.color
        switch surface {
        case .search:
            return [[], [c(.hover)], [c(.option)], [c(.hover), c(.option)], [c(.optionOn)], [c(.optionOn), c(.option)],
                    [c(.inset)], [c(.waitingBg)], [c(.optionOn), c(.waitingBg)]]
        case .inspector:
            let base = c(.inset)
            return [[base], [base, c(.inset)], [base, c(.option)], [base, c(.optionOn)], [base, c(.errorBg)],
                    [base, (theme.scheme == .dark ? Color.white : .black).opacity(0.14)]]
        case .request, .riskyRequest:
            let base = [c(.inset), c(surface == .request ? .waitingBg : .errorBg)]
            let original = Theme.of(theme.id).color
            return [base, base + [c(.inset)], base + [c(.option)], base + [c(.optionOn)],
                    base + [original(.error).opacity(0.10)], base + [original(.working).opacity(0.10)],
                    base + [original(.code).opacity(0.10), original(.error).opacity(0.18)],
                    base + [original(.code).opacity(0.10), original(.working).opacity(0.18)]]
        }
    }

    static func pillLayers(_ surface: Surface, theme: Theme, primary: Bool) -> [[Color]] {
        let c = theme.color
        let base: [Color] = switch surface {
        case .search: []
        case .inspector: [c(.inset)]
        case .request, .riskyRequest: [c(.inset), c(surface == .request ? .waitingBg : .errorBg)]
        }
        let fills: [Color]
        if primary {
            fills = theme.bracketPills ? [c(.primary)] : theme.primaryGradient ?? [c(.primary)]
        } else {
            fills = [theme.bracketPills ? .clear : c(.pill)]
        }
        return fills.map { base + [$0] }
    }

    static func minimumContrast(_ foreground: Color, theme: Theme, layers: [[Color]]) -> Double {
        let resolve = resolver(theme)
        let base = resolve(backdrop(theme.id))
        return contrast(resolve(foreground), backgrounds: layers.map { $0.map(resolve).reduce(base) { $1.over($0) } })
    }

    private static func adjusted(_ original: Theme, on surface: Surface) -> Theme {
        let theme = stabilized(original, on: surface)
        let resolve = resolver(theme)
        let base = resolve(backdrop(theme.id))
        func backgrounds(_ layers: [[Color]]) -> [RGB] {
            layers.map { $0.map(resolve).reduce(base) { $1.over($0) } }
        }
        func foreground(_ role: InkRole, against backgrounds: [RGB]) -> Color {
            let original = theme.color(role)
            let sample = resolve(original)
            if contrast(sample, backgrounds: backgrounds) >= 4.6 { return original }

            let neutral = theme.scheme == .dark ? Color.white : .black
            let candidates: [Color] = switch role {
            case .primaryText: [.black, .white]
            default: [.secondary, .text, .strong].map(theme.color) + [neutral]
            }
            if [.waiting, .error, .working].contains(role) {
                for step in 0...16 {
                    let mixed = sample.blend(toward: resolve(neutral), by: Double(step) / 16)
                    if contrast(mixed, backgrounds: backgrounds) >= 4.6 { return mixed.color }
                }
            }
            let scored = candidates.map { ($0, contrast(resolve($0), backgrounds: backgrounds)) }
            return (scored.first { $0.1 >= 4.6 } ?? scored.max { $0.1 < $1.1 })?.0 ?? original
        }

        let surfaces = backgrounds(layers(surface, theme: theme))
        var colors = theme.colors
        for role in foregroundRoles {
            colors[role] = foreground(role, against: surfaces)
        }
        colors[.pillText] = foreground(.pillText, against: backgrounds(pillLayers(surface, theme: theme, primary: false)))
        colors[.primaryText] = foreground(.primaryText, against: backgrounds(pillLayers(surface, theme: theme, primary: true)))
        return withColors(colors, theme: theme)
    }

    private static func stabilized(_ theme: Theme, on surface: Surface) -> Theme {
        guard theme.scheme == .dark,
              minimumContrast(.white, theme: theme, layers: layers(surface, theme: theme)) < 4.75 else { return theme }
        var colors = theme.colors
        switch surface {
        case .search, .inspector:
            colors[.optionOn] = theme.color(.optionOn).opacity(0.65)
        case .request, .riskyRequest:
            let role: InkRole = surface == .request ? .waitingBg : .errorBg
            let resolve = resolver(theme)
            let dark = resolve(backdrop(theme.id)).blend(toward: resolve(.black), by: 0.62)
            colors[role] = resolve(theme.color(role)).over(dark).color
        }
        return withColors(colors, theme: theme)
    }

    private static func withColors(_ colors: [InkRole: Color], theme: Theme) -> Theme {
        Theme(id: theme.id, scheme: theme.scheme, radius: theme.radius, pillRadius: theme.pillRadius,
              rowInset: theme.rowInset, rowRadius: theme.rowRadius, design: theme.design, headingFont: theme.headingFont,
              headingUppercase: theme.headingUppercase, colors: colors, glow: theme.glow,
              primaryGradient: theme.primaryGradient, hardShadow: theme.hardShadow, bracketPills: theme.bracketPills,
              headingPrefix: theme.headingPrefix, cornerStyle: theme.cornerStyle)
    }

    private static func resolver(_ theme: Theme) -> (Color) -> RGB {
        var environment = EnvironmentValues()
        environment.colorScheme = theme.scheme
        return { color in
            let sample = color.resolve(in: environment)
            return RGB(red: Double(sample.red), green: Double(sample.green), blue: Double(sample.blue),
                       alpha: Double(sample.opacity))
        }
    }

    private static func contrast(_ ink: RGB, backgrounds: [RGB]) -> Double {
        backgrounds.map { background in
            let a = ink.over(background).luminance + 0.05
            let b = background.luminance + 0.05
            return max(a, b) / min(a, b)
        }.min() ?? 1
    }

    private struct RGB {
        let red, green, blue: Double
        var alpha: Double = 1

        var color: Color { Color(red: red, green: green, blue: blue, opacity: alpha) }

        /// Desk backgrounds are opaque by the time another layer is drawn over them.
        func over(_ background: RGB) -> RGB { background.blend(toward: self, by: alpha) }

        func blend(toward color: RGB, by amount: Double) -> RGB {
            RGB(red: red + (color.red - red) * amount,
                green: green + (color.green - green) * amount,
                blue: blue + (color.blue - blue) * amount)
        }

        var luminance: Double {
            func linear(_ channel: Double) -> Double {
                channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
    }
}
