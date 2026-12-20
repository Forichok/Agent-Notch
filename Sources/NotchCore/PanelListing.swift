import Foundation

/// Transient scopes on the list never change the user's visibility or hook routing preferences.
public enum PanelScope: CaseIterable, Sendable {
    case all, attention, working, done

    public func includes(_ state: AgentState) -> Bool {
        switch self {
        case .all: true
        case .attention: state.needsAttention
        case .working: state == .working
        case .done: state == .done
        }
    }
}

/// Keep an actionable request even when the current search doesn't match it. A child stays under
/// its parent, but the parent is a search target only if it matches in its own right.
public struct PanelListing {
    public struct Attention: Identifiable {
        public let agent: Agent
        public let project: String
        public let parent: String?
        public var id: String { agent.id }
        public init(agent: Agent, project: String, parent: String?) {
            self.agent = agent
            self.project = project
            self.parent = parent
        }
    }

    public private(set) var attention: [Attention] = []
    public private(set) var projects: [ProjectNode] = []
    public private(set) var firstMatch: Agent?

    public init(projects source: [ProjectNode], scope: PanelScope, query: String, pinned: [String], hideChildren: Bool = false) {
        let queue = Dictionary(pinned.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        func matches(_ agent: Agent) -> Bool {
            guard scope.includes(agent.state) else { return false }
            guard !words.isEmpty else { return true }
            let fields = [agent.title, agent.project, agent.vendor.title, agent.model, agent.branch,
                          agent.worktree, agent.activity, agent.ask].compactMap { $0 }
            return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
        }

        for project in source {
            var sessions: [SessionNode] = []
            for session in project.sessions {
                var kids: [Agent] = []
                var includeRoot = false
                for agent in session.all {
                    let held = queue[agent.id] != nil
                    if hideChildren && agent.id != session.id && !held && !agent.state.needsAttention { continue }
                    let match = matches(agent)
                    guard match || held else { continue }
                    if held || agent.state.needsAttention {
                        attention.append(Attention(agent: agent, project: agent.project,
                                                   parent: agent.id == session.id ? nil : session.agent.title))
                    } else {
                        if agent.id == session.id { includeRoot = true } else { kids.append(agent) }
                        if firstMatch == nil { firstMatch = agent }
                    }
                }
                if includeRoot || !kids.isEmpty { sessions.append(SessionNode(agent: session.agent, kids: kids)) }
            }
            if !sessions.isEmpty { projects.append(ProjectNode(name: project.name, sessions: sessions)) }
        }
        attention.sort {
            let a = queue[$0.id] ?? .max, b = queue[$1.id] ?? .max
            return a == b ? $0.agent.state < $1.agent.state : a < b
        }
        firstMatch = attention.first { matches($0.agent) }?.agent ?? firstMatch
    }
}
