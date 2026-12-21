import SwiftUI
import NotchCore

func pigment(_ hex: UInt32, _ opacity: Double = 1) -> Color {
    Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
          blue: Double(hex & 255) / 255, opacity: opacity)
}

extension Theme {
    /// Each illustration has a matching set of inks. Derive the quieter fills and rules from the same inks.
    private static func inks(_ text: UInt32, strong: UInt32, secondary: UInt32, dim: UInt32,
                             accent: UInt32, code: UInt32, primary: UInt32, onPrimary: UInt32,
                             waiting: UInt32, error: UInt32, working: UInt32) -> [InkRole: Color] {
        [
            .text: pigment(text), .strong: pigment(strong), .secondary: pigment(secondary), .dim: pigment(dim),
            .faint: pigment(secondary, 0.28), .rule: pigment(secondary, 0.18), .hover: pigment(accent, 0.09),
            .inset: pigment(secondary, 0.09), .option: pigment(secondary, 0.11), .optionOn: pigment(accent, 0.21),
            .pill: pigment(accent, 0.11), .pillText: pigment(text), .pillStroke: pigment(accent, 0.43),
            .primary: pigment(primary), .primaryText: pigment(onPrimary), .waitingBg: pigment(waiting, 0.11),
            .errorBg: pigment(error, 0.12), .waiting: pigment(waiting), .error: pigment(error),
            .working: pigment(working), .code: pigment(code), .accent: pigment(accent),
        ]
    }

    static let aurora = Theme(
        id: .aurora, scheme: .dark, radius: 21, pillRadius: 100, rowInset: 7, rowRadius: 13, design: .rounded,
        headingFont: .system(size: 12.5, weight: .bold, design: .rounded), headingUppercase: false,
        colors: inks(0xE2FCFA, strong: 0xFFFFFF, secondary: 0xBFDDD9, dim: 0x9CBECA,
                     accent: 0x75FBD6, code: 0xDAD0FF, primary: 0x77FAD1, onPrimary: 0x062234,
                     waiting: 0xFFD58C, error: 0xFF969C, working: 0x74FFC2),
        primaryGradient: [pigment(0x77FAD1), pigment(0xB9CCFF)])

    static let kintsugi = Theme(
        id: .kintsugi, scheme: .dark, radius: 11, pillRadius: 4, rowInset: 8, rowRadius: 6, design: .default,
        headingFont: .system(size: 13.5, weight: .semibold, design: .serif), headingUppercase: false,
        colors: inks(0xF5EBDD, strong: 0xFFF9E6, secondary: 0xD7CBBA, dim: 0xB6AEA2,
                     accent: 0xF4CD7C, code: 0xF4DCAA, primary: 0xE9BE69, onPrimary: 0x261E15,
                     waiting: 0xFFD074, error: 0xFF8F7F, working: 0x9EDBBE),
        primaryGradient: [pigment(0xE2AC53), pigment(0xFFE5A1), pigment(0xDFB46F)])

    static let reef = Theme(
        id: .reef, scheme: .dark, radius: 24, pillRadius: 100, rowInset: 7, rowRadius: 14, design: .rounded,
        headingFont: .system(size: 12, weight: .heavy, design: .rounded), headingUppercase: false,
        colors: inks(0xE2F8FF, strong: 0xFFFFFF, secondary: 0xBDE7F0, dim: 0x96C5D6,
                     accent: 0x7DF3FF, code: 0xA6EBF9, primary: 0xFF9A80, onPrimary: 0x25101B,
                     waiting: 0xFFDC82, error: 0xFFA3AC, working: 0x6AFAD2),
        primaryGradient: [pigment(0xFFA59C), pigment(0xFFC17A)])

    static let risograph = Theme(
        id: .risograph, scheme: .light, radius: 6, pillRadius: 2, rowInset: 6, rowRadius: 3, design: .default,
        headingFont: .system(size: 12, weight: .black).italic(), headingUppercase: true,
        colors: inks(0x142558, strong: 0x081847, secondary: 0x294286, dim: 0x4A5471,
                     accent: 0x163DA5, code: 0x282E81, primary: 0x223DB8, onPrimary: 0xFFFFFF,
                     waiting: 0x8D3303, error: 0xA40540, working: 0x045F50)
            .merging([.pill: pigment(0xFFFAEA), .optionOn: pigment(0xFFDB86)]) { _, card in card },
        hardShadow: true)

    static let cassette = Theme(
        id: .cassette, scheme: .dark, radius: 9, pillRadius: 3, rowInset: 6, rowRadius: 4, design: .default,
        headingFont: .system(size: 11, weight: .heavy, design: .monospaced), headingUppercase: true,
        colors: inks(0xF9EEE2, strong: 0xFFFAE5, secondary: 0xDFCCC1, dim: 0xCAB3A9,
                     accent: 0xFFA258, code: 0xFFE6A5, primary: 0xFF8843, onPrimary: 0x201407,
                     waiting: 0xFFBC68, error: 0xFFA1A2, working: 0x92E2C3),
        cornerStyle: .circular)

    static let sakura = Theme(
        id: .sakura, scheme: .light, radius: 22, pillRadius: 100, rowInset: 7, rowRadius: 13, design: .default,
        headingFont: .system(size: 13, weight: .bold, design: .serif), headingUppercase: false,
        colors: inks(0x451D30, strong: 0x2F1321, secondary: 0x683448, dim: 0x714859,
                     accent: 0xA21F52, code: 0x652846, primary: 0xA53561, onPrimary: 0xFFFCF6,
                     waiting: 0x8B3803, error: 0xA4122C, working: 0x176354),
        primaryGradient: [pigment(0x8B2454), pigment(0xB93058)])

    static let observatory = Theme(
        id: .observatory, scheme: .dark, radius: 15, pillRadius: 6, rowInset: 8, rowRadius: 7, design: .default,
        headingFont: .system(size: 11, weight: .bold, design: .serif), headingUppercase: true,
        colors: inks(0xEEF1FF, strong: 0xFFFFFF, secondary: 0xC5D2F5, dim: 0xA6B6D7,
                     accent: 0xF5D99A, code: 0xC6D9FF, primary: 0xEED295, onPrimary: 0x151D3B,
                     waiting: 0xFFCE8D, error: 0xFF94A2, working: 0x82E9D1))

    static let metro = Theme(
        id: .metro, scheme: .light, radius: 12, pillRadius: 100, rowInset: 7, rowRadius: 8, design: .default,
        headingFont: .system(size: 12.5, weight: .heavy), headingUppercase: false,
        colors: inks(0x132A3D, strong: 0x091C2D, secondary: 0x334957, dim: 0x425560,
                     accent: 0x005398, code: 0x114878, primary: 0x005295, onPrimary: 0xFFFFFF,
                     waiting: 0x863C00, error: 0xA51820, working: 0x005D4D),
        cornerStyle: .circular)

    static let cathedral = Theme(
        id: .cathedral, scheme: .dark, radius: 18, pillRadius: 4, rowInset: 8, rowRadius: 8, design: .default,
        headingFont: .system(size: 12.5, weight: .bold, design: .serif), headingUppercase: false,
        colors: inks(0xFFF0FC, strong: 0xFFFAF1, secondary: 0xE5CDED, dim: 0xC8ABCF,
                     accent: 0xFFABDB, code: 0xF4D3FF, primary: 0xFFADDB, onPrimary: 0x311536,
                     waiting: 0xFFD589, error: 0xFF909E, working: 0x7BE8CF),
        primaryGradient: [pigment(0xFFB4CC), pigment(0xD4A8FF)])

    static let matcha = Theme(
        id: .matcha, scheme: .light, radius: 19, pillRadius: 10, rowInset: 7, rowRadius: 12, design: .rounded,
        headingFont: .system(size: 12.5, weight: .bold, design: .rounded), headingUppercase: false,
        colors: inks(0x143B2B, strong: 0x092D20, secondary: 0x2E5242, dim: 0x3B5646,
                     accent: 0x225C35, code: 0x164431, primary: 0x235438, onPrimary: 0xFCFFDE,
                     waiting: 0x7C3A06, error: 0x9A1623, working: 0x005B49))
}
