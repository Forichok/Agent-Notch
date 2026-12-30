import CryptoKit
import Foundation

/// IDs in URLs are opaque. An agent is addressed by (host, agent), never by title.
public enum MobileID {
    public static func make(_ parts: String...) -> String {
        var hash = SHA256()
        for part in parts {
            var count = UInt64(part.utf8.count).bigEndian
            withUnsafeBytes(of: &count) { hash.update(bufferPointer: $0) }
            hash.update(data: Data(part.utf8))
        }
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: hash.finalize().prefix(16).flatMap {
            [digits[Int($0 >> 4)], digits[Int($0 & 15)]]
        }, as: UTF8.self)
    }

    public static func valid(_ value: String) -> Bool {
        value.utf8.count == 32 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// Keep a short, stable prefix visible even when the picker truncates a long computer name.
    public static func computerLabels(_ items: [(id: String, name: String)]) -> [String] {
        let groups = Dictionary(grouping: items.indices, by: { items[$0].name.lowercased() })
        var result = items.map(\.name)
        for indices in groups.values where indices.count > 1 {
            let keys = indices.map { make("computer-label", items[$0].id) }
            var length = 4
            while length < 32 && Set(keys.map { $0.prefix(length) }).count < indices.count { length += 2 }
            for (index, key) in zip(indices, keys) {
                result[index] = key.prefix(length).uppercased() + " · " + items[index].name
            }
        }
        return result
    }
}

public enum MobileSource: String, Codable, Equatable, Sendable { case orca, notch }
public enum MobileHealth: String, Codable, Equatable, Sendable { case online, partial, offline }
public enum MobileState: String, Codable, Equatable, Sendable {
    case working, waiting, blocked, done, error, unknown

    public var needsAttention: Bool { self == .waiting || self == .blocked || self == .error }
}
public enum MobileAction: String, Codable, Equatable, Sendable {
    case working, monitoring, thinking, reading, searching, editing, testing, building, running, reviewing
    case waiting, blocked, done, error, unknown
}

/// Only the fields shown on mobile cross the boundary. All times are Unix seconds.
public struct MobileAgent: Codable, Equatable, Sendable {
    public var id: String
    public var source: MobileSource
    public var provider: String
    public var state: MobileState
    public var project: String
    public var task: String
    public var action: MobileAction
    public var updatedAt: TimeInterval?
    public var waitingSince: TimeInterval?
    public var parentID: String?
    public var orcaID: String?
    public var temporary: Bool

    /// Both the phone and the Mac's byte budget must keep the same queue at the top.
    public var priority: (Int, TimeInterval) {
        switch state {
        case .waiting, .blocked: (0, waitingSince ?? updatedAt ?? .infinity)
        case .error: (1, -(updatedAt ?? 0))
        case .working: (2, -(updatedAt ?? 0))
        case .unknown: (3, -(updatedAt ?? 0))
        case .done: (4, -(updatedAt ?? 0))
        }
    }

    public init(id: String, source: MobileSource, provider: String, state: MobileState,
                project: String, task: String, action: MobileAction, updatedAt: TimeInterval?,
                waitingSince: TimeInterval? = nil, parentID: String? = nil, orcaID: String? = nil,
                temporary: Bool = false) {
        self.id = id
        self.source = source
        self.provider = provider
        self.state = state
        self.project = project
        self.task = task
        self.action = action
        self.updatedAt = updatedAt
        self.waitingSince = waitingSince
        self.parentID = parentID
        self.orcaID = orcaID
        self.temporary = temporary
    }
}

public struct MobileHost: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var checkedAt: TimeInterval?
    public var health: MobileHealth
    public var agents: [MobileAgent]
    public var omitted: Int

    public init(id: String, name: String, checkedAt: TimeInterval?, health: MobileHealth,
                agents: [MobileAgent], omitted: Int = 0) {
        self.id = id
        self.name = name
        self.checkedAt = checkedAt
        self.health = health
        self.agents = agents
        self.omitted = omitted
    }
}

public struct MobileSnapshot: Codable, Equatable, Sendable {
    public static let maxBytes = 1_048_576
    public static let maxHosts = 256
    public var version: Int = 1
    public var generatedAt: TimeInterval
    public var hosts: [MobileHost]
    public var redacted: Bool

    public init(generatedAt: TimeInterval, hosts: [MobileHost], redacted: Bool = false) {
        self.generatedAt = generatedAt
        self.hosts = hosts
        self.redacted = redacted
    }

    public enum Failure: Error { case invalid, oversized, unsupported }

    public func encoded() throws -> Data {
        try validate()
        let bytes = try JSONEncoder().encode(self)
        guard bytes.count <= Self.maxBytes else { throw Failure.oversized }
        return bytes
    }

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= maxBytes else { throw Failure.oversized }
        let result = try JSONDecoder().decode(Self.self, from: data)
        try result.validate()
        return result
    }

    private func validate() throws {
        func time(_ t: TimeInterval?) -> Bool {
            guard let t else { return true }
            return t.isFinite && (0...253_402_300_799).contains(t)
        }
        guard version == 1 else { throw Failure.unsupported }
        guard time(generatedAt), hosts.count <= Self.maxHosts, Set(hosts.map(\.id)).count == hosts.count else {
            throw Failure.invalid
        }
        for host in hosts {
            guard MobileID.valid(host.id), host.name.utf8.count <= 512,
                  time(host.checkedAt), (0...1_000_000).contains(host.omitted),
                  Set(host.agents.map(\.id)).count == host.agents.count else { throw Failure.invalid }
            for agent in host.agents {
                guard MobileID.valid(agent.id), agent.parentID.map(MobileID.valid) ?? true,
                      agent.parentID != agent.id, time(agent.updatedAt), time(agent.waitingSince),
                      agent.provider.utf8.count <= 256, agent.project.utf8.count <= 1024,
                      agent.task.utf8.count <= 2048 else { throw Failure.invalid }
                if let raw = agent.orcaID {
                    guard agent.source == .orca, !agent.temporary, (1...1024).contains(raw.utf8.count),
                          !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
                    else { throw Failure.invalid }
                }
            }
        }
        if redacted && self != redactingDetails() { throw Failure.invalid }
    }

    public func agent(for route: MobileRoute) -> MobileAgent? {
        guard case let .agent(host, session) = route else { return nil }
        return hosts.first { $0.id == host }?.agents.first { $0.id == session }
    }

    public func redactingDetails() -> Self {
        var result = self
        result.redacted = true
        for h in result.hosts.indices {
            result.hosts[h].name = ""
            for a in result.hosts[h].agents.indices {
                result.hosts[h].agents[a].provider = ""
                result.hosts[h].agents[a].project = ""
                result.hosts[h].agents[a].task = ""
                result.hosts[h].agents[a].action = .unknown
                result.hosts[h].agents[a].orcaID = nil
            }
        }
        return result
    }
}

public enum MobileRoute: Hashable, Sendable {
    case agent(host: String, session: String)
    case host(String)
    case attention
    case hostAttention(String)
    case overview

    public var url: URL {
        switch self {
        case let .agent(host, session): return URL(string: "agentnotch://agent/\(host)/\(session)")!
        case let .host(host): return URL(string: "agentnotch://host/\(host)")!
        case .attention: return URL(string: "agentnotch://attention")!
        case let .hostAttention(host): return URL(string: "agentnotch://attention/\(host)")!
        case .overview: return URL(string: "agentnotch://overview")!
        }
    }

    public init?(url: URL) {
        guard url.scheme == "agentnotch", url.absoluteString.utf8.count < 128 else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        switch (url.host, parts.count) {
        case ("agent", 2) where parts.allSatisfy(MobileID.valid): self = .agent(host: parts[0], session: parts[1])
        case ("host", 1) where parts.allSatisfy(MobileID.valid): self = .host(parts[0])
        case ("attention", 0): self = .attention
        case ("attention", 1) where parts.allSatisfy(MobileID.valid): self = .hostAttention(parts[0])
        case ("overview", 0): self = .overview
        default: return nil
        }
        guard url.absoluteString == self.url.absoluteString else { return nil }
    }
}
