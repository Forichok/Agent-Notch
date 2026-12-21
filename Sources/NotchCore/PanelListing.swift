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
    public private(set) var matches: [Agent] = []
    public var firstMatch: Agent? { matches.first }

    /// A parent can appear again in the tree to provide context for its children.
    public func treeSelection(_ id: Agent.ID?) -> Agent.ID? {
        attention.contains { $0.id == id } ? nil : id
    }

    public func target(after id: Agent.ID?, step: Int) -> Agent? {
        guard !matches.isEmpty else { return nil }
        let current = matches.firstIndex { $0.id == id } ?? 0
        return matches[(current + step % matches.count + matches.count) % matches.count]
    }

    public init(projects source: [ProjectNode], scope: PanelScope, query: String, pinned: [String], hideChildren: Bool = false,
                focus: String? = nil) {
        var attentionMatches = Set<Agent.ID>()
        let queue = Dictionary(pinned.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        func accepts(_ agent: Agent) -> Bool {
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
                let inFocus = focus == nil || focus == session.agent.project
                for agent in session.all {
                    let held = queue[agent.id] != nil
                    if hideChildren && agent.id != session.id && !held && !agent.state.needsAttention { continue }
                    let match = inFocus && accepts(agent)
                    guard match || held || (focus != nil && agent.state.needsAttention) else { continue }
                    if held || agent.state.needsAttention {
                        if match { attentionMatches.insert(agent.id) }
                        attention.append(Attention(agent: agent, project: agent.project,
                                                   parent: agent.id == session.id ? nil : session.agent.title))
                    } else {
                        if agent.id == session.id { includeRoot = true } else { kids.append(agent) }
                        matches.append(agent)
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
        matches.insert(contentsOf: attention.filter { attentionMatches.contains($0.id) }.map(\.agent), at: 0)
    }
}
