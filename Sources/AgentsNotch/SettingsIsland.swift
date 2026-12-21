import SwiftUI
import NotchCore

/// The same wing, reveal, counts and finish as the live camera. The sample never reads session data.
struct IslandExample: View {
    @EnvironmentObject private var settings: AppSettings
    var state: AgentState = .working

    private var agent: Agent {
        Agent(id: "island-main", vendor: .codex, title: Loc.t("Photo export", "Экспорт фото"),
              state: state, project: "wedding-app")
    }

    var body: some View {
        let other = Agent(id: "island-helper", vendor: .codex, title: "", model: "mini",
                          state: .working, project: "wedding-app", parentId: agent.id)
        let agents = [agent, other]
        let layout = Wing.configuredLayout(Tree.build(agents), cramped: false, prefs: settings.wingDisplay)
        VStack(spacing: 0) {
            WingView(layout: layout)
                .environment(\.colorScheme, .dark)
                .padding(.trailing, 178).frame(height: 30)
                .background(UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9).fill(.black))
            Group {
                if state == .done {
                    ToastView(notice: FinishNotice(agent: agent, title: agent.title,
                        line: Loc.t("Exported 24 photos to the album", "В альбом добавлено 24 фотографии"),
                        preview: nil), onOpen: {})
                } else if let summary = IslandSummary(agents: agents, useBranch: false) {
                    IslandPreview(summary: summary)
                }
            }
            .modifier(IslandReveal(progress: 1, bridge: 204))
            .shadow(color: .black.opacity(0.26), radius: 8, y: 5)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 126)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct SettingsIslandPreview: View {
    @State private var state = AgentState.working

    var body: some View {
        VStack(spacing: 10) {
            IslandExample(state: state)
                .background(SettingsLandscape())
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Picker(Loc.t("Preview state", "Пример статуса"), selection: $state) {
                ForEach([AgentState.working, .waiting, .error, .done], id: \.self) { state in
                    let signal = IslandPreview.signal(state)
                    Text(signal.label).tag(state)
                }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
        }
    }
}
