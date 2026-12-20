import SwiftUI
import NotchCore

private enum RowPartsText {
    static func branch(_ value: String) -> String { "⎇ " + value }
    static func worktree(_ value: String) -> String { "⌂ " + value }
    static var cost: String { Loc.t("Approximate session cost at public model prices, not a bill", "Примерная цена сессии по публичным ценам моделей, это не счёт") }
}

/// Metadata wraps in saved order; the activity gets its own line at its chosen position.
struct RowParts: View {
    let agent: Agent
    var small = false
    var panel = false
    @Environment(\.theme) private var theme
    /// Parts the host draws itself, such as the widget's running time on the right.
    var excluding: Set<RowPart> = []
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var usage: UsageModel

    var body: some View {
        RowPartsLayout(packActivity: panel) {
            ForEach(settings.visibleRowParts.filter { !excluding.contains($0) }, id: \.self) { part in
                content(part).layoutValue(key: RowActivityLine.self, value: part == .activity)
            }
        }
        .padding(.vertical, panel ? 5 : 3)
        // One registration per row: the context ring and the cost share the same log read.
        .background {
            if settings.rowPartShown(.context) || settings.rowPartShown(.cost) {
                UsageVisibility(usage: usage, agent: agent).frame(width: 0, height: 0)
                    .onChange(of: agent) { _, next in usage.show(next) }
                    .onDisappear { usage.hide(agent.id) }
            }
        }
    }

    @ViewBuilder private func content(_ part: RowPart) -> some View {
        switch part {
        case .statusMark: AgentStatusMark(agent: agent, small: small).frame(minWidth: panel ? 16 : nil)
        case .title:
            Text(settings.rows.titleSource == .branch ? (agent.branch ?? agent.title) : agent.title)
                .font(.system(size: panel && !small ? 12.5 : 12, weight: panel && !small ? .medium : .regular, design: theme.design))
                .foregroundStyle(panel && agent.state == .done ? Ink.dim : Ink.text)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: panel ? 218 : 170, alignment: .leading)
                .help(agent.title)
        case .project: metadata(agent.project, width: 110)
        case .model:
            if let model = agent.shortModel {
                metadata(model, width: 80).help(agent.model ?? model)
            }
        case .effort:
            if agent.effort != nil { EffortBars(effort: agent.effort) }
        case .branch:
            if let branch = agent.branch, !branch.isEmpty,
               !panel || !settings.rowPartShown(.title) || (settings.rows.titleSource != .branch && branch != agent.title) {
                metadata(RowPartsText.branch(branch), width: 115).help(branch)
            }
        case .worktree:
            if let worktree = agent.worktree, !worktree.isEmpty { metadata(RowPartsText.worktree(worktree), width: 110) }
        case .activity:
            if (agent.state == .working || agent.interrupted), let activity = agent.activity, !activity.isEmpty {
                Text(activity).font(.system(size: panel ? 11 : 10.5, design: agent.helperCount > 0 ? theme.design : .monospaced))
                    .foregroundStyle(agent.interrupted ? Ink.error : dim)
                    .padding(.leading, panel && settings.visibleRowParts.first == .statusMark ? 22 : 0)
                    .help(activity)
                    .lineLimit(1).truncationMode(.tail)
            }
        case .runningTime:
            if agent.state.isLive, agent.startedAt > 0 {
                // Seconds are shown under a minute, so tick every second until then.
                SurfaceTimeline(every: Date().timeIntervalSince1970 - agent.startedAt < 60 ? 1 : 60) { date in
                    let now = date.timeIntervalSince1970
                    // Over two days is a start time from somewhere else, not a run: show nothing rather than nonsense.
                    if now - agent.startedAt < 2 * 86_400, let text = CardFormat.duration(startedAt: agent.startedAt, now: now) {
                        metadata(text, width: 70)
                    }
                }
            }
        case .context:
            ContextRing(usage: usage, agent: agent)
        case .cost:
            if let text = CardFormat.cost(usage.costs[agent.id]) {
                metadata(text, width: 70).help(RowPartsText.cost).accessibilityLabel(RowPartsText.cost + ": " + text)
            }
        }
    }

    private func metadata(_ text: String, width: CGFloat) -> some View {
        Text(text).font(.system(size: panel ? 11 : 10.5)).monospacedDigit().foregroundStyle(dim)
            .lineLimit(1).truncationMode(.middle).frame(maxWidth: width, alignment: .leading)
    }
}
