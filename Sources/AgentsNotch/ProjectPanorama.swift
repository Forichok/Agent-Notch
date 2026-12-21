import SwiftUI
import NotchCore

struct ProjectPanorama: View {
    let projects: [ProjectNode]
    let focused: String?
    // The day view owns its clock. A frame is 1/8 s, independent of the scrubbed wall time.
    var replayDate: Date? = nil
    var replayFrame: Int = 0
    var replayBursts: [String: Int] = [:]
    let onPick: (String) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.surfaceActive) private var active
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.calendar) private var calendar
    @State private var hovered: String?
    @State private var page: Int?
    @State private var visiting: String?
    @State private var fireworks: [String: Int] = [:]

    private var running: Bool { active && replayDate == nil && !reduceMotion }

    var body: some View {
        TimelineView(SurfaceSchedule(interval: 900, active: active && replayDate == nil)) { tick in
            scene(date: replayDate ?? tick.date)
        }
        .onChange(of: running ? HarborTurns(projects) : nil) { previous, current in
            guard let previous, let current else { fireworks = [:]; return }
            let now = Harbor.frame(Date())
            fireworks = fireworks.filter { now - $0.value < Harbor.burstLength }
            for project in current.finished(since: previous) { fireworks[project] = now }
        }
        .task(id: hovered) {
            guard let hovered else { visiting = nil; return }
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            visiting = hovered
        }
    }

    private func scene(date: Date) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            let ordered = projects.sorted { $0.id < $1.id }
            let step = max(46, size.height * 0.56)
            let paged = ordered.count > min(Harbor.capacity, Int(size.width / step))
            let end: CGFloat = paged ? 36 : 0
            let capacity = min(Harbor.capacity, max(1, Int((size.width - end) / step)))
            let count = max(1, (ordered.count + capacity - 1) / capacity)
            let selected =
                ordered.firstIndex { $0.id == focused }
                ?? ordered.firstIndex { $0.worst.needsAttention } ?? 0
            let index = min(page ?? (selected / capacity), count - 1)
            let visible = ordered.dropFirst(index * capacity).prefix(capacity)
            let slot = (size.width - end) / CGFloat(max(1, visible.count))
            let scale = max(1, size.height / 48)
            let houses = Harbor.piers(visible, spacing: slot / scale, focused: focused, hovered: active ? hovered : nil)
            let width = max(1, Int(ceil(size.width / scale)))
            let strip = HarborStrip(
                width: width, scale: scale, colors: HarborPalette(theme: theme.id, calendar: calendar, date: date),
                houses: houses, reach: Harbor.reach(spacing: slot / scale))
            ZStack(alignment: .leading) {
                strip.equatable().allowsHitTesting(false).accessibilityHidden(true)
                TimelineView(SurfaceSchedule(interval: 0.25, active: running)) { tick in
                    let frame = running ? Harbor.frame(tick.date) : (reduceMotion ? 0 : max(0, replayFrame))
                    let bursts = running ? fireworks : (reduceMotion ? [:] : replayBursts)
                    let visit = houses.first { $0.hovered && $0.id == visiting }
                    ZStack {
                        strip.paint { harbor in
                            harbor.animated(houses, reach: strip.reach, frame: frame, bursts: bursts)
                        }
                        if let visit {
                            let anchor = UnitPoint(x: CGFloat(visit.x) / CGFloat(width), y: 0.8)
                            Color.black.opacity(0.48).transition(.opacity)
                            strip.paint { harbor in harbor.interior(visit, frame: frame) }
                                .transition(.scale(scale: 0.74, anchor: anchor).combined(with: .opacity))
                        }
                    }
                    .animation(active && !reduceMotion ? .easeOut(duration: 0.16) : nil, value: visit?.id)
                }
                .allowsHitTesting(false).accessibilityHidden(true)
                HStack(spacing: 0) {
                    ForEach(houses) { pier in
                        Button {
                            onPick(pier.id)
                        } label: {
                            Color.clear.frame(width: slot).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: pier.id))
                        .accessibilityValue(Text(pier.status))
                        .accessibilityHint(pier.selected ? Loc.t("Show all projects", "Показать все проекты")
                                                        : Loc.t("Focus on this project", "Выбрать проект"))
                        .accessibilityAddTraits(pier.selected ? .isSelected : [])
                        .onHover { inside in
                            if inside { hovered = pier.id } else if hovered == pier.id { hovered = nil }
                        }
                    }
                    if paged {
                        let next = Loc.t("Next projects", "Следующие проекты")
                        Button {
                            hovered = nil
                            page = (index + 1) % count
                        } label: {
                            VStack(spacing: 2) {
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                                Text("\(index + 1)/\(count)").font(.system(size: 9, weight: .medium))
                            }
                            .foregroundStyle(.white).padding(5)
                            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
                            .frame(width: end).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(next).accessibilityLabel(next)
                        .accessibilityValue("\(index + 1)/\(count)")
                    }
                }
            }
            .overlay(alignment: .top) {
                if active, let pier = houses.first(where: { $0.hovered }) {
                    Text(verbatim: "\(pier.id) · \(pier.status)")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        .lineLimit(1).truncationMode(.middle).padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 5))
                        .padding(3).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .clipped()
        }
        .onChange(of: focused) {
            page = nil; hovered = nil
        }
        .onChange(of: active) { if !active { hovered = nil; page = nil } }
    }
}

/// Only a session observed on both sides of the transition can launch a rocket.
/// Hiding finished rows, opening a panel or jumping in the replay cannot invent a completion.
struct HarborTurns: Equatable {
    var live = Set<Agent.ID>()
    var completed: [Agent.ID: ProjectNode.ID] = [:]

    init(_ projects: [ProjectNode]) {
        for project in projects {
            for agent in project.all {
                if agent.state.isLive { live.insert(agent.id) }
                else if !agent.interrupted { completed[agent.id] = project.id }
            }
        }
    }

    func finished(since previous: Self) -> Set<ProjectNode.ID> {
        Set(previous.live.compactMap { completed[$0] })
    }
}

/// Keep the painted shore independent of the animation clock, including while scrubbing a replay.
private struct HarborStrip: View, Equatable {
    let width: Int
    let scale: CGFloat
    let colors: HarborPalette
    let houses: [Pier]
    let reach: Int

    var body: some View {
        paint(opaque: true) { $0.draw(houses, reach: reach) }
    }

    func paint(opaque: Bool = false, _ draw: @escaping (Harbor) -> Void) -> some View {
        Canvas(opaque: opaque) { context, _ in
            context.withCGContext { cg in
                cg.scaleBy(x: scale, y: scale)
                cg.setShouldAntialias(false)
                draw(Harbor(cg: cg, width: width, colors: colors))
            }
        }
    }
}

struct Pier: Identifiable, Equatable {
    let id: String
    let state: AgentState
    let kind, x: Int
    let selected, hovered: Bool
    let captain: Vendor
    let assistant: Vendor?
    let assistantState: AgentState
    let couriers: [Vendor]

    init(project: ProjectNode, kind: Int, x: Int, selected: Bool, hovered: Bool) {
        id = project.id
        state = project.worst
        self.kind = kind
        self.x = x
        self.selected = selected
        self.hovered = hovered
        let live = project.sessions.filter(\.isLive)
        captain = (live.first ?? project.sessions.first)?.agent.vendor ?? .codex
        let helpers = live.flatMap(\.liveKids)
        let second = live.dropFirst().first?.agent ?? helpers.first
        assistant = second?.vendor
        assistantState = second?.state ?? .done
        couriers = helpers.prefix(2).map(\.vendor)
    }

    var roof: Int { [0xff8461, 0xf46059, 0x6ddbd5, 0xa9a2ff, 0xfbbe4d, 0x70c7eb, 0xe68c80][kind] }
    var tile: Int { [0xa54250, 0xad304d, 0x236483, 0x584b93, 0xbd5e39, 0x2d5898, 0x874957][kind] }

    var status: String {
        switch state {
        case .working: Loc.t("Working", "Работает")
        case .waiting: Loc.t("Waiting for you", "Ждёт ответа")
        case .error: Loc.t("Error", "Ошибка")
        case .done: Loc.t("Done", "Готово")
        }
    }
}

struct HarborPalette: Equatable {
    let weather: HarborWeather
    let light: Bool
    let sky, mountains, sea: [Int]

    init(theme: ThemeID, calendar: Calendar, date: Date) {
        let hour = calendar.component(.hour, from: date)
        weather = HarborWeather(calendar: calendar, date: date)
        light = (6..<19).contains(hour)
        if weather.wet && light {
            sky = [0x385887, 0x97b1ca, 0xf7d9d5]
            mountains = [0x798fb3, 0x46688d, 0x223e60]
            sea = [0x4b94af, 0x162e59]
        } else if (6..<9).contains(hour) {
            sky = [0x878ae9, 0xffc7ba, 0xffdf94]
            mountains = [0xb080ab, 0x715992, 0x413464]
            sea = [0xb38ab3, 0x413469]
        } else if (9..<17).contains(hour) {
            sky = [0x358aca, 0x77d6e5, 0xffe6bc]
            mountains = [0x87a5c4, 0x5478a1, 0x2d506b]
            sea = [0x4abbd1, 0x204869]
        } else if light {
            sky = [0x7549af, 0xfd836e, 0xffd47e]
            mountains = [0xb75e8a, 0x713e83, 0x452a60]
            sea = [0xca6681, 0x402755]
        } else if theme == .paper || theme == .console || theme == .brutal || theme == .ducks {
            sky = [0x243761, 0x6772b2, 0xffb08a]
            mountains = [0x8c79b4, 0x515e8f, 0x314669]
            sea = [0x5a75a4, 0x202c55]
        } else if theme == .pixel {
            sky = [0x131441, 0x5347bf, 0xfe8a9b]
            mountains = [0x6a53ae, 0x493f92, 0x242659]
            sea = [0x524b9b, 0x15194a]
        } else if theme == .midnight {
            sky = [0x0d102c, 0x433678, 0xd97b9d]
            mountains = [0x624a8e, 0x393367, 0x1e1b45]
            sea = [0x3e407d, 0x0d1027]
        } else {
            sky = [0x071325, 0x25517b, 0xf99582]
            mountains = [0x525985, 0x2a4266, 0x13253d]
            sea = [0x285877, 0x071729]
        }
    }
}

/// A 48-pixel-high strip. Water and starlight tick independently of the painted shore.
struct Harbor {
    static let capacity = buildings.count

    static func piers(_ projects: ArraySlice<ProjectNode>, spacing: CGFloat, focused: String? = nil,
                      hovered: String? = nil) -> [Pier] {
        let kinds = buildingKinds(projects)
        return projects.enumerated().map { i, project in
            Pier(
                project: project, kind: kinds[i], x: Int(((CGFloat(i) + 0.5) * spacing).rounded()),
                selected: project.id == focused, hovered: project.id == hovered)
        }
    }

    static func reach(spacing: CGFloat) -> Int { min(28, max(10, Int(spacing / 2) - 4)) }

    /// Pick a repeatable silhouette from the name, so sorting by urgency never moves a landmark.
    static func buildingKinds(_ projects: ArraySlice<ProjectNode>) -> [Int] {
        var assigned = Set<Int>()
        return projects.map { project in
            let key = project.id.utf8.reduce(UInt(0)) { ($0 &* 31) &+ UInt($1) }
            var kind = (Int(key % UInt(capacity)) + 1) % capacity
            if assigned.count == capacity { assigned.removeAll(keepingCapacity: true) }
            while assigned.contains(kind) { kind = (kind + 1) % capacity }
            assigned.insert(kind)
            return kind
        }
    }

    let cg: CGContext
    let width: Int
    let colors: HarborPalette
    let ink = 0x090d23
    let cream = 0xfff5c2

    func color(_ rgb: Int, _ a: CGFloat = 1) -> CGColor {
        CGColor(
            red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: a)
    }

    func box(_ rgb: Int, _ x: Int, _ y: Int, _ w: Int = 1, _ h: Int = 1, _ opacity: CGFloat = 1) {
        cg.setFillColor(color(rgb, opacity))
        cg.fill(CGRect(x: x, y: y, width: w, height: h))
    }

    func wash(_ values: [Int], from y: Int, to end: Int) {
        let stops = values.map { color($0) } as CFArray
        if let gradient = CGGradient(colorsSpace: nil, colors: stops, locations: nil) {
            cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: y), end: CGPoint(x: 0, y: end), options: [])
        }
    }

    func glow(_ rgb: Int, _ x: Int, _ y: Int, _ radius: CGFloat, _ opacity: CGFloat) {
        let center = CGPoint(x: x, y: y)
        let stops = [color(rgb, opacity), color(rgb, 0)] as CFArray
        if let gradient = CGGradient(colorsSpace: nil, colors: stops, locations: nil) {
            cg.drawRadialGradient(
                gradient, startCenter: center, startRadius: 0,
                endCenter: center, endRadius: radius, options: [])
        }
    }

    func draw(_ houses: [Pier], reach: Int) {
        wash(colors.sky, from: 0, to: 29)
        wash(colors.sea, from: 29, to: 48)
        let moon = houses.count > 1 ? (houses[0].x + houses[1].x) / 2 : width / 4
        if colors.weather.season == .winter && !colors.light { aurora() }
        glow(cream, moon, 9, 17, 0.29)
        if colors.light {
            for (x, y) in [(width / 7, 8), (width * 2 / 3, 12), (width * 5 / 6, 6)] {
                box(0xffefd1, x - 10, y, 23, 1, 0.62)
                box(0xfff6d5, x - 5, y - 1, 14, 1, 0.7)
                box(0xfff6d5, x - 2, y - 2, 6, 1, 0.7)
            }
        }
        for i in 0..<(width / 4) where !colors.light {
            let x = (i * 73 + i * i * 7) % width
            let y = 1 + (i * 17 + 7) % 19
            if abs(moon - x) > 6 { box(0xe4faff, x, y, 1, 1, i % 4 == 0 ? 0.85 : 0.46) }
        }
        for (row, span) in [2, 3, 4, 5, 5, 5, 5, 4, 3, 2].enumerated() {
            let eclipse = [2, 4, 6, 7, 7, 6, 4, 0, 0, 0][row]
            box(cream, moon - span, 4 + row, 2 * span - (colors.light ? 0 : eclipse))
        }
        for (x, y) in [(width / 9, 14), (3 * width / 5, 17), (width - 15, 11)] {
            box(0xffb8b2, x - 12, y, 26, 1, 0.25)
            box(0xffcfb2, x - 6, y - 1, 11, 1, 0.19)
            box(0xffdec7, x - 2, y - 2, 5, 1, 0.13)
            box(0xffdac9, x - 20, y + 1, 6, 1, 0.27)
        }
        if colors.weather.wet {
            box(0x475777, 0, 0, width, 29, 0.23)
            for x in stride(from: moon - 12, through: width, by: 60) {
                box(0xcedbfa, x, 11, 34, 1, 0.49)
                box(0xcedbfa, x + 5, 10, 21, 1, 0.42)
                box(0xcedbfa, x + 14, 9, 10, 1, 0.33)
            }
        }
        ridge(
            [
                (0, 17), (9, 12), (18, 21), (23, 19), (30, 23), (38, 16), (42, 20), (49, 23),
                (61, 18), (65, 20), (75, 12), (81, 19), (92, 23), (99, 15), (100, 15),
            ], layer: 0)
        ridge(
            [
                (0, 20), (5, 17), (17, 24), (26, 22), (32, 26), (50, 21), (68, 25), (85, 18),
                (90, 21), (100, 16),
            ], layer: 1)
        for i in 0..<(width / 3) {
            let x = i * 3, h = (i * i * 3 + i * 5 + 2) % 7
            box(colors.mountains[2], x, 28 - h, 4, h + 1)
            if i % 3 != 0 { box(0xffc690, x, 27 - h / 2, 1, 1, 0.77) }
            if i % 4 == 0 { box(0xffb879, x, 29, 1, 3, 0.35) }
        }
        for i in 0..<width / 2 {
            box(i % 3 == 0 ? 0x98dafc : ink, (i * 37) % width, 29 + (i * 13) % 19, 1 + i % 6, 1, 0.22)
        }
        for (y, span) in [9, 5, 0, 11, 6, 3, 7, 0, 4, 2, 6, 0, 3, 0, 1].enumerated() {
            box(cream, moon - span / 2 + y % 3 - 1, 29 + y, span, 1, y % 3 == 0 ? 0.55 : 0.3)
        }
        for edge in [0, width] {
            box(ink, edge - 12, 35, 24, 4)
            box(ink, edge - 8, 39, 16, 2)
            for i in [-2, 0, 2] { pine(edge + 4 * i, 35, i == 0 ? 21 : 13) }
        }
        if houses.count < 2 {
            sailboat(width * 4 / 5, 35)
        }
        for (start, end) in zip(houses, houses.dropFirst()) {
            bridge(from: start.x + 10, to: end.x - 10)
        }
        if let last = houses.last, !last.couriers.isEmpty {
            bridge(from: last.x + 10, to: last.x + reach + 3)
        }
        for house in houses {
            if house.state.isLive { landing(house.x, distance: min(17, reach)) }
            draw(house)
        }
    }

    private func landing(_ x: Int, distance: Int) {
        let start = x - distance - 4
        box(ink, start, 38, distance + 4, 3)
        box(0x945269, start, 39, distance + 4)
        for dx in [1, distance - 3] {
            box(ink, start + dx, 37, 2, 6)
            box(0xfac687, start + dx, 37, 2)
            box(ink, start + dx - 1, 44, 4, 1, 0.45)
        }
    }

    func sailboat(_ x: Int, _ y: Int) {
        box(ink, x - 6, y, 13)
        box(ink, x - 4, y + 1, 9)
        box(ink, x, y - 10, 1, 10)
        for i in 0..<7 {
            let span = 1 + i / 2
            box(0xe4c3b4, x - span, y - 8 + i, span)
            box(0x9f84ab, x + 1, y - 8 + i, span)
        }
        box(0xff8259, x + 1, y - 10, 3)
        box(cream, x - 3, y - 1, 2)
        box(ink, x - 3, y + 3, 7, 1, 0.6)
        box(0xe4c3b4, x - 2, y + 5, 3, 1, 0.54)
    }

    func bridge(from start: Int, to end: Int) {
        guard end > start else { return }
        box(ink, start, 35, end - start, 2)
        box(0xb68488, start, 35, end - start)
        for x in stride(from: start + 3, to: end - 2, by: 6) {
            box(ink, x, 33, 1, 6)
            box(0x706389, x, 33)
            box(ink, x - 1, 39, 3, 1, 0.4)
        }
        if end - start > 20 {
            let x = (start + end) / 2
            box(ink, x, 29, 1, 7)
            box(ink, x - 1, 28, 3, 4)
            box(0xffb978, x, 29, 1, 2)
            glow(0xffb978, x, 30, 5, 0.55)
            box(0xffb978, x - 1, 40, 3, 1, 0.52)
            box(0xffb978, x, 42, 2, 1, 0.32)
        }
    }

    func ridge(_ peaks: [(Int, Int)], layer: Int) {
        for (a, b) in zip(peaks, peaks.dropFirst()) {
            let start = a.0 * width / 100, length = b.0 * width / 100 - start
            for i in 0..<length {
                let x = start + i, y = a.1 + (b.1 - a.1) * i / length + (x % 7 == 0 ? 1 : 0)
                box(colors.mountains[layer], x, y, 1, 29 - y)
                if layer == 0 && y <= 17 {
                    box(b.1 < a.1 ? 0xffb4bd : 0xb99acb, x, y, 1, 1 + (17 - y) / 2 + i % 3, 0.71)
                }
            }
        }
    }

    func pine(_ x: Int, _ base: Int, _ height: Int) {
        let leaves = colors.weather.leaves
        let peak = base - height
        box(ink, x, peak, 1, height)
        if colors.weather.season == .spring || colors.weather.season == .autumn {
            let r = height / 3
            for (dx, dy) in [(-r / 2, 4), (r / 2, 3), (0, 0)] {
                let w = r / 2 + 1
                box(ink, x + dx - w, peak + dy + 1, 2 * w + 1, 2 * w)
                box(leaves.dark, x + dx - w, peak + dy + 1, 2 * w, w + 1)
                box(leaves.light, x + dx - w + 1, peak + dy, w + 1, 2)
                box(leaves.light, x + dx - w, peak + dy + 3, 2)
                box(leaves.dark, x + dx, peak + dy + w + 2, 2)
            }
            return
        }
        for i in 1..<height - 1 {
            let r = i / 5 + (i.isMultiple(of: 3) ? 1 : 0)
            let left = x - r
            box(ink, left, peak + i, 2 * r + 1)
            if i % 3 == 2 {
                box(leaves.dark, left, peak + i, r + 1)
                box(leaves.light, left, peak + i, max(1, r / 2))
                box(leaves.dark, x + r, peak + i)
            }
        }
    }

    /// Front faces catch the last sun. Lowercase tiles are the unlit side of a roof or wall.
    private static let cottage = """
        ...............kkk
        ...............Swk
        .....RRRRRRRRRRwwk
        ....RWrRRRrRRRrRr
        ...RWwwrRrrrRrrrRr
        ..RWwkkwrRrRrrRrrRr
        .RWwkLLkwrrrrrrrrrrr
        RWwwkffkwwrkkkkkkkkkk
        kkWWwwwwWkkWWWWwwwsk
        .wkkkkkkkwskkkkkkksk
        .WkLLkLLkwskLLkLLksk
        .Wkffkffkwskffkffksk
        .Wkkkkkkkwskkkkkkksk
        .wwwkkkwwwssssswwssk
        .WWwkLkwWwsppppwwssk
        .wwskfkswwsppppwwssk
        """
    private static let lighthouse = """
        .........RRR
        ........RrrrR
        .......Rrrrrrr
        ........kLLLk
        ........kLWLk
        ......k.kfffk.k
        ......kkkkkkkkk
        .......kWWwwsk
        ........WWwss
        ........Rrkrr
        ........Rrrrr
        .......kWWwwss
        .......kWWkwss
        ...RRRRRrrrrrrr
        ..RrrRrrRrrrrrr
        .RrrrrrrWWwwsss
        kkWwwwwkWkkkwss
        .wkLLkwkWkLkwss
        .wkffkwkWkfkwss
        .wwwwwwkwkkkwss
        """
    private static let observatory = """
        ...............kR
        .............kRRr
        ...........kRRr
        ........RRRkr
        ......RRRRRkkrr
        .....RRRRRrrkrrr
        ....RWRRRRrrrkrrr
        ....RRRrrrrrrkrrr
        ...Rrrrrrrrrrrkrrr
        ...kkkkkkkkkkkkkkk
        ....Wwwwwwwwwwsss
        ....WkLLkLLkLLkss
        ....Wkffkffkffkss
        ..kkkkkkkkkkkkkkkkk
        ..WRRrRrRrRrRrRrrrr
        .krrrrrrrrrrrrrrrrrk
        ..Wwwwwwkkkwwwsssss
        ..WkLLkwkLkwkkkssss
        ..WkffkwkfkwkLkssss
        ..wwwwwwkkkwkfkssss
        """
    private static let workshop = """
        .............kkk
        .............Rrk
        .............Rrk
        .............Wwk
        .............wwk
        ....R.......RRrk
        ...Rr......RrRrk
        ..Rwr.....RwrRrk
        .Rwwr....RwwrRrk
        Rwwwr...RwwwrRrk
        wkkkw..RwkkkwRrk
        wkLkw.RwwkLkwRrk
        wkfkwRwwwkfkwRrkkkk
        kkkkkkkkkkkkkkkkkkkk
        WRRRRRRRRRRRRrrrrrr
        wkkkkkkkwkkkkkwwsss
        wkLLkLLkwkLLLkwwsss
        wkffkffkwkfffkwwsss
        wkkkkkkkwkfffkwwsss
        """
    private static let inn = """
        .........k
        ........kRk
        ........RRr
        .......RWRrr
        ......RWWwrrr
        .....RWkkkwrrr
        ....RwwkLkwrrrr
        ...RRwwkfkwrrrrr
        ..RRRwwwwwwrrrrrr
        .kkkkkkkkkkkkkkkkk
        ..Wwwwwwwwwwwwsss
        ..WkLLkwkLLkwkLks
        ..Wkffkwkffkwkfks
        ..Wkkkkkkkkkkkkks
        .RRRRRWWRRWWRRrrrR
        .rrrRrwwrrwwrrrrrr
        ..Wwwwwwwwwwwwsss
        ..WkLLLkwkkkwkLks
        ..WkfffkwkLkwkfks
        ..wkfffkwkfkwkkks
        """

    private static let boathouse = """
        ..............k
        ..............kRRR
        ..............krr
        ..............k
        .....RRRRRRRRRRR
        ....RwwRRRRRrRRRr
        ...RWwwwRrrRrrRrrr
        ..RWwkkwwRrrrrrrrrr
        .RWwkLLkwwRrrrrrrrrr
        kkkkkkkkkkkkkkkkkkkkk
        .Wwwwwwwwwwwwwwwwwss
        .WkLLLkLLLkwkLLkLLks
        .Wkfffkfffkwkffkffks
        .wkkkkkkkkkwwwwwwwss
        .WkrrrRrrrkwkLLkLLks
        .WkrrRRRrrkwkffkffks
        .wkkkkkkkkkwwwwwwwss
        """
    private static let clocktower = """
        .......RR
        ......RRrr
        .....RWRrrr
        ....RWRrrrrr
        ...kkkkkkkkkk
        ....WWkLLkrss
        ....WkLkLLkss
        ....WkLkkLkss
        ....WwkLLkwss
        ...kkkkkkkkkk
        ....WwwwwwsRRRRR
        ....WkLLkwsrRrRRr
        ....Wkffkwsrrrrrrr
        ....Wwwwwwskkkkkkkk
        ..RRRRRRRRRrwwwwss
        .RrrRrrRrrRrrkkkss
        ..WwwwwwwwwskLLLks
        ..WkLkwkLkwskfffks
        ..Wkfkwkfkwskfffks
        ..wwwwwwwwwswwwwss
        """
    private static let buildings = [cottage, lighthouse, observatory, workshop, inn, boathouse, clocktower]
        .map { $0.split(separator: "\n") }

    func draw(_ house: Pier) {
        let x = house.x
        let kind = house.kind
        let sprite = Self.buildings[kind]
        let roof = house.roof, tile = house.tile
        let top = 35 - sprite.count
        let selected = house.selected || house.hovered
        let lit = house.state != .done
        let lamp = house.state == .error ? 0xff6d73 : 0xffcf72
        let highlight = colors.light ? 0xfffaff : 0x96fff4
        if selected { glow(highlight, x, 27, 21, 0.6) }
        pine(x - 10, 35, kind % 2 == 1 ? 10 : 14)
        pine(x + 9, 35, kind % 2 == 1 ? 16 : 9)
        box(ink, x - 12, 35, 25, 3)
        box(ink, x - 9, 38, 19, 1)
        box(ink, x - 5, 39, 11, 1)
        box(selected ? highlight : 0x7271a2, x - 11, 35, 23)
        for i in [-10, -7, 7, 10] {
            box(ink, x + i, 34, 1, 6)
            box(0xe4ae8f, x + i, 34)
        }
        let palette: [Character: Int] = [
            "k": ink, "R": roof, "r": tile, "W": 0xffdea6, "w": 0xb2898a, "s": 0x53476a,
            "L": lit ? cream : 0x486684, "f": lit ? 0xff9a45 : 0x293f59, "p": 0x417068,
        ]
        for (row, line) in sprite.enumerated() {
            if let a = line.firstIndex(where: { $0 != "." }), let b = line.lastIndex(where: { $0 != "." }) {
                let start = line.distance(from: line.startIndex, to: a)
                let span = line.distance(from: a, to: b)
                box(ink, x - 11 + start, top + row - 1, span + 3, 3)
            }
        }
        for (row, line) in sprite.enumerated() {
            for (i, key) in line.enumerated() {
                if let rgb = palette[key] { box(rgb, x - 10 + i, top + row) }
            }
        }
        if colors.weather.season == .winter {
            // Snow stays on the first upward-facing row of tiles, leaving the windows legible.
            var covered = Set<Int>()
            for (row, line) in sprite.enumerated() {
                for (i, key) in line.enumerated() where key != "." && covered.insert(i).inserted {
                    guard key == "R" || key == "r" else { continue }
                    box(i % 5 == 0 ? 0xb5dcff : 0xebf7ff, x - 10 + i, top + row)
                }
            }
        }
        if lit {
            glow(lamp, x - 5, 31, 8, 0.27)
            glow(lamp, x + 3, 30, 7, 0.24)
            if kind == 1 { glow(cream, x, top + 4, 7, 0.63) }
        }
        if house.state.needsAttention {
            let error = house.state == .error
            let y = top - 8
            glow(lamp, x, y, 9, 0.5)
            box(ink, x - 5, y - 4, 11, 8)
            box(ink, x - 4, y - 5, 9, 10)
            box(lamp, x - 4, y - 3, 9, 6)
            box(lamp, x - 3, y - 4, 7, 8)
            box(lamp, x - 1, y + 4, 3)
            box(lamp, x, y + 5)
            if error {
                box(ink, x - 1, y - 3, 2, 4)
            } else {
                box(ink, x - 2, y - 3, 4)
                box(ink, x - 2, y - 2)
                box(ink, x + 1, y - 2, 2, 2)
                box(ink, x - 1, y, 3)
            }
            box(ink, x - 1, y + 2, 2)
        }
        if selected {
            box(highlight, x - 9, 37, 19)
            box(highlight, x - 3, 38, 7)
            box(highlight, x - 1, 39, 3)
            glow(highlight, x, 38, 6, 0.4)
        }
    }

    func ripples(_ houses: [Pier], phase: Int) {
        for h in houses where h.state.isLive || h.selected {
            let tint = h.state == .error ? 0xff6969 : (h.selected ? 0x84f9ff : 0xffc267)
            for i in 0..<7 {
                let shift = (phase + i * 3 + h.kind) % 8
                let x = h.x + abs(shift - 4) - 4 + (i * 7) % 11 - 6
                box(tint, x, 40 + i, 1 + (i * 3) % 5, 1, i % 2 == 0 ? 0.58 : 0.24)
            }
        }
        guard !colors.light else { return }
        for i in 0..<4 {
            let x = (1 + i * 3) * width / 12, y = 3 + (i * 5) % 8
            guard !houses.contains(where: { abs($0.x - x) <= 6 && $0.state.needsAttention }) else { continue }
            let alpha = CGFloat(abs((phase + i * 3) % 10 - 5)) / 7
            box(cream, x - 1, y, 3, 1, alpha)
            box(cream, x, y - 1, 1, 3, alpha)
        }
    }
}
