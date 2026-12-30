import Foundation

/// A temporary sound filter for a single turn. Preferences still choose the actual sound.
public struct SessionSoundPolicy: Sendable {
    private var enabledAt: [Agent.ID: Double] = [:]
    public var active: Set<Agent.ID> { Set(enabledAt.keys) }

    public init() {}

    public mutating func enable(for agent: Agent, now: Double) {
        guard agent.state.isLive, !agent.interrupted else { return }
        enabledAt[agent.id] = now
    }

    public mutating func disable(for id: Agent.ID) {
        enabledAt[id] = nil
    }

    public mutating func update(_ agents: [Agent]) {
        guard !enabledAt.isEmpty else { return }
        let current = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        enabledAt = enabledAt.filter { id, enabled in
            guard let agent = current[id], agent.state.isLive, !agent.interrupted else { return false }
            // The transcript can arrive after this turn's UserPromptSubmit hook.
            return agent.promptAt.map { $0 <= enabled } ?? true
        }
    }

    public func allows(_ event: SoundEvent, for id: Agent.ID) -> Bool {
        enabledAt[id] == nil || event.isAttentionRequest
    }
}

/// Read and reminded requests stay consumed until the underlying request disappears.
public struct AttentionReminderSchedule: Sendable {
    public enum ID: Hashable, Sendable {
        case hook(Int)
        case waiting(Agent.ID, promptAt: Double?, ask: String?)
    }

    public struct Candidate: Sendable {
        public let id: ID
        public let requestedAt: Double?
        public let expiresAt: Double?
        public let eligible: Bool

        public init(id: ID, requestedAt: Double? = nil, expiresAt: Double? = nil, eligible: Bool = true) {
            self.id = id
            self.requestedAt = requestedAt
            self.expiresAt = expiresAt
            self.eligible = eligible
        }

        public init(waiting agent: Agent, eligible: Bool, hooks: HookState? = nil) {
            let at = hooks?.shown[agent.id]?.at ?? agent.promptAt
            self.init(id: .waiting(agent.id, promptAt: at, ask: agent.ask), eligible: eligible)
        }

        var delay: Double {
            switch id {
            case .hook: 60
            case .waiting: 300
            }
        }
    }

    private var firstSeen: [ID: Double] = [:]
    private var consumed = Set<ID>()

    public init() {}

    public mutating func markSeen(_ id: ID) {
        consumed.insert(id)
    }

    /// Call markSeen after presentation. A busy surface leaves the request eligible for the next tick.
    public mutating func update(_ candidates: [Candidate], now: Double, deliver: Bool = true) -> [ID] {
        let current = Set(candidates.map(\.id))
        firstSeen = firstSeen.filter { current.contains($0.key) }
        consumed.formIntersection(current)
        var due: [ID] = []
        for candidate in candidates where !consumed.contains(candidate.id) {
            let id = candidate.id
            guard candidate.eligible, now < (candidate.expiresAt ?? .infinity) else {
                consumed.insert(id)
                continue
            }
            let start = candidate.requestedAt ?? firstSeen[id] ?? now
            firstSeen[id] = start
            guard deliver, now >= start + candidate.delay else { continue }
            due.append(id)
        }
        return due
    }
}
