import Foundation
#if canImport(NotchCore)
import NotchCore
#endif

struct OrcaSnapshotChecks {
    func keepsExactHostAndSessionPairs() throws {
        let snapshot = try decode(#"""
        {"orcaSessionId":"Same","hostId":"host-a","agent":"codex","kind":"chat","state":"working","updatedAt":1760000000123,
         "title":"private title","repo":"/private/repo","workspace":"private workspace","lastAssistantMessage":"private message"},
        {"orcaSessionId":"Same","hostId":"host-b","agent":"claude","kind":"terminal","state":"blocked","updatedAt":1760000000124},
        {"orcaSessionId":"same","hostId":"host-a","state":"waiting"}
        """#)

        XCTAssertEqual(snapshot.sessions.count, 3)
        let row = try XCTUnwrap(snapshot.sessions.first)
        XCTAssertEqual(row.id.hostID, "host-a")
        XCTAssertEqual(row.id.sessionID, "Same")
        XCTAssertEqual(row.provider, "codex")
        XCTAssertEqual(row.updatedAtMilliseconds, 1_760_000_000_123)
        XCTAssertEqual(snapshot.sessions.map(\.state), [.working, .blocked, .waiting])
        XCTAssertEqual(snapshot.summary.observedHosts, 2)

        let opaque = try decode(#"""
        {"orcaSessionId":"Same","hostId":"\u00e9","state":"working"},
        {"orcaSessionId":"Same","hostId":"e\u0301","state":"done"},
        {"orcaSessionId":"\u00e9","hostId":"A","state":"working"},
        {"orcaSessionId":"e\u0301","hostId":"A","state":"blocked"}
        """#)
        XCTAssertEqual(opaque.sessions.count, 4)
        XCTAssertEqual(opaque.summary.observedHosts, 3)
        XCTAssertEqual(opaque.summary.duplicates, 0)

        let encoded = try JSONEncoder().encode(snapshot.summary)
        let summary = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        for value in ["Same", "host-a", "host-b", "codex", "claude", "private", "1760000000123"] {
            XCTAssertFalse(summary.contains(value))
        }
    }

    func countsIncompleteRowsAndUnknownStates() throws {
        let snapshot = try decode(#"""
        {"orcaSessionId":"a","hostId":"host-a","mainAgentState":"done"},
        {"orcaSessionId":"b","hostId":"host-a","state":"paused","agent":false,"updatedAt":"yesterday"},
        {"orcaSessionId":"c","hostId":"host-a","state":"done"},
        {"orcaSessionId":"d","hostId":"host-a","state":false},
        {"hostId":"host-b","state":"working"},
        {"orcaSessionId":"e","hostId":" ","state":"blocked"},
        {}
        """#)

        XCTAssertEqual(snapshot.sessions.map(\.state), [.unknown, .unknown, .done, .unknown])
        XCTAssertNil(snapshot.sessions[1].provider)
        XCTAssertNil(snapshot.sessions[1].updatedAtMilliseconds)
        XCTAssertEqual(snapshot.summary.rows, 7)
        XCTAssertEqual(snapshot.summary.sessions, 4)
        XCTAssertEqual(snapshot.summary.withoutIdentity, 3)
        XCTAssertEqual(snapshot.summary.missingSessionID, 2)
        XCTAssertEqual(snapshot.summary.missingHostID, 2)
        XCTAssertEqual(snapshot.summary.unknown, 3)
        XCTAssertEqual(snapshot.summary.done, 1)
        XCTAssertEqual(snapshot.summary.working, 0)
        XCTAssertEqual(snapshot.summary.observedHosts, 2)
    }

    func handlesDuplicatesWithoutCountingThemTwice() throws {
        let snapshot = try decode(#"""
        {"orcaSessionId":"latest","hostId":"host-a","state":"done","agent":"codex","updatedAt":1},
        {"orcaSessionId":"latest","hostId":"host-a","state":"working","agent":"claude","updatedAt":2},
        {"orcaSessionId":"latest","hostId":"host-a","state":"done","agent":"codex"},
        {"orcaSessionId":"tie","hostId":"host-a","state":"done","agent":"codex","updatedAt":3},
        {"orcaSessionId":"tie","hostId":"host-a","state":"blocked","agent":"codex","updatedAt":3},
        {"orcaSessionId":"tie","hostId":"host-a","state":"done","agent":"claude","updatedAt":3}
        """#)

        XCTAssertEqual(snapshot.sessions.map(\.state), [.working, .unknown])
        XCTAssertEqual(snapshot.sessions.map(\.provider), ["claude", nil])
        XCTAssertEqual(snapshot.sessions.map(\.updatedAtMilliseconds), [2, 3])
        XCTAssertEqual(snapshot.summary.sessions, 2)
        XCTAssertEqual(snapshot.summary.duplicates, 4)
        XCTAssertEqual(snapshot.summary.working, 1)
        XCTAssertEqual(snapshot.summary.unknown, 1)
        XCTAssertEqual(snapshot.summary.done, 0)
    }

    func reportsCoverageAndRejectsUnreadableResponses() throws {
        let noSelectors = #"{"ok":true,"result":{"agents":[],"truncated":false,"hostScope":{"hostIds":["host-a"],"omittedHostIds":[]}}}"#
        let withoutSelectors = try OrcaSnapshot.decode(Data(noSelectors.utf8))
        XCTAssertEqual(withoutSelectors.summary.reportedHosts, 1)
        XCTAssertEqual(withoutSelectors.summary.omittedSelectors, 0)

        let snapshot = try decode("", truncated: true)
        XCTAssertTrue(snapshot.summary.truncated)
        XCTAssertEqual(snapshot.summary.reportedHosts, 2)
        XCTAssertEqual(snapshot.summary.observedHosts, 0)
        XCTAssertEqual(snapshot.summary.omittedHosts, 2)
        XCTAssertEqual(snapshot.summary.omittedSelectors, 2)

        for reply in [
            #"{"ok":false,"error":{"message":"private response"}}"#,
            #"{"ok":true,"result":{"agents":[],"truncated":false}}"#,
            #"{"ok":true,"result":{"agents":[],"truncated":false,"hostScope":{"hostIds":["host-a"]}}}"#,
            #"{"ok":true,"result":{"agents":[],"truncated":false,"hostScope":{"hostIds":["host-a"],"omittedHostIds":[],"omittedHostSelectors":null}}}"#,
            #"{"ok":true,"result":{"agents":[],"truncated":false,"hostScope":{"hostIds":["host-a"],"omittedHostIds":[],"omittedHostSelectors":false}}}"#,
            #"{"ok":true,"result":{"agents":}"#,
        ] {
            do {
                _ = try OrcaSnapshot.decode(Data(reply.utf8))
                XCTFail("invalid response was accepted")
            } catch let error as OrcaSnapshot.ReadError {
                XCTAssertEqual(error, .invalidResponse)
            }
        }
    }

    private func decode(_ agents: String, truncated: Bool = false) throws -> OrcaSnapshot {
        let reply = """
        {"id":"request","ok":true,"result":{"agents":[\(agents)],"truncated":\(truncated),
        "hostScope":{"hostIds":["host-a","host-b","host-a"],"omittedHostIds":["host-c"],
        "omittedHostSelectors":[{"hostId":"host-c","selector":"private selector"},{"hostId":"host-d","selector":"another"}]}},
        "_meta":{"runtimeId":"private runtime"}}
        """
        return try OrcaSnapshot.decode(Data(reply.utf8))
    }
}
