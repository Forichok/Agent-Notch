import Foundation

/// A bounded, in-memory history. Resolve titles against the current list when displaying it.
public struct SessionHistory: Equatable, Sendable {
    public enum Kind: Sendable { case working, resumed, waiting, error, done, interrupted }

    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: Int
        public let agentID: String
        public let kind: Kind
        public let time: Double
        public let initial: Bool
    }

    public private(set) var entries: [Entry] = []
    private var previous: [String: Kind] = [:]
    private var hasBaseline = false
    private var serial = 0
    private var seen = 0
    public var hasUnread: Bool { entries.contains { !$0.initial && $0.id > seen } }

    public init() {}

    public mutating func markRead() { seen = serial }

    /// A visibility change establishes a new baseline without announcing revealed sessions.
    public mutating func observe(_ agents: [Agent], now: Double, synchronizing: Bool = false) {
        let initial = !hasBaseline
        var next: [String: Kind] = [:]
        var added: [Entry] = []
        for agent in agents where next[agent.id] == nil {
            let state: Kind
            switch agent.state {
            case .working: state = .working
            case .waiting: state = .waiting
            case .done: state = agent.interrupted ? .interrupted : .done
            case .error: state = .error
            }
            next[agent.id] = state
            let last = previous[agent.id]
            guard !synchronizing, last != state else { continue }
            serial += 1
            let kind: Kind = last != nil && state == .working ? .resumed : state
            let time = initial && agent.lastAt > 0 ? min(agent.lastAt, now) : now
            added.append(Entry(id: serial, agentID: agent.id, kind: kind, time: time, initial: initial))
        }
        guard next != previous else { return }
        hasBaseline = true
        previous = next
        entries.removeAll { next[$0.agentID] == nil }
        if initial { added.sort { $0.time > $1.time } }
        entries.insert(contentsOf: added, at: 0)
        if entries.count > 50 { entries.removeLast(entries.count - 50) }
    }
}
