import Foundation
import NotchCore

enum AttentionReminder: Equatable {
    case request(DeskRequestID)
    case session(AttentionReminderSchedule.ID)

    @MainActor func resolve(in store: Store) -> (target: DeskItem.Route, agent: Agent)? {
        let settings = store.settings
        guard !settings.presentationMode else { return nil }
        let live = PanelActivity.visible(store.deskProjects, hideChildren: settings.rows.subagentTree == .hidden)
        switch self {
        case .request(let id):
            guard settings.answerFromNotch, let ask = id.resolve(in: store.hooks.pending), ask.delivery == .waiting,
                  (0..<Double(HookInstaller.wait)).contains(Date().timeIntervalSince1970 - ask.at),
                  let agent = live.first(where: { $0.id == id.agentID && $0.vendor == id.vendor }) else { return nil }
            return (.request(ask, agent), agent)
        case .session(let key):
            guard case .waiting(let id, _, _) = key,
                  let agent = live.first(where: { $0.id == id }), agent.state == .waiting, agent.hasPendingAsk,
                  AttentionReminderSchedule.Candidate(waiting: agent, eligible: true, hooks: store.hooks).id == key,
                  !store.hooks.pending.contains(where: { $0.event.agentKey == id }) else { return nil }
            return (.session(agent, focus: nil), agent)
        }
    }
}

struct RequestInspectionSound {
    private var current: DeskRequestID?

    mutating func show(_ id: DeskRequestID) { current = id }

    mutating func hide(_ id: DeskRequestID) {
        if current == id { current = nil }
    }

    func suppresses(_ id: DeskRequestID?) -> Bool {
        id != nil && id == current
    }
}
