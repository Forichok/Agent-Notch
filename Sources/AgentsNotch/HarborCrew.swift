import SwiftUI
import NotchCore

extension Harbor {
    static func frame(_ date: Date) -> Int { Int(date.timeIntervalSinceReferenceDate * 8) }
    static let burstLength = 24

    func animated(_ houses: [Pier], reach: Int, frame: Int, bursts: [String: Int]) {
        ripples(houses, phase: frame / 5)
        airship(frame, houses)
        for h in houses {
            let time = frame + h.kind * 7
            if h.kind == 1 && h.state.isLive {
                glow(cream, h.x, 19, 9, CGFloat(abs(time / 2 % 16 - 8)) / 12)
            }
            if h.state.isLive {
                keeper(h.captain, h.state, h.x - min(17, reach), 39, time)
            }
            for (i, vendor) in h.couriers.prefix(reach < 17 ? 1 : 2).enumerated() {
                let distance = reach - 1
                let cycle = (time + i * distance) % (2 * distance)
                let dx = 1 + abs(cycle - distance)
                courier(vendor, h.x + dx, dx < 12 ? 38 : 36, time + i * 5, returning: cycle < distance)
            }
            if let start = bursts[h.id], (0..<Self.burstLength).contains(frame - start) {
                festival(h, frame - start)
            }
        }
        precipitation(frame, houses)
    }

    private func coat(_ vendor: Vendor) -> (light: Int, dark: Int) {
        switch vendor {
        case .claude: (0xff9750, 0xd54347)
        case .codex: (0x60edec, 0x277cb0)
        case .glm: (0xf9a8ff, 0x8c4abb)
        }
    }

    /// The keeper faces the desk. A bobble hat, square helmet and pointed hood distinguish the crews.
    private func keeper(_ vendor: Vendor, _ state: AgentState, _ x: Int, _ floor: Int, _ time: Int) {
        let c = coat(vendor)
        let hit = time / 2 % 3 == 0
        let lift = state == .working && time / 4 % 4 == 1 ? 1 : 0
        let y = floor - 8 - lift

        box(ink, x - 3, floor - 5, 7, 5)
        box(c.dark, x - 2, floor - 4, 5, 3)
        box(c.light, x - 2, floor - 4, 3, 2)
        box(ink, x - 1, floor - 1, 2)
        box(ink, x - 4, y, 9, 5)
        box(ink, x - 3, y - 1, 7, 7)
        box(c.dark, x - 3, y, 7, 5)
        box(c.light, x - 3, y, 7, 3)
        switch vendor {
        case .claude:
            box(ink, x - 3, y - 3, 3, 3)
            box(cream, x - 2, y - 2, 1, 2)
            box(c.light, x - 2, y - 1, 4)
            box(cream, x - 3, y, 6)
        case .codex:
            box(ink, x - 4, y - 1, 9, 2)
            box(c.light, x - 3, y, 7)
            box(0xe4ffff, x - 3, y, 3)
            box(c.light, x - 4, y + 2, 1, 2)
        case .glm:
            box(ink, x - 2, y - 3, 3, 4)
            box(c.light, x - 2, y - 1, 4)
            box(cream, x - 1, y - 2, 1, 2)
            box(cream, x - 3, y + 2)
        }
        box(ink, x - 2, y + 1, 6, 3)
        let eyes = state == .error ? 0xff7c79 : 0xfffcd3
        let eyeHeight = time % 43 < 2 || state == .done ? 1 : 2
        for eye in [x - 1, x + 2] { box(eyes, eye, y + 4 - eyeHeight, 1, eyeHeight) }
        switch state {
        case .working:
            box(ink, x + 2, floor - 2, 6, 2)
            box(ink, x + 5, floor - 5, 4, 4)
            box(0x5dd8ec, x + 6, floor - 4, 2, 3)
            box(0xc0fff0, x + 6, floor - 4, 2)
            box(0x85acab, x + 3, floor - 2, 4)
            box(cream, x + 2, floor - (hit ? 2 : 3), 2)
        case .waiting:
            let arm = time / 5 % 3 == 0 ? 1 : 0
            box(ink, x + 3, floor - 5 - arm, 5, 5)
            box(cream, x + 4, floor - 4 - arm, 3, 3)
            box(0xfaa043, x + 5, floor - 3 - arm)
        case .error:
            box(ink, x + 3, floor - 4, 4, 4)
            box(0xff604d, x + 4, floor - 3, 2, 2)
            box(0xffc478, x + 4, floor - 3)
            glow(0xff4b3b, x + 5, floor - 2, 5, hit ? 0.6 : 0.3)
        case .done: break
        }
    }

    private func courier(_ vendor: Vendor, _ x: Int, _ floor: Int, _ time: Int, returning: Bool) {
        let c = coat(vendor)
        let step = time / 2 % 2
        let y = floor - 6 - step
        let look = returning ? -1 : 1
        box(ink, x - 3, y, 7, 4)
        box(ink, x - 2, y - 1, 5, 7)
        box(c.light, x - 2, y, 5, 4)
        box(c.dark, x - 1, y + 4, 3)
        box(ink, x - 2 + look, y + 1, 5, 2)
        for eye in [x - 1, x + 1] {
            box(cream, eye + look, y + 2)
            box(ink, eye + step, floor - 1)
        }
        if returning {
            box(ink, x + 2, y + 2, 3, 4)
            box(0xffcb70, x + 3, y + 3, 2, 2)
            box(cream, x + 3, y + 3)
        }
    }

    /// A cutaway at the same quay. Keep the upper fourteen rows clear for the project name.
    func interior(_ h: Pier, frame: Int) {
        let x = min(max(28, h.x), width - 28)
        let lit = h.state.isLive
        let beam = 0x753e48
        glow(0xffac76, x, 33, 39, lit ? 0.46 : 0.22)
        box(ink, x - 25, 22, 51, 22)
        box(ink, x - 26, 42, 53, 3)
        box(0xa06652, x - 24, 23, 49, 20)
        box(lit ? 0x783c49 : 0x352e53, x - 22, 24, 45, 17)
        for dx in stride(from: -21, through: 21, by: 4) {
            box(ink, x + dx, 24, 1, 17, 0.19)
        }
        box(beam, x - 23, 40, 47, 2)
        box(0xffbf7c, x - 23, 40, 47)
        box(0xf18860, x - 23, 43, 47)
        box(ink, x - 22, 45, 45)
        for dx in [-23, 23] { box(0xffc589, x + dx, 24, 1, 19) }

        // Slate tiles, a striped awning and a little round window in the attic.
        for r in 0..<8 {
            let span = 19 + r
            box(ink, x - span - 1, 15 + r, span * 2 + 3, 3)
        }
        for r in 0..<7 {
            let span = 19 + r
            box(r == 0 ? h.roof : h.tile, x - span, 16 + r, span * 2 + 1)
            for u in stride(from: -span, to: span - 1, by: 6) {
                box(h.roof, x + u, 16 + r, r % 2 == 0 ? 3 : 1)
            }
        }
        for u in stride(from: -24, through: 23, by: 4) {
            box((u / 4).isMultiple(of: 2) ? h.roof : 0xffda91, x + u, 22, 4, 2)
        }
        box(ink, x - 4, 17, 9, 6)
        box(ink, x - 3, 16, 7, 8)
        box(lit ? cream : 0x527f98, x - 2, 18, 5, 4)
        box(beam, x, 18, 1, 4)
        box(beam, x - 2, 20, 5)
        // The back wall catches the light from the pendant and monitors.
        box(ink, x, 25, 1, 3)
        box(ink, x - 2, 27, 5, 2)
        box(lit ? cream : 0x988998, x - 1, 28, 3)
        if lit { glow(0xffbd66, x, 29, 13, 0.76) }
        for side in [-1, 1] {
            let shelf = x + side * 16
            box(ink, shelf - 4, 29, 9)
            for b in 0..<4 {
                let height = b % 3 + 2
                box([0xffc67d, 0x6dd6c2, 0xfb8452, 0xcca3ef][b], shelf - 4 + b * 2, 29 - height, 1, height)
            }
        }
        let time = frame + h.kind * 7
        keeper(h.captain, h.state, x - 14, 40, time)
        terminal(x - 5, lit, time)
        if let second = h.assistant {
            cg.saveGState()
            cg.translateBy(x: CGFloat(x * 2), y: 0)
            cg.scaleBy(x: -1, y: 1)
            keeper(second, h.assistantState, x - 14, 40, time + 7)
            terminal(x - 5, true, time + 7)
            cg.restoreGState()
        } else {
            // A sleeping cat curled up beneath a fern.
            box(ink, x + 14, 36, 5, 4)
            box(0xf38847, x + 15, 37, 3, 3)
            box(0x64bf8b, x + 16, 32, 1, 5)
            box(0x31968a, x + 17, 33, 3, 2)
            box(0xa0e28c, x + 13, 34, 3, 2)
            let y = time / 9 % 2 + 36
            box(ink, x + 4, y, 8, 41 - y)
            box(0xff9551, x + 5, y + 1, 6, 39 - y)
            box(0xffb874, x + 3, 36, 5, 4)
            box(0xffb874, x + 3, 35)
            box(0xffb874, x + 7, 35)
            box(ink, x + 4, 38)
            box(ink, x + 6, 38)
            box(cream, x + 9, 39, 3)
        }
    }

    private func terminal(_ x: Int, _ lit: Bool, _ time: Int) {
        box(ink, x - 4, 30, 8, 7)
        box(ink, x - 6, 37, 11)
        box(ink, x + 3, 37, 1, 3)
        box(0xdf9062, x - 5, 38, 8)
        guard lit else { return }
        box(0x134265, x - 3, 31, 6, 4)
        box(0x85ffe5, x - 3, 31, 4)
        box(0x85ffe5, x - 3, 33, 1 + time / 3 % 5)
        glow(0x3cffe2, x, 33, 7, 0.39)
    }

    private func festival(_ h: Pier, _ age: Int) {
        let dx = h.state.needsAttention ? (h.x > width / 2 ? -14 : 14) : 0
        let x = h.x + dx
        guard age >= 4 else {
            box(cream, x, 20 - age * 3, 1, 3)
            glow(0xff9a62, x, 20 - age * 3, 5, 0.8)
            return
        }
        let n = age - 4
        let opacity = min(1, CGFloat(20 - n) / 9)
        glow(0xff9951, x, 10, 14, opacity * 0.5)
        for i in 0..<16 {
            let angle = Double(i) * .pi / 8
            let radius = 2 + Double(min(n, 12)) * (i % 2 == 0 ? 1.0 : 0.65)
            let px = x + Int((cos(angle) * radius).rounded())
            let py = 9 + Int((sin(angle) * radius).rounded()) + n * n / 33
            let color = [0xffe87d, 0x89fff7, 0xff8e89, cream][i % 4]
            box(color, px, py, i % 2 + 1, 1, opacity)
            box(cream, px, py - 1, 1, 1, opacity * 0.65)
        }
    }
}
