import SwiftUI
import NotchCore

/// Observed separately from Store so that a new entry doesn't cause another wing render.
@Observable @MainActor
final class PanelActivity {
    private struct Visibility: Equatable {
        let vendors: [Bool]
        let hiddenProjects: [String]
        let hideChildren: Bool
        let showFinished: Bool
        let retention: Int
    }
    @ObservationIgnored private var visibility: Visibility?
    private(set) var history = SessionHistory()

    static func visible(_ projects: [ProjectNode], hideChildren: Bool) -> [Agent] {
        projects.flatMap(\.sessions).flatMap { session in
            hideChildren ? [session.agent] + session.kids.filter { $0.state.needsAttention } : session.all
        }
    }

    func update(_ projects: [ProjectNode], settings: AppSettings) {
        let filter = settings.listFilter
        let current = Visibility(vendors: Vendor.allCases.map(filter.shows), hiddenProjects: filter.hiddenProjects,
                                 hideChildren: settings.rows.subagentTree == .hidden, showFinished: settings.rows.showFinished,
                                 retention: settings.appearance.finishedMinutes)
        var next = history
        next.observe(Self.visible(projects, hideChildren: current.hideChildren), now: Date().timeIntervalSince1970,
                     synchronizing: visibility != nil && visibility != current)
        visibility = current
        if next != history { history = next }
    }

    func markRead() {
        if history.hasUnread { history.markRead() }
    }
}

struct PanelHistory: View {
    let history: SessionHistory
    let agents: [Agent]
    let select: (Agent) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let visible = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = history.entries.filter { visible[$0.agentID] != nil }
        VStack(spacing: 0) {
            ForEach([false, true], id: \.self) { initial in
                let group = entries.filter { $0.initial == initial }
                if !group.isEmpty {
                    HStack(spacing: 8) {
                        Text(initial ? Loc.t("At launch", "При запуске") : Loc.t("Changes", "Изменения"))
                            .font(.system(size: 12, weight: .semibold, design: theme.design))
                            .foregroundStyle(Ink.strong)
                        Rectangle().fill(Ink.rule).frame(height: 0.5)
                        Text(initial ? Loc.t("Last activity", "Последняя активность") : Loc.t("Newest first", "Сначала новые"))
                            .font(.system(size: 11)).foregroundStyle(Ink.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 17).padding(.top, 8).padding(.bottom, 5)
                    ForEach(group) { event in
                        if let agent = visible[event.agentID] {
                            HistoryLine(entry: event, agent: agent, first: event.id == group.first?.id,
                                        last: event.id == group.last?.id) { select(agent) }
                        }
                    }
                }
            }
            if entries.isEmpty {
                Text(Loc.t("Changes will appear here while Agent Notch is running.",
                           "Здесь появятся изменения за время работы Agent Notch."))
                    .foregroundStyle(Ink.secondary)
                    .multilineTextAlignment(.center).padding(24)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct HistoryLine: View {
    let entry: SessionHistory.Entry
    let agent: Agent
    let first: Bool
    let last: Bool
    let select: () -> Void
    @Environment(\.theme) private var theme
    @EnvironmentObject private var settings: AppSettings
    @State private var hovered = false

    private var signal: (icon: String, title: String, ink: Ink) {
        switch entry.kind {
        case .working: ("waveform", Loc.t("Working", "В работе"), .working)
        case .resumed: ("play.fill", Loc.t("Resumed", "Продолжил работу"), .working)
        case .error: ("exclamationmark.triangle.fill", Loc.t("Error", "Ошибка"), .error)
        case .waiting: ("bell.fill", Loc.t("Waiting for you", "Ждёт ответа"), .waiting)
        case .done: ("checkmark", Loc.t("Done", "Готово"), .secondary)
        case .interrupted: ("stop.fill", Loc.t("Interrupted", "Прервано"), .secondary)
        }
    }

    var body: some View {
        let date = Date(timeIntervalSince1970: entry.time)
        let today = Calendar.current.isDateInToday(date)
        let title = settings.rows.titleSource == .branch ? (agent.branch ?? agent.title) : agent.title
        let status = signal
        Button(action: select) {
            HStack(spacing: 9) {
                VStack(spacing: 1) {
                    Text(date, format: .verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                                 timeZone: .current, calendar: .current))
                    if !today { Text(date, format: .dateTime.day().month(.twoDigits)) }
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Ink.secondary).frame(width: 42, alignment: .trailing)
                VStack(spacing: 2) {
                    Rectangle().fill(Ink.rule).frame(width: 1).opacity(first ? 0 : 1)
                    Image(systemName: status.icon).font(.system(size: 11, weight: .bold))
                        .frame(width: 19, height: 19).foregroundStyle(status.ink)
                        .background(theme.color(.option), in: RoundedRectangle(cornerRadius: min(theme.pillRadius, 10)))
                    Rectangle().fill(Ink.rule).frame(width: 1).opacity(last ? 0 : 1)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        ThemedVendorMark(vendor: agent.vendor)
                        Text(title).foregroundStyle(Ink.strong).fontWeight(.semibold)
                    }
                    HStack(spacing: 6) {
                        Text(status.title).foregroundStyle(status.ink).fixedSize()
                        Text(agent.project).foregroundStyle(Ink.secondary)
                    }.font(.system(size: 11, design: theme.design))
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hovered ? Ink.strong : Ink.dim)
            }
            .padding(.horizontal, 16).frame(height: 46)
            .background { if hovered { ThemeRowFill(style: Ink.hover) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help([agent.project, title, status.title, date.formatted()].joined(separator: " · "))
        .accessibilityHint(Loc.t("Show current card", "Открыть текущую карточку"))
    }
}
