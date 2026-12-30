import SwiftUI
import WidgetKit

/// The gallery, in-app preview and WidgetKit use the same layouts and links.
struct Glance<Refresh: View>: View {
    let feed: Feed
    let machine: String?
    let family: WidgetFamily
    let date: Date
    let board: Board
    @ViewBuilder let refresh: () -> Refresh
    @Environment(\.widgetRenderingMode) private var rendering
    @Environment(\.showsWidgetContainerBackground) private var showsBackground

    init(feed: Feed, machine: String?, family: WidgetFamily, date: Date,
         @ViewBuilder refresh: @escaping () -> Refresh) {
        self.feed = feed
        self.machine = machine
        self.family = family
        self.date = date
        board = Board(feed.snapshot, machine: machine)
        self.refresh = refresh
    }

    private var color: Bool {
        Bundle.main.bundleURL.pathExtension == "app" || (rendering == .fullColor && showsBackground)
    }
    private var main: Color { color ? Harbor.text : .primary }
    private var muted: Color { color ? Harbor.mist : .secondary }
    private var action: Color { color ? Harbor.warm : .primary }
    private var stale: Bool {
        guard let t = board.capturedAt else { return true }
        return date.timeIntervalSince1970 - t >= 3600
    }

    private var info: String {
        if feed.mode == .demo { return tr("Demo", "Пример") }
        let host = family == .systemSmall ? board.visible.first : nil
        guard let generatedAt = host?.checkedAt ?? board.capturedAt else { return "" }
        let time = Moment.time(generatedAt, now: date)
        if feed.offline || host?.health == .offline || (machine != nil && board.groups.first?.host.health == .offline) {
            return tr("Offline", "Нет связи") + " · " + time
        }
        if feed.mode == .saved { return tr("Saved", "Снимок") + " · " + time }
        if feed.redacted { return tr("Hidden", "Скрыто") + " · " + time }
        if stale { return tr("As of", "На") + " " + time }
        if board.groups.contains(where: { $0.host.health != .online }) { return "⚠ " + time }
        return time
    }

    var body: some View {
        switch family {
        case .accessoryInline, .accessoryCircular, .accessoryRectangular:
            lockScreen.widgetURL(board.lockRoute.url)
        default:
            Group {
                if board.visible.isEmpty { empty }
                else if family == .systemSmall, let first = board.visible.first { small(first) }
                else { roster }
            }
            .foregroundStyle(main)
            .widgetURL(destination)
            .fontDesign(.rounded)
            .privacySensitive()
        }
    }

    private var destination: URL {
        if family == .systemSmall, let first = board.visible.first { return first.id.url }
        return machine.map { MobileRoute.host($0).url } ?? MobileRoute.overview.url
    }

    @ViewBuilder private var lockScreen: some View {
        if feed.snapshot == nil || board.groups.isEmpty {
            Label("Agent Notch", systemImage: "link.badge.plus")
        } else {
            let alert = feed.offline || stale || feed.mode != .paired || board.groups.contains { $0.host.health != .online }
            let mark = alert ? "clock" : "bubble.left.fill"
            switch family {
            case .accessoryCircular:
                VStack(spacing: 0) {
                    Image(systemName: mark).font(.caption2)
                    Text("\(board.attention)").font(.title2.bold()).monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tr("Needs attention", "Требуют внимания") + " \(board.attention)")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label("Agent Notch", systemImage: mark).font(.headline).widgetAccentable()
                    Text(tr("Need attention", "Внимание") + " \(board.attention)")
                    Text(tr("Working", "В работе") + " \(board.working)")
                }
                .lineLimit(1).minimumScaleFactor(0.75)
            default:
                Label(tr("Alerts \(board.attention) · Active \(board.working)",
                         "Внимание \(board.attention) · В работе \(board.working)"), systemImage: mark)
            }
        }
    }

    @ViewBuilder private var backdrop: some View {
        if color {
            ZStack {
                HarborImage()
                LinearGradient(colors: [Harbor.night.opacity(0.95), Harbor.night.opacity(0.80),
                                        Harbor.night.opacity(0.20)], startPoint: .leading, endPoint: .trailing)
            }
        }
    }

    private var roster: some View {
        GeometryReader { geo in
            let xl = family == .systemExtraLarge
            let medium = family == .systemMedium
            let extra = board.groups.count - columnCount(geo.size.width)
            let height = min(medium ? 39.0 : 55, geo.size.height * (medium ? 0.235 : 0.14))
            let capacity = medium ? 3 : max(3, Int((geo.size.height - height - (xl ? 42 : 10)) / 41))
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    if machine != nil, let host = board.groups.first?.host, !feed.redacted {
                        Text(host.label).font(.system(size: 13, weight: .bold)).privacySensitive()
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: board.attention > 0 ? "bubble.left.fill" : "checkmark.circle.fill")
                                .font(.system(size: 11)).accessibilityHidden(true)
                            Text(tr("\(board.attention) to review", "Внимание · \(board.attention)")).monospacedDigit()
                        }
                        .foregroundStyle(board.attention == 0 ? main : action)
                        .font(.system(size: medium ? 12 : 14, weight: .bold))
                        .widgetAccentable()
                    }
                    if !medium {
                        Text("·  " + tr("\(board.working) working", "В работе \(board.working)"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    if xl && extra > 0 {
                        Link(destination: MobileRoute.overview.url) {
                            Label("+\(extra)", systemImage: "desktopcomputer")
                                .font(.system(size: 12, weight: .bold))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.primary.opacity(0.14), in: Capsule())
                        }
                        .accessibilityLabel(tr("More computers", "Другие машины") + " \(extra)")
                    }
                    Spacer(minLength: 0)
                    Text(info).font(.system(size: medium ? 11 : 12, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(color ? Harbor.night.opacity(0.62) : .clear, in: Capsule())
                    if feed.paired { refresh() }
                }
                .lineLimit(1).minimumScaleFactor(0.78)
                .padding(.leading, 14).padding(.trailing, feed.paired ? 1 : 12)
                .frame(height: height)
                .background { backdrop }
                if xl { columns(width: geo.size.width, rows: capacity) }
                else {
                    agentList(board.visible, capacity: capacity, showHost: machine == nil)
                        .padding(.horizontal, 14).padding(.top, 1).padding(.bottom, medium ? 5 : 8)
                }
            }
        }
    }

    private func columnCount(_ width: CGFloat) -> Int { min(board.groups.count, width < 670 ? 2 : 3) }

    private func columns(width: CGFloat, rows: Int) -> some View {
        let count = columnCount(width)
        return HStack(alignment: .top, spacing: 14) {
            ForEach(Array(board.groups.prefix(count))) { group in
                VStack(spacing: 0) {
                    Link(destination: MobileRoute.host(group.id).url) {
                        HStack(spacing: 5) {
                            Image(systemName: "desktopcomputer")
                            Text(group.host.label).fontWeight(.bold).privacySensitive()
                            Spacer(minLength: 0)
                            if group.host.health != .online {
                                Image(systemName: group.host.health == .offline ? "wifi.slash" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(action)
                                if let stamp = group.host.checkedAt {
                                    Text(Moment.time(stamp, now: date)).font(.caption2).foregroundStyle(muted)
                                }
                            }
                            if group.rows.count > rows { Text("+\(group.rows.count - rows)").foregroundStyle(muted) }
                        }
                        .font(.system(size: 13)).lineLimit(1).frame(height: 34)
                    }
                    if group.rows.isEmpty {
                        Text(group.host.health == .offline ? group.host.health.label : tr("No agents", "Нет агентов"))
                            .foregroundStyle(muted).font(.caption)
                        Spacer(minLength: 0)
                    } else {
                        agentList(group.rows, capacity: rows, showHost: false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if group.id != board.groups[count - 1].id { Rectangle().fill(muted.opacity(0.22)).frame(width: 1) }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func agentList(_ items: [AgentRow], capacity: Int, showHost: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.prefix(capacity))) { row in
                if row.id != items.first?.id {
                    Rectangle().fill(muted.opacity(0.18)).frame(height: 0.5).padding(.leading, 30)
                }
                Link(destination: row.id.url) {
                    rowContent(row, showHost: showHost).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if items.count < capacity { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func rowContent(_ row: AgentRow, showHost: Bool) -> some View {
        let item = row.agent
        let childCount = board.children(of: row.id).count
        let unavailable = row.health == .offline && showHost
        let lastSeen = unavailable ? row.checkedAt.map { Moment.time($0, now: date) } ?? row.health.label : nil
        let lines = [item.temporary ? tr("No ID", "Без ID") : nil, lastSeen,
                     showHost && !row.machine.isEmpty ? row.machine : nil,
                     item.title == item.subject ? nil : item.title].compactMap { $0 }
        let reference = Moment.date(row.checkedAt ?? board.capturedAt ?? date.timeIntervalSince1970)
        return HStack(spacing: 9) {
            AgentPixel(agent: item, size: 21)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(item.subject).font(.system(size: 13, weight: .bold))
                    if childCount > 0 { Text("+\(childCount)").font(.system(size: 11)).foregroundStyle(muted) }
                    Spacer(minLength: 4)
                    Image(systemName: item.state.symbol).font(.system(size: 9, weight: .bold)).accessibilityHidden(true)
                    Text(item.status).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(color ? item.state.glow : main)
                        .layoutPriority(1)
                    Text(Moment.duration(item.relevantTime, at: reference))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(muted).fixedSize()
                }
                if !lines.isEmpty {
                    HStack(spacing: 3) {
                        if row.health != .online {
                            Image(systemName: row.health == .offline ? "wifi.slash" : "exclamationmark.triangle.fill")
                                .foregroundStyle(action)
                        }
                        Text(lines.joined(separator: "  ·  "))
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(muted)
                }
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: 54, alignment: .leading)
        .frame(minHeight: 30)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([item.vendor, item.project, item.title, item.status, row.machine,
                             row.health == .online ? "" : row.health.label, lastSeen ?? "",
                             item.temporary ? tr("No ID", "Без ID") : ""].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private func small(_ row: AgentRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                AgentPixel(agent: row.agent, size: 21)
                Text(row.agent.subject).font(.system(size: 14, weight: .bold)).lineLimit(1)
            }
            Spacer(minLength: 2)
            Text(row.agent.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(row.agent.status + (row.agent.temporary ? tr(" · No ID", " · Без ID") : ""))
                .font(.system(size: 12, weight: .bold)).lineLimit(1)
                .foregroundStyle(color ? row.agent.state.glow : main)
            if !row.machine.isEmpty { Text(row.machine).lineLimit(1).font(.caption2).foregroundStyle(muted) }
            Spacer(minLength: 2)
            Text(info).font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(14).minimumScaleFactor(0.8)
        .background(alignment: .top) {
            backdrop.frame(height: 54).mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom))
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 5) {
            if color { HarborImage().frame(maxHeight: 65).clipped() }
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Agent Notch").font(.headline)
                    if feed.paired { Spacer(minLength: 0); refresh() }
                }
                Text(emptyMessage).font(.caption).foregroundStyle(muted).lineLimit(3).minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 14).padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var emptyMessage: String {
        if feed.mode == .revoked { return tr("Pair this device again", "Подключите устройство заново") }
        if feed.offline { return tr("Mac unreachable", "Mac недоступен") }
        if feed.snapshot == nil {
            return feed.paired ? tr("Waiting for the first update", "Ждём первую сводку") :
                tr("Open to connect your Mac", "Откройте, чтобы подключить Mac")
        }
        if machine != nil && board.groups.isEmpty { return tr("Choose a different computer", "Выберите другую машину") }
        if board.groups.contains(where: { $0.host.health != .online }) {
            return tr("Some computers did not respond", "Есть машины без ответа")
        }
        return tr("No agents in the last day", "За сутки не было задач")
    }
}
