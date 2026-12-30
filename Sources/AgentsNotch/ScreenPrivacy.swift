import SwiftUI
import NotchCore

/// This is the entire model shared with a protected surface. No session identifiers or text.
struct PrivacyCounts: Equatable {
    let byState: [AgentState: Int]
    static let order: [AgentState] = [.working, .waiting, .error, .done]

    @MainActor init(_ store: Store) {
        let agents = PanelActivity.visible(store.deskProjects, hideChildren: store.settings.rows.subagentTree == .hidden)
        byState = agents.reduce(into: [:]) { counts, agent in counts[agent.state, default: 0] += 1 }
    }
}

enum ScreenPrivacy {
    static var title: String { Loc.t("Screen privacy", "Защита экрана") }
    static var enable: String { Loc.t("Hide details for screen sharing", "Скрыть детали для показа экрана") }
    static var reveal: String { Loc.t("Show details", "Показать детали") }
}

/// The menu bar keeps its tiny footprint even when a session has a long name.
struct PrivateWing: View {
    let counts: PrivacyCounts
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "lock.fill").foregroundStyle(.white).accessibilityLabel(ScreenPrivacy.title)
            ForEach(PrivacyCounts.order, id: \.self) { state in
                if let count = counts.byState[state], count > 0 {
                    let info = IslandPreview.signal(state)
                    Label(String(count), systemImage: info.symbol)
                        .foregroundStyle(state.color)
                        .accessibilityLabel(info.label + " · \(count)")
                }
            }
        }
        .font(.system(size: 11, weight: .semibold)).monospacedDigit()
        .fixedSize().padding(.horizontal, 10).environment(\.colorScheme, .dark)
    }
}

struct PrivateSummary: View {
    let counts: PrivacyCounts
    let theme: Theme
    var widget = false
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        let compact = widget && settings.widget.size == .small
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "lock.fill").foregroundStyle(Ink.accent).accessibilityHidden(true)
                Text(ScreenPrivacy.title).foregroundStyle(Ink.strong).fontWeight(.semibold)
                Spacer(minLength: 0)
                if !widget {
                    Button(ScreenPrivacy.reveal) { settings.presentationMode = false }
                        .buttonStyle(Pill(primary: false))
                        .help(Loc.t("Turn off screen privacy on all displays", "Отключить защиту на всех экранах"))
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 9) {
                ForEach(0..<(compact ? 2 : 1), id: \.self) { row in
                    GridRow {
                        ForEach(0..<(compact ? 2 : 4), id: \.self) { column in
                            metric(PrivacyCounts.order[row * 2 + column])
                        }
                    }
                }
            }
        }
        .padding(.horizontal, compact ? 11 : 15).padding(.vertical, 13)
        .font(.system(size: 12.5, design: theme.design))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DeskInk.surfaceWash(theme.id))
        .themeSurface(theme)
        .themed(DeskInk.theme(theme.id, on: .search))
    }

    private func metric(_ state: AgentState) -> some View {
        let count = counts.byState[state] ?? 0
        let info = IslandPreview.signal(state)
        let label = state == .waiting ? Loc.t("Waiting", "Ждут") : state == .error ? Loc.t("Errors", "Ошибки") : info.label
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: info.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(count > 0 ? theme.color(info.role) : theme.color(.secondary))
                Text(String(count))
                    .font(.system(size: 19, weight: .semibold, design: theme.design))
                    .foregroundStyle(Ink.strong).monospacedDigit()
            }
            Text(label).font(.system(size: 11.5)).foregroundStyle(Ink.secondary).lineLimit(1).minimumScaleFactor(0.9)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(label) · \(count)")
    }
}
