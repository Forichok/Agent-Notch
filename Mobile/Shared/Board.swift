import Foundation

enum Scope: String, CaseIterable {
    case everything, attention, working, finished
    func includes(_ state: MobileState) -> Bool {
        switch self {
        case .everything: true
        case .attention: state.needsAttention
        case .working: state == .working
        case .finished: state == .done
        }
    }
}

struct AgentRow: Identifiable, Hashable, Sendable {
    let hostID: String
    let machine: String
    let health: MobileHealth
    let checkedAt: TimeInterval?
    let agent: MobileAgent
    var id: MobileRoute { .agent(host: hostID, session: agent.id) }
    var parent: MobileRoute? { agent.parentID.map { .agent(host: hostID, session: $0) } }

    init(_ host: MobileHost, _ agent: MobileAgent) {
        hostID = host.id
        machine = host.name
        health = host.health
        checkedAt = host.checkedAt
        self.agent = agent
    }

    static func before(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.agent.priority != rhs.agent.priority { return lhs.agent.priority < rhs.agent.priority }
        if lhs.hostID != rhs.hostID { return lhs.hostID < rhs.hostID }
        return lhs.agent.id < rhs.agent.id
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.agent == rhs.agent && lhs.checkedAt == rhs.checkedAt &&
        lhs.health == rhs.health && lhs.machine == rhs.machine
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct MachineGroup: Identifiable, Sendable {
    let host: MobileHost
    let rows: [AgentRow]
    var id: String { host.id }
}

extension MobileHost {
    // An unreachable environment has no stable host ID until its first response.
    var selectable: Bool { checkedAt != nil }
}

/// One ordering for the glance, the queue, search, and the iPad columns.
struct Board: Sendable {
    let rows: [AgentRow]
    let visible: [AgentRow]
    let groups: [MachineGroup]
    let attention: Int
    let working: Int
    let capturedAt: TimeInterval?
    let lockRoute: MobileRoute
    private let byID: [MobileRoute: AgentRow]
    private let descendants: [MobileRoute: [AgentRow]]

    init(_ snapshot: MobileSnapshot?, machine: String? = nil) {
        let hosts = (snapshot?.hosts ?? []).filter { machine == nil || $0.id == machine }
        capturedAt = machine == nil ? snapshot?.generatedAt : hosts.first?.checkedAt
        var entries = [AgentRow]()
        for host in hosts {
            // A saved snapshot represents what was on screen at that instant.
            let cutoff = (snapshot?.generatedAt ?? 0) - 86400
            for agent in host.agents where agent.state != .done || (agent.updatedAt ?? 0) >= cutoff {
                entries.append(AgentRow(host, agent))
            }
        }
        entries.sort(by: AgentRow.before)
        let index = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var children: [MobileRoute: [AgentRow]] = [:]
        var collapsed = Set<MobileRoute>()
        for item in entries {
            guard let parent = item.parent, index[parent] != nil else { continue }
            // Never make an agent unreachable in a cycle or a malformed deep chain.
            var seen: Set<MobileRoute> = [item.id]
            var cursor: MobileRoute? = parent
            while let next = cursor, seen.count < 64, seen.insert(next).inserted {
                cursor = index[next]?.parent
            }
            guard cursor == nil else { continue }
            children[parent, default: []].append(item)
            if !item.agent.state.needsAttention { collapsed.insert(item.id) }
        }
        rows = entries
        byID = index
        descendants = children
        let primary = entries.filter { !collapsed.contains($0.id) }
        visible = primary
        let grouped = Dictionary(grouping: primary, by: \.hostID)
        groups = hosts.map { MachineGroup(host: $0, rows: grouped[$0.id] ?? []) }.sorted { lhs, rhs in
            if let a = lhs.rows.first, let b = rhs.rows.first { return AgentRow.before(a, b) }
            if lhs.rows.isEmpty != rhs.rows.isEmpty { return rhs.rows.isEmpty }
            return lhs.host.name == rhs.host.name ? lhs.id < rhs.id : lhs.host.name < rhs.host.name
        }
        attention = entries.filter { $0.agent.state.needsAttention }.count
        working = entries.filter { $0.agent.state == .working }.count
        if attention > 0 {
            lockRoute = machine.map { .hostAttention($0) } ?? .attention
        } else {
            lockRoute = machine.map { .host($0) } ?? .overview
        }
    }

    func row(_ route: MobileRoute) -> AgentRow? { byID[route] }
    func children(of id: MobileRoute) -> [AgentRow] { descendants[id] ?? [] }

    func groups(for scope: Scope, query: String = "") -> [MachineGroup] {
        guard scope != .everything || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return groups
        }
        let matches = Dictionary(grouping: rows(for: scope, query: query), by: \.hostID)
        return groups.compactMap { group in
            matches[group.id].map { MachineGroup(host: group.host, rows: $0) }
        }.sorted { left, right in
            guard let a = left.rows.first, let b = right.rows.first else { return false }
            return AgentRow.before(a, b)
        }
    }

    func rows(for scope: Scope, query: String = "") -> [AgentRow] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if scope == .everything && needle.isEmpty { return visible }
        return rows.filter { item in
            guard scope.includes(item.agent.state) else { return false }
            guard !needle.isEmpty else { return true }
            return [item.agent.project, item.agent.task, item.agent.provider, item.agent.source.rawValue, item.machine]
                .contains(where: { $0.localizedStandardContains(needle) })
        }
    }
}

struct Impression: Codable, Equatable, Sendable {
    enum Change: Equatable { case state, action, title, activity }
    let at: TimeInterval
    let state: MobileState
    let action: MobileAction
    let updatedAt: TimeInterval?
    private let titleID: String

    init(_ agent: MobileAgent, at: TimeInterval) {
        self.at = at
        state = agent.state
        action = agent.action
        updatedAt = agent.updatedAt
        titleID = MobileID.make(agent.task, agent.project)
    }

    func changes(in agent: MobileAgent) -> [Change] {
        var result = [Change]()
        if state != agent.state { result.append(.state) }
        else if action != agent.action { result.append(.action) }
        if titleID != MobileID.make(agent.task, agent.project) { result.append(.title) }
        if result.isEmpty, let updatedAt, let latest = agent.updatedAt, latest > updatedAt {
            result.append(.activity)
        }
        return result
    }
}
