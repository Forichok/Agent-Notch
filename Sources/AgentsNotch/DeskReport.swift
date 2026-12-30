import SwiftUI
import NotchCore

struct DeskBanner: View {
    let desk: WorkDesk
    let history: Bool
    let open: (DeskPage) -> Void
    var body: some View {
        let changes = desk.changes.count
        let showRecap = changes > 0 && desk.clock.timeIntervalSince(desk.reviewed) >= 60
        if !history && (desk.signalCount > 0 || showRecap) {
            HStack(spacing: 12) {
                if showRecap {
                    Button { open(.recap) } label: {
                        Label(Loc.t("Changes", "Изменения") + " · \(changes)", systemImage: DeskPage.recap.icon)
                    }.foregroundStyle(Ink.accent)
                }
                if desk.signalCount > 0 {
                    Button { open(.signals) } label: {
                        Label(DeskPage.signals.title + " · \(desk.signalCount)", systemImage: DeskPage.signals.icon)
                    }.foregroundStyle(Ink.waiting)
                }
                Spacer()
                Button { open(.day) } label: { Label(DeskPage.day.title, systemImage: DeskPage.day.icon) }
                    .foregroundStyle(Ink.secondary)
            }
            .font(.system(size: 11.5, weight: .semibold)).buttonStyle(.plain)
            .padding(.horizontal, 15).padding(.vertical, 7)
        }
    }
}

/// The tab badge and the recap must count the same things, including simultaneous requests.
struct DeskAttention {
    let requests: [DeskItem]
    let other: [Agent]
    var count: Int { requests.count + other.count }

    @MainActor init(store: Store) {
        let settings = store.settings
        let live = PanelActivity.visible(store.deskProjects, hideChildren: settings.rows.subagentTree == .hidden)
        requests = DeskItem.requests(store.hooks.pending, visible: live, settings: settings)
        let owners = Set(requests.compactMap { $0.agent?.id })
        other = live.filter { $0.state.needsAttention && !owners.contains($0.id) }
            .sorted { ($0.state, -$0.lastAt) < ($1.state, -$1.lastAt) }
    }
}

extension Store {
    func editReviews(in agents: [Agent.ID: Agent]) -> [EditReview] {
        guard !settings.presentationMode, settings.workAlerts, settings.rows.showFinished,
              settings.cardBlockShown(.files), settings.cardBlockShown(.commands),
              settings.cardBlockShown(.log) else { return [] }
        func resolve(_ id: Agent.ID) -> Agent? {
            guard let agent = agents[id] ?? desk.archivedResult(id, settings: settings), !agent.interrupted,
                  settings.rows.subagentTree != .hidden || agent.parentId == nil else { return nil }
            return agent
        }
        return desk.laterEdits.compactMap { edit in
            guard let subject = resolve(edit.agentID), subject.state == .done,
                  let editor = resolve(edit.editorID) else { return nil }
            return EditReview(edit: edit, subject: subject, editor: editor,
                              runner: edit.rerun.flatMap { resolve($0.agentID) })
        }
    }
}

/// Keep the latest result at the top, both across projects and inside each group.
struct DeskGroup<Item>: Identifiable {
    let id: String
    var items: [Item]

    static func grouped(_ rows: [Item], by key: KeyPath<Item, String>) -> [Self] {
        var result: [Self] = []
        var positions: [String: Int] = [:]
        for row in rows {
            let id = row[keyPath: key]
            if let index = positions[id] { result[index].items.append(row) }
            else {
                positions[id] = result.count
                result.append(Self(id: id, items: [row]))
            }
        }
        return result
    }
}

struct DeskReport: View {
    @ObservedObject var store: Store
    let page: DeskPage
    let inspection: DeskInspection?
    var awaySince: Date?
    let choose: (DeskItem.Route) -> Void
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme
    private var desk: WorkDesk { store.desk }
    private var visible: [Agent] {
        PanelActivity.visible(store.deskProjects, hideChildren: settings.rows.subagentTree == .hidden)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                switch page {
                case .recap: recap
                case .signals: alerts
                case .day: day
                case .search: EmptyView()
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22).padding(.vertical, 18)
        }
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 21, weight: .semibold, design: theme.design)).foregroundStyle(Ink.strong)
            Text(detail).font(.system(size: 12)).foregroundStyle(Ink.secondary)
        }
    }

    private func section(_ title: String, _ count: Int) -> some View {
        HStack(spacing: 7) {
            Text(title).fontWeight(.semibold).foregroundStyle(Ink.strong)
            Text(String(count)).foregroundStyle(Ink.secondary).monospacedDigit()
            Rectangle().fill(Ink.rule).frame(height: 1)
        }
    }

    @ViewBuilder private var recap: some View {
        let live = visible
        let byID = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let queue = DeskAttention(store: store)
        let requests = queue.requests
        let attention = queue.other
        let start = max(awaySince ?? desk.reviewed, desk.reviewed)
        let changes = desk.changes.filter { (desk.day.changed[$0.id] ?? .distantPast) > start }
            .compactMap { byID[$0.id] ?? desk.archivedResult($0.id, settings: settings) }
        let changedIDs = Set(changes.map(\.id))
        let edits = store.editReviews(in: byID).filter { changedIDs.contains($0.subject.id) || $0.edit.editedAt > start.timeIntervalSince1970 }
        let reviewedIDs = Set(edits.map(\.subject.id))
        let activity = changes.filter { !$0.state.needsAttention && !reviewedIDs.contains($0.id) }
        let since = start.formatted(.dateTime.hour().minute())
        HStack {
            heading(Loc.t("While you were away", "Пока вас не было"),
                    Loc.t("Changes since ", "Изменения с ") + since)
            Spacer()
            if !changes.isEmpty || !edits.isEmpty {
                Button { desk.markRead() } label: {
                    Label(Loc.t("Mark as read", "Просмотрено"), systemImage: "checkmark")
                }.buttonStyle(Pill(primary: false))
            }
        }
        if queue.count > 0 {
            section(Loc.t("Needs your attention", "Требуют внимания"), queue.count)
            if !requests.isEmpty {
                LazyVStack(spacing: 1) {
                    ForEach(requests) { item in
                        if case let .request(ask, _) = item.route {
                            DeskSearchLine(item: item, selected: inspection == .request(DeskRequestID(ask))) {
                                choose(item.route)
                            }
                        }
                    }
                }.background(Ink.inset, in: RoundedRectangle(cornerRadius: min(theme.radius, 9)))
            }
            if !attention.isEmpty { rows(attention) }
        }
        reviewRows(edits)
        if !activity.isEmpty {
            section(Loc.t("Status changes", "Сменили статус"), activity.count)
            rows(activity)
        }
        if activity.isEmpty && queue.count == 0 && edits.isEmpty {
            DeskEmpty(icon: "checkmark.circle", title: Loc.t("You're caught up", "Вы в курсе событий"),
                      hint: Loc.t("New results, requests and errors will appear here.",
                                  "Здесь появятся новые результаты, запросы и ошибки."))
        }
        if desk.signalCount > 0 {
            Button { choose(.page(.signals)) } label: {
                Label(Loc.t("Review alerts", "Проверить сигналы") + " · \(desk.signalCount)", systemImage: DeskPage.signals.icon)
            }.buttonStyle(Pill(primary: false))
        }
    }

    @ViewBuilder private var alerts: some View {
        let agents = Dictionary(visible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        heading(Loc.t("Worth a look", "Стоит проверить"),
                settings.workAlerts ? Loc.t("Local activity and estimates from current usage",
                                            "События на этом Mac и прогноз по текущему расходу")
                                    : Loc.t("Alerts are off", "Сигналы выключены"))
        if !settings.workAlerts {
            Button(Loc.t("Enable alerts", "Включить сигналы")) { settings.workAlerts = true }
                .buttonStyle(Pill(primary: true))
        } else if desk.signalCount == 0 {
            DeskEmpty(icon: "waveform.path.ecg", title: Loc.t("No alerts right now", "Сейчас сигналов нет"),
                      hint: Loc.t("Watch for edits after tests, repeated failures, long pauses and usage limits.",
                                  "Здесь появятся правки после тестов, повторные ошибки, долгие паузы и предупреждения о лимитах."))
        } else {
            reviewRows(store.editReviews(in: agents))
            ForEach(desk.signals) { signal in
                let targets = signal.agentIDs.compactMap { agents[$0] }
                if !targets.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(signal.headline, systemImage: signal.icon).fontWeight(.semibold)
                            .foregroundStyle(Ink.waiting).lineLimit(2).truncationMode(.middle)
                        if let file = signal.file {
                            Text((file as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.secondary)
                                .lineLimit(1).truncationMode(.middle).help(file)
                        }
                        rows(targets, focus: signal.focus)
                    }
                }
            }
            ForEach(desk.estimates.indices, id: \.self) { i in
                let value = desk.estimates[i]
                Button { choose(.limits(value.vendor)) } label: {
                    HStack {
                        Image(systemName: "gauge.with.dots.needle.67percent").foregroundStyle(Ink.waiting)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(value.vendor.title + " · " + value.window).fontWeight(.semibold).foregroundStyle(Ink.strong)
                            Text(Loc.t("At this pace, about \(value.minutes) min to the limit",
                                       "При таком расходе до лимита около \(value.minutes) мин")).foregroundStyle(Ink.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Ink.dim)
                    }.padding(12).background(Ink.inset, in: RoundedRectangle(cornerRadius: min(theme.radius, 9)))
                }.buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private func reviewRows(_ edits: [EditReview]) -> some View {
        if !edits.isEmpty {
            let groups = DeskGroup.grouped(edits, by: \.subject.id)
            section(Loc.t("Edited after tests", "Правки после тестов"), groups.count)
            ForEach(groups) { group in
                EditTimeline(items: group.items, inspection: inspection, initiallyExpanded: hasFocus(in: group), choose: choose)
            }
        }
    }

    private func hasFocus(in group: DeskGroup<EditReview>) -> Bool {
        guard case let .session(_, focus) = inspection, let evidence = focus?.evidence else { return false }
        return group.items.dropFirst().contains { $0.edit.matchesOriginal(evidence) }
    }

    @ViewBuilder private var day: some View {
        let record = desk.day
        let since = record.started.formatted(.dateTime.hour().minute())
        let finished = record.finished
        let projects = record.projects
        HStack {
            heading(Loc.t("Today", "Сегодня"), Loc.t("On this Mac since ", "На этом Mac с ") + since)
            Spacer()
            metric(record.completions.count, Loc.t("Completed", "Завершено"))
            metric(projects.count, Loc.t("Projects", "Проекты"))
            metric(record.peak, Loc.t("Peak agents", "Одновременно"))
        }
        if record.archive.isEmpty {
            DeskEmpty(icon: "sunrise", title: Loc.t("Waiting for activity", "День только начинается"),
                      hint: Loc.t("The first agent will light up the city.", "С первым агентом в городе зажжётся свет."))
        } else {
            HarborReplay(day: record, now: max(desk.clock, record.times.last ?? record.started))
            Text(Loc.t("The day resets at midnight or on restart. GIFs contain no names or messages.",
                       "День начнётся заново в полночь или при перезапуске. В GIF нет имён и переписки."))
                .font(.system(size: 11.5)).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
            if !finished.isEmpty {
                ForEach(DeskGroup.grouped(finished, by: \.project)) { project in
                    VStack(alignment: .leading, spacing: 7) {
                        section(project.id.isEmpty ? Loc.t("No project", "Без проекта") : project.id, project.items.count)
                        rows(project.items, historical: true)
                    }
                }
            } else {
                let active = visible.filter { $0.state.isLive && $0.parentId == nil }
                if !active.isEmpty {
                    section(Loc.t("Active now", "Сейчас в работе"), active.count)
                    rows(active)
                }
            }
        }
    }

    private func metric(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(String(value)).font(.system(size: 21, weight: .semibold, design: theme.design))
                .monospacedDigit().foregroundStyle(Ink.accent)
            Text(label).font(.system(size: 11.5)).foregroundStyle(Ink.secondary)
        }.frame(minWidth: 78, alignment: .trailing)
    }

    private func rows(_ agents: [Agent], historical: Bool = false, focus: CardFocus? = nil) -> some View {
        LazyVStack(spacing: 1) {
            ForEach(agents) { agent in
                let result = historical ? desk.day.latest[agent.id]?.completion : nil
                let stamp = result?.at ?? desk.day.changed[agent.id] ?? Date(timeIntervalSince1970: agent.lastAt)
                let resumed = historical && desk.day.changed[agent.id] != stamp
                DeskResult(agent: agent, summary: desk.summary(for: agent, historical: historical), grouped: historical,
                           stamp: stamp, resumed: resumed, selected: inspection == .session(agent.id, focus: focus)) {
                    choose(.session(agent, focus: focus))
                }
            }
        }.background(Ink.inset, in: RoundedRectangle(cornerRadius: min(theme.radius, 9)))
    }
}

private extension WorkSignal {
    var focus: CardFocus? {
        switch kind {
        case .overlap: file.map(CardFocus.file)
        case .repeated: .commands
        case .context, .quiet: nil
        }
    }

    var headline: String {
        switch kind {
        case .overlap: Loc.t("Agents editing the same file in 10 min · \(amount)", "Один файл за 10 мин · агентов \(amount)")
        case .repeated: Loc.t("Same command failed \(amount) times in a row", "Одна команда завершилась ошибкой \(amount) раз подряд")
        case .context: Loc.t("Context used · \(amount)%", "Контекст заполнен на \(amount)%")
        case .quiet: Loc.t("No new events for \(amount) min", "Нет новых событий \(amount) мин")
        }
    }
    var icon: String {
        switch kind {
        case .overlap: "doc.on.doc"
        case .repeated: "arrow.triangle.2.circlepath"
        case .context: "chart.pie"
        case .quiet: "clock"
        }
    }
}

private struct DeskResult: View {
    let agent: Agent
    let summary: String?
    let grouped: Bool
    let stamp: Date
    let resumed: Bool
    let selected: Bool
    let open: () -> Void
    @State private var hovered = false
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme

    private var status: (String, Ink) {
        if resumed { return (Loc.t("Previous result", "Прошлый итог"), .secondary) }
        return switch agent.state {
        case .working: (Loc.t("Working", "В работе"), .working)
        case .waiting: (Loc.t("Waiting", "Ждёт вас"), .waiting)
        case .done: agent.interrupted ? (Loc.t("Interrupted", "Прервано"), .secondary) : (Loc.t("Done", "Готово"), .accent)
        case .error: (Loc.t("Error", "Ошибка"), .error)
        }
    }
    var body: some View {
        let context = summary ?? (settings.rowPartShown(.activity) && agent.state.isLive ? agent.activity : nil)
        let title = settings.deskTitle(agent)
        Button(action: open) {
            HStack(spacing: 10) {
                ResolvedVendorMark(vendor: agent.vendor, state: agent.state, isLight: agent.isLight, size: 16).frame(width: 20)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.medium).foregroundStyle(Ink.strong).lineLimit(1).truncationMode(.middle)
                    let line = [grouped ? nil : agent.project, context].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
                    if !line.isEmpty {
                        Text(line).font(.system(size: 11.5)).foregroundStyle(Ink.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(status.0).foregroundStyle(status.1).font(.system(size: 11.5, weight: .semibold))
                    if stamp.timeIntervalSince1970 > 0 {
                        Text(stamp, style: .time).font(.system(size: 11)).monospacedDigit().foregroundStyle(Ink.secondary)
                    }
                }
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(Ink.dim)
            }.padding(.horizontal, 12).frame(height: 55).contentShape(Rectangle())
                .background(selected ? theme.color(.optionOn) : hovered ? theme.color(.hover) : .clear,
                            in: RoundedRectangle(cornerRadius: min(theme.radius, 9)))
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
