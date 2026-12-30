import Foundation

public struct OrcaSnapshot: Sendable {
    public enum ReadError: Error {
        case invalidResponse
    }

    public enum State: String, Sendable {
        case working, blocked, waiting, done, unknown
    }

    public struct Identity: Hashable, Sendable {
        public let hostID: String
        public let sessionID: String

        // Host and session keys are opaque. Swift String equality folds Unicode equivalents.
        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.hostID.utf8.elementsEqual(rhs.hostID.utf8) && lhs.sessionID.utf8.elementsEqual(rhs.sessionID.utf8)
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(Data(hostID.utf8))
            hasher.combine(Data(sessionID.utf8))
        }
    }

    public struct Session: Sendable {
        public let id: Identity
        public let provider: String?
        public let state: State
        public let updatedAtMilliseconds: Int64?

        fileprivate func merging(_ other: Session) -> Session {
            if updatedAtMilliseconds != other.updatedAtMilliseconds {
                guard let updatedAtMilliseconds else { return other }
                guard let otherUpdatedAt = other.updatedAtMilliseconds else { return self }
                return otherUpdatedAt > updatedAtMilliseconds ? other : self
            }
            return Session(
                id: id,
                provider: provider == other.provider ? provider : nil,
                state: state == other.state ? state : .unknown,
                updatedAtMilliseconds: updatedAtMilliseconds
            )
        }
    }

    public struct Summary: Encodable, Sendable {
        public let rows: Int
        public let sessions: Int
        public let withoutIdentity: Int
        public let missingSessionID: Int
        public let missingHostID: Int
        public let duplicates: Int
        public let working: Int
        public let blocked: Int
        public let waiting: Int
        public let done: Int
        public let unknown: Int
        public let observedHosts: Int
        public let reportedHosts: Int
        public let omittedHosts: Int
        public let omittedSelectors: Int
        public let truncated: Bool
    }

    public let sessions: [Session]
    public let summary: Summary

    public static func decode(_ data: Data) throws -> OrcaSnapshot {
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              response.ok, let result = response.result else { throw ReadError.invalidResponse }

        var sessions: [Session] = []
        var indices: [Identity: Int] = [:]
        var observedHosts: Set<Data> = []
        var withoutIdentity = 0
        var missingSessionID = 0
        var missingHostID = 0
        for row in result.agents {
            if let hostID = row.hostID { observedHosts.insert(Data(hostID.utf8)) }
            else { missingHostID += 1 }
            if row.sessionID == nil { missingSessionID += 1 }
            guard let hostID = row.hostID, let sessionID = row.sessionID else {
                withoutIdentity += 1
                continue
            }

            let id = Identity(hostID: hostID, sessionID: sessionID)
            let session = Session(id: id, provider: row.provider, state: row.state, updatedAtMilliseconds: row.updatedAt)
            if let index = indices[id] {
                sessions[index] = sessions[index].merging(session)
            } else {
                indices[id] = sessions.count
                sessions.append(session)
            }
        }

        var counts: [State: Int] = [:]
        for session in sessions { counts[session.state, default: 0] += 1 }
        let scope = result.hostScope
        return OrcaSnapshot(sessions: sessions, summary: Summary(
            rows: result.agents.count,
            sessions: sessions.count,
            withoutIdentity: withoutIdentity,
            missingSessionID: missingSessionID,
            missingHostID: missingHostID,
            duplicates: result.agents.count - withoutIdentity - sessions.count,
            working: counts[.working, default: 0],
            blocked: counts[.blocked, default: 0],
            waiting: counts[.waiting, default: 0],
            done: counts[.done, default: 0],
            unknown: counts[.unknown, default: 0],
            observedHosts: observedHosts.count,
            reportedHosts: Set(scope.hostIds.map { Data($0.utf8) }).count,
            omittedHosts: Set((scope.omittedHostIds + scope.omittedHostSelectors.map(\.hostId)).map { Data($0.utf8) }).count,
            omittedSelectors: scope.omittedHostSelectors.count,
            truncated: result.truncated
        ))
    }

    private struct Response: Decodable {
        let ok: Bool
        let result: Result?
    }

    private struct Result: Decodable {
        let agents: [Row]
        let truncated: Bool
        let hostScope: HostScope
    }

    struct HostScope: Decodable {
        struct OmittedSelector: Decodable {
            let hostId: String
        }

        let hostIds: [String]
        let omittedHostIds: [String]
        let omittedHostSelectors: [OmittedSelector]

        private enum CodingKeys: String, CodingKey {
            case hostIds, omittedHostIds, omittedHostSelectors
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            hostIds = try fields.decode([String].self, forKey: .hostIds)
            omittedHostIds = try fields.decode([String].self, forKey: .omittedHostIds)
            omittedHostSelectors = fields.contains(.omittedHostSelectors)
                ? try fields.decode([OmittedSelector].self, forKey: .omittedHostSelectors)
                : []
        }
    }

    private struct Row: Decodable {
        let hostID: String?
        let sessionID: String?
        let provider: String?
        let state: State
        let updatedAt: Int64?

        private enum CodingKeys: String, CodingKey {
            case hostId, orcaSessionId, agent, state, updatedAt
        }

        init(from decoder: Decoder) throws {
            let fields = try? decoder.container(keyedBy: CodingKeys.self)
            hostID = Self.nonblank(try? fields?.decode(String.self, forKey: .hostId))
            sessionID = Self.nonblank(try? fields?.decode(String.self, forKey: .orcaSessionId))
            provider = Self.nonblank(try? fields?.decode(String.self, forKey: .agent))
            let stateName = try? fields?.decode(String.self, forKey: .state)
            state = stateName.flatMap(State.init(rawValue:)) ?? .unknown
            updatedAt = try? fields?.decode(Int64.self, forKey: .updatedAt)
        }

        private static func nonblank(_ value: String?) -> String? {
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return value
        }
    }
}
