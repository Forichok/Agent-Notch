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

struct DeskReport: View {
    @ObservedObject var store: Store
    let page: DeskPage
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
        let attention = live.filter(\.state.needsAttention).sorted { ($0.state, -$0.lastAt) < ($1.state, -$1.lastAt) }
        let changes = desk.changes.compactMap { byID[$0.id] ?? desk.archivedResult($0.id, settings: settings) }
        let activity = changes.filter { !$0.state.needsAttention }
        let since = desk.reviewed.formatted(.dateTime.hour().minute())
        HStack {
            heading(Loc.t("While you were away", "Пока вас не было"),
                    Loc.t("Changes since ", "Изменения с ") + since)
            Spacer()
            if !changes.isEmpty {
                Button { desk.markRead() } label: {
                    Label(Loc.t("Mark as read", "Просмотрено"), systemImage: "checkmark")
                }.buttonStyle(Pill(primary: false))
            }
        }
        if !attention.isEmpty {
            section(Loc.t("Needs your attention", "Требуют внимания"), attention.count)
            rows(attention)
        }
        if !activity.isEmpty {
            section(Loc.t("Status changes", "Сменили статус"), activity.count)
            rows(activity)
        }
        if activity.isEmpty && attention.isEmpty {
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
                      hint: Loc.t("We'll flag repeated failures, overlapping edits, long pauses and low context or usage limits.",
                                  "Здесь появятся повторные ошибки, правки одного файла, долгие паузы и предупреждения о контексте и лимитах."))
        } else {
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
                        rows(targets)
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

    @ViewBuilder private var day: some View {
        let record = desk.day
        let since = record.started.formatted(.dateTime.hour().minute())
        let finished = record.finished.filter { $0.state == .done && !$0.interrupted }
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
                section(Loc.t("Latest results", "Последние результаты"), finished.count)
                rows(finished)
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

    private func rows(_ agents: [Agent]) -> some View {
        LazyVStack(spacing: 1) {
            ForEach(agents) { agent in
                let stamp = desk.day.changed[agent.id] ?? Date(timeIntervalSince1970: agent.lastAt)
                DeskResult(agent: agent, summary: agent.state == .done && !agent.interrupted ? desk.summaries[agent.id] : nil,
                           stamp: stamp) {
                    choose(.session(agent))
                }
            }
        }.background(Ink.inset, in: RoundedRectangle(cornerRadius: min(theme.radius, 9)))
    }
}

private extension WorkSignal {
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
    let stamp: Date
    let open: () -> Void
    @State private var hovered = false
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme

    private var status: (String, Ink) {
        switch agent.state {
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
                    Text([agent.project, context].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  "))
                        .font(.system(size: 11.5)).foregroundStyle(Ink.secondary).lineLimit(1).truncationMode(.middle)
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(status.0).foregroundStyle(status.1).font(.system(size: 11.5, weight: .semibold))
                    if stamp.timeIntervalSince1970 > 0 {
                        Text(stamp, style: .time).font(.system(size: 11)).monospacedDigit().foregroundStyle(Ink.secondary)
                    }
                }
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(Ink.dim)
            }.padding(.horizontal, 12).frame(height: 55).contentShape(Rectangle())
                .background(hovered ? theme.color(.hover) : .clear, in: RoundedRectangle(cornerRadius: min(theme.radius, 9)))
        }.buttonStyle(.plain).onHover { hovered = $0 }
    }
}
