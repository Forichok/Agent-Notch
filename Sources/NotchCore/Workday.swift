import Foundation

/// Only state transitions are recorded. Titles and paths stay in memory and aren't copied into frames.
public struct Workday: Sendable {
    public struct Completion: Equatable, Sendable {
        public let agentID: String
        public let project: String
        public let since: Date
        public let at: Date
    }

    /// Keep one result per session. A new turn can change its title, location and state.
    public struct Finish: Equatable, Sendable {
        public let agent: Agent
        public let completion: Completion
    }

    private struct State: Equatable, Sendable {
        let project: String
        let cwd: String?
        let parent: String?
        let state: AgentState
        let interrupted: Bool
    }

    private struct Frame: Sendable {
        let time: Date
        var members: [String: State]
    }

    public private(set) var started: Date
    public private(set) var archive: [String: Agent] = [:]
    public private(set) var completions: [Completion] = []
    public private(set) var latest: [String: Finish] = [:]
    public private(set) var changed: [String: Date] = [:]
    public private(set) var peak = 0
    private var running: [String: Date] = [:]
    private var frames: [Frame] = []

    public init(started: Date) { self.started = started }

    public var projects: Set<String> { Set(frames.flatMap { $0.members.values.map(\.project) }) }
    public var times: [Date] { frames.map(\.time) }
    public var loads: [Int] { frames.map { Self.count($0.members) } }

    private static func count(_ members: [String: State]) -> Int {
        members.values.filter { $0.state == .working }.count
    }

    public mutating func observe(_ agents: [Agent], at now: Date, synchronizing: Bool = false, calendar: Calendar = .current) {
        if !calendar.isDate(started, inSameDayAs: now) || now < (frames.last?.time ?? started) {
            self = Workday(started: now)
        }
        let previous = frames.last?.members ?? [:]
        let baseline = frames.isEmpty || synchronizing
        var members: [String: State] = [:]
        for agent in agents where members[agent.id] == nil {
            let id = agent.id
            var snapshot = agent
            snapshot.ask = nil
            snapshot.activity = nil
            if archive[id] != snapshot { archive[id] = snapshot }
            let current = State(project: agent.project, cwd: agent.cwd, parent: agent.parentId,
                                state: agent.state, interrupted: agent.interrupted)
            members[id] = current
            guard current != previous[id] else { continue }
            if !baseline, agent.parentId == nil {
                changed[id] = now
                if current.state == .done, !current.interrupted, let since = running[id] {
                    let completion = Completion(agentID: id, project: agent.project, since: since, at: now)
                    completions.append(completion)
                    latest[id] = Finish(agent: snapshot, completion: completion)
                }
            }
            if agent.state == .working && running[id] == nil { running[id] = now }
            if agent.state == .done { running[id] = nil }
        }
        guard previous != members || frames.isEmpty else { return }
        running = running.filter { members[$0.key] != nil }
        peak = max(peak, Self.count(members))
        frames.append(Frame(time: now, members: members))
        // Bound memory during a very noisy day. Keep the first view and most recent changes.
        if frames.count > 2048 {
            frames = frames.enumerated().compactMap { $0.offset >= 1024 || $0.offset.isMultiple(of: 2) ? $0.element : nil }
        }
    }

    public mutating func remove(where excluded: (Agent) -> Bool) {
        var removed = Set(archive.values.filter(excluded).map(\.id))
        for (id, result) in latest where excluded(result.agent) { removed.insert(id) }
        // A session can change worktrees. Drop its history if any earlier location is hidden.
        for frame in frames {
            for (id, value) in frame.members where !removed.contains(id) {
                guard var snapshot = archive[id] else { continue }
                snapshot.project = value.project
                snapshot.cwd = value.cwd
                snapshot.parentId = value.parent
                snapshot.state = value.state
                if excluded(snapshot) { removed.insert(id) }
            }
        }
        guard !removed.isEmpty else { return }
        for id in removed { archive[id] = nil; running[id] = nil; changed[id] = nil; latest[id] = nil }
        completions.removeAll { removed.contains($0.agentID) }
        for i in frames.indices {
            frames[i].members = frames[i].members.filter { !removed.contains($0.key) }
        }
        peak = loads.max() ?? 0
    }

    public func agents(at time: Date) -> [Agent] {
        var low = 0, high = frames.count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].time <= time { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return [] }
        return frames[low - 1].members.compactMap { id, value in
            guard var agent = archive[id] else { return nil }
            agent.project = value.project
            agent.cwd = value.cwd
            agent.parentId = value.parent
            agent.state = value.state
            agent.interrupted = value.interrupted
            agent.helperCount = 0
            return agent
        }.sorted { $0.id < $1.id }
    }

    public func changes(since time: Date) -> [Agent] {
        changed.filter { $0.value > time }.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }.compactMap { archive[$0.key] }
    }

    public var finished: [Agent] {
        var ids = Set<String>()
        return completions.reversed().compactMap { ids.insert($0.agentID).inserted ? latest[$0.agentID]?.agent : nil }
    }
}
