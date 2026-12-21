import SwiftUI

/// Illustrated weather changes in three-hour watches. Replay uses the same local calendar.
struct HarborWeather: Equatable {
    enum Season { case winter, spring, summer, autumn }
    let season: Season
    let wet: Bool

    init(calendar: Calendar, date: Date) {
        switch calendar.component(.month, from: date) {
        case 3...5: season = .spring
        case 6...8: season = .summer
        case 9...11: season = .autumn
        default: season = .winter
        }
        let day = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        let watch = calendar.component(.hour, from: date) / 3
        wet = (day * 11 + watch * 7 + day / 3) % 13 < (season == .summer ? 2 : 4)
    }

    var leaves: (light: Int, dark: Int) {
        switch season {
        case .winter: (0xe2f3ff, 0x739abe)
        case .spring: (0xffb3bc, 0xb1668b)
        case .summer: (0x72d889, 0x288572)
        case .autumn: (0xffbb60, 0xc85947)
        }
    }
}

extension Harbor {
    func aurora() {
        for x in stride(from: 0, to: width, by: 2) {
            let t = Double(x) / Double(width)
            let height = Int(8 + 5 * sin(t * 15) + 2 * sin(t * 25))
            let light = CGFloat(1 + cos(t * 17)) * 0.13
            box(0x31ffda, x, 0, 2, height, light * 0.6)
            box(0x70ffe5, x, height - 3, 2, 3, light * 0.7)
            box(0x70ffe5, x, height, 2, 1, light * 0.9)
        }
    }

    func precipitation(_ frame: Int, _ houses: [Pier]) {
        guard colors.weather.wet else { return }
        let snow = colors.weather.season == .winter
        for i in 0..<(width / 4) {
            let time = frame / (1 + i % 2)
            let x = (37 * i + width - time / (snow ? 4 : 1) % width) % width
            let y = (17 * i + i * i + time * (snow ? 1 : 3)) % 49
            if y > 25 && y < 39 && houses.contains(where: { abs($0.x - x) <= 12 }) { continue }
            if y < 18 && houses.contains(where: { abs($0.x - x) <= 6 && $0.state.needsAttention }) { continue }
            if snow {
                box(0xeaffff, x, y, 1, 1, i % 3 == 0 ? 0.96 : 0.55)
            } else if y > 41 {
                box(0xbde9ff, x, y, 3, 1, 0.37)
            } else {
                box(0xbde9ff, x, y, 1, 2, 0.48)
                box(0x9bd6f0, x + 1, y - 2, 1, 2, 0.39)
            }
        }
    }

    /// Once every few minutes a cat drifts across the harbor in a little balloon.
    func airship(_ frame: Int, _ houses: [Pier]) {
        let flight = frame % 2_880 - 1_103
        guard (0..<(width + 18)).contains(flight) else { return }
        let x = flight - 9, y = 6 + abs(flight / 8 % 6 - 3)
        guard !houses.contains(where: { abs($0.x - x) < 14 && $0.state.needsAttention }) else { return }
        box(ink, x - 3, y, 1, 8)
        box(ink, x + 3, y, 1, 8)
        for (row, span) in [3, 5, 6, 7, 7, 7, 6, 5, 4].enumerated() {
            box(ink, x - span, y - 5 + row, 2 * span + 1)
            box(0xf55c54, x - span + 1, y - 5 + row, 2 * span - 1)
            box(0xffcd6f, x - span / 2, y - 5 + row, span)
            box(cream, x - span / 3, y - 5 + row, 2)
        }
        box(ink, x - 2, y + 6, 5, 4)
        box(0xffb477, x - 2, y + 7, 5, 2)
        for dx in [-1, 1] {
            box(0xffb477, x + dx * 2, y + 6)
            box(ink, x + dx, y + 7)
        }
        box(ink, x - 3, y + 9, 7, 2)
        box(0xb96941, x - 2, y + 9, 5)
    }
}
