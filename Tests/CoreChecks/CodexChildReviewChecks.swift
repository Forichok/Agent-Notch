import Foundation
#if canImport(NotchCore)
import NotchCore
#endif

extension HookTests {
    func testCodexChildApprovalUsesItsOwnTurn() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
        defer { try? FileManager.default.removeItem(at: path) }
        var request: [String: Any] = [
            "session_id": "parent", "agent_id": "child", "turn_id": "child-turn",
            "hook_event_name": "PermissionRequest", "tool_name": "write_stdin",
            "transcript_path": path.path
        ]
        func write(_ reviewer: String, parent: String? = "parent", spawn: String? = "parent") throws {
            var meta: [String: Any] = ["id": "child"]
            meta["parent_thread_id"] = parent
            if let spawn { meta["source"] = ["subagent": ["thread_spawn": ["parent_thread_id": spawn]]] }
            let rows: [[String: Any]] = [
                ["type": "session_meta", "payload": meta],
                ["type": "turn_context", "payload": ["turn_id": "child-turn", "approvals_reviewer": reviewer]]
            ]
            var data = Data()
            for row in rows { data.append(try JSONSerialization.data(withJSONObject: row)); data.append(10) }
            try data.write(to: path)
        }
        func waits() throws -> Bool {
            try XCTUnwrap(HookEvent(vendor: .codex, payload: request)).waitsForAnswer
        }

        try write("auto_review")
        XCTAssertFalse(try waits())
        let server = HookServer(path: socketPath())
        let seen = Box<[String]>([])
        server.onEvent = { event, ticket in
            seen.value.append(event.tool ?? "")
            if let ticket { server.answer(ticket, .deny) }
        }
        try server.start()
        defer { server.stop() }
        func ask() throws -> HookDecision? {
            HookClient.send(vendor: .codex, payload: try JSONSerialization.data(withJSONObject: request),
                            wait: 2, path: server.path, pathCheck: { _ in true })
        }
        XCTAssertNil(try ask())
        XCTAssertEqual(seen.value, [])
        try write("user")
        XCTAssertTrue(try waits())
        XCTAssertEqual(try ask(), .deny)
        XCTAssertEqual(seen.value, ["write_stdin"])

        try write("auto_review", parent: nil)
        XCTAssertFalse(try waits())
        try write("auto_review", spawn: nil)
        XCTAssertFalse(try waits())
        try write("auto_review", parent: nil, spawn: nil)
        XCTAssertTrue(try waits())
        try write("auto_review", parent: "another")
        XCTAssertTrue(try waits())
        try write("auto_review", spawn: "another")
        XCTAssertTrue(try waits())
        try write("auto_review")
        for (field, wrong) in [("agent_id", "sibling"), ("session_id", "other"), ("turn_id", "parent-turn")] {
            let original = request[field]
            request[field] = wrong
            XCTAssertTrue(try waits())
            request[field] = nil
            if field == "session_id" {
                XCTAssertNil(HookEvent(vendor: .codex, payload: request))
            } else {
                XCTAssertTrue(try waits())
            }
            request[field] = original
        }
    }
}
