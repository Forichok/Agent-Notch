import Foundation

public actor MobileCollection {
    public enum Purpose: Sendable { case refresh, oneTimeSnapshot }
    public enum CollectionError: Error, Equatable, Sendable {
        case tooManyEnvironments
        case superseded
    }

    private struct Policy: Equatable {
        let claude: Bool
        let codex: Bool
        let glm: Bool
        let hiddenProjects: [Data]
        let redacted: Bool

        init(_ filter: ListFilter, redacted: Bool) {
            claude = filter.claude
            codex = filter.codex
            glm = filter.glm
            hiddenProjects = filter.hiddenProjects.map { Data($0.utf8) }
            self.redacted = redacted
        }
    }

    private struct ReadResult: Sendable {
        let index: Int
        let hosts: [MobileHost]?
    }

    private let orca: MobileOrca?
    private let purpose: Purpose
    private var revision: UInt64 = 0
    private var policy: Policy?
    private var lastPaired: [String: [MobileHost]] = [:]
    private var nextEnvironment = 0

    public init(orca: MobileOrca?, purpose: Purpose = .refresh) {
        self.orca = orca
        self.purpose = purpose
    }

    public func collect(agents: [Agent], localName: String, filter: ListFilter,
                        selected: [MobileOrca.PairedEnvironment], now: TimeInterval, redacted: Bool) async throws -> MobileSnapshot {
        guard selected.count < MobileSnapshot.maxHosts else { throw CollectionError.tooManyEnvironments }
        try Task.checkCancellation()
        revision &+= 1
        let requestRevision = revision
        let newPolicy = Policy(filter, redacted: redacted)
        if policy != newPolicy {
            lastPaired.removeAll()
            policy = newPolicy
        }

        var ids: Set<String> = []
        let environments = selected.filter { ids.insert($0.id).inserted }
        lastPaired = lastPaired.filter { ids.contains($0.key) }
        var local = MobileSources.notchHost(agents: filter.apply(agents), name: localName, now: now)
        let reads: [[MobileHost]?]
        if let orca {
            let result = await Self.read(orca, selected: environments, localName: localName,
                                         filter: filter, now: now, start: nextEnvironment, purpose: purpose)
            guard requestRevision == revision else { throw CollectionError.superseded }
            try Task.checkCancellation()
            reads = result.hosts
            nextEnvironment = result.next
            if let orcaHost = reads[0]?.first(where: { $0.id == local.id }) {
                local.agents.append(contentsOf: orcaHost.agents)
                local.omitted += orcaHost.omitted
                local.health = orcaHost.health == .online ? .online : .partial
            } else {
                local.health = .partial
            }
        } else {
            reads = Array(repeating: nil, count: environments.count + 1)
        }

        var hosts = [local]
        for (index, environment) in environments.enumerated() {
            let placeholder = MobileOrca.pairedHostID(environmentID: environment.id)
            if let received = reads[index + 1], !received.isEmpty, received.allSatisfy({ $0.id != placeholder }) {
                lastPaired[environment.id] = redacted
                    ? MobileSnapshot(generatedAt: now, hosts: received).redactingDetails().hosts
                    : received
                hosts.append(contentsOf: received)
            } else if let previous = lastPaired[environment.id] {
                hosts.append(contentsOf: previous.map { host in
                    var offline = host
                    offline.health = .offline
                    return offline
                })
            } else {
                hosts.append(MobileHost(id: placeholder, name: environment.name, checkedAt: nil, health: .offline, agents: []))
            }
        }
        if hosts.count > MobileSnapshot.maxHosts {
            hosts = Array(hosts.prefix(MobileSnapshot.maxHosts))
            hosts[0].health = .partial
        }
        let labels = MobileID.computerLabels(hosts.map { ($0.id, $0.name) })
        let cutoff = now - 86_400
        for index in hosts.indices {
            hosts[index].name = labels[index]
            hosts[index].agents.removeAll { agent in
                agent.state == .done && agent.updatedAt.map { $0 < cutoff } == true
            }
        }
        let snapshot = MobileSnapshot(generatedAt: now, hosts: hosts)
        return try Self.limit(redacted ? snapshot.redactingDetails() : snapshot)
    }

    public func forget(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        revision &+= 1
        for id in ids { lastPaired[id] = nil }
    }

    /// Reserve time for the rest of an 8-second network refresh. A one-time
    /// import has no next refresh, so give each selected machine its own
    /// bounded attempt. Both paths use eight concurrent reads at most.
    private static func read(_ orca: MobileOrca, selected: [MobileOrca.PairedEnvironment], localName: String,
                             filter: ListFilter, now: TimeInterval, start: Int,
                             purpose: Purpose) async -> (hosts: [[MobileHost]?], next: Int) {
        let environments: [MobileOrca.Environment] = [.local] + selected.map { .paired($0) }
        let offset = selected.isEmpty ? 0 : start % selected.count
        let order = [0] + selected.indices.map { ($0 + offset) % selected.count + 1 }
        let deadline = purpose == .refresh ? ProcessInfo.processInfo.systemUptime + 4.5 : .infinity
        return await withTaskGroup(of: ReadResult.self) { group in
            var results = [[MobileHost]?](repeating: nil, count: environments.count)
            var cursor = 0
            while !Task.isCancelled {
                if cursor >= order.count || ProcessInfo.processInfo.systemUptime >= deadline { break }
                let index = order[cursor]
                let environment = environments[index]
                cursor += 1
                group.addTask {
                    let remaining = deadline - ProcessInfo.processInfo.systemUptime
                    guard remaining > 0, !Task.isCancelled else { return ReadResult(index: index, hosts: nil) }
                    let hosts = try? await orca.limitingTimeout(to: remaining).snapshot(
                        environment: environment, localName: localName, filter: filter, now: now)
                    return ReadResult(index: index, hosts: hosts)
                }
                if cursor >= 8, let result = await group.next() { results[result.index] = result.hosts }
            }
            for await result in group { results[result.index] = result.hosts }
            return (results, cursor < order.count ? max(order[cursor] - 1, 0) : 0)
        }
    }

    private struct Candidate {
        let host: Int
        let row: Int
        let priority: (Int, TimeInterval)
    }

    private static func limit(_ snapshot: MobileSnapshot) throws -> MobileSnapshot {
        if try fits(snapshot) { return snapshot }

        var ranked: [Candidate] = []
        for (hostIndex, host) in snapshot.hosts.enumerated() {
            for (rowIndex, agent) in host.agents.enumerated() {
                ranked.append(Candidate(host: hostIndex, row: rowIndex, priority: agent.priority))
            }
        }
        ranked.sort { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return (lhs.host, lhs.row) < (rhs.host, rhs.row)
        }

        func keeping(_ count: Int) -> MobileSnapshot {
            var indices = [Set<Int>](repeating: [], count: snapshot.hosts.count)
            for candidate in ranked.prefix(count) { indices[candidate.host].insert(candidate.row) }
            var trimmed = snapshot
            for index in trimmed.hosts.indices {
                let source = snapshot.hosts[index].agents
                let selected = indices[index]
                let removed = source.count - selected.count
                guard removed > 0 else { continue }
                trimmed.hosts[index].agents = selected.sorted().map { source[$0] }
                trimmed.hosts[index].omitted += removed
                if trimmed.hosts[index].health == .online { trimmed.hosts[index].health = .partial }
            }
            return trimmed
        }

        var best = keeping(0)
        guard try fits(best) else { throw MobileSnapshot.Failure.oversized }
        var low = 1
        var high = ranked.count - 1
        while low <= high {
            let middle = low + (high - low) / 2
            let candidate = keeping(middle)
            if try fits(candidate) {
                best = candidate
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return best
    }

    private static func fits(_ snapshot: MobileSnapshot) throws -> Bool {
        do {
            return try snapshot.encoded().count <= MobileWire.maxSnapshotSize
        } catch MobileSnapshot.Failure.oversized {
            return false
        }
    }
}
