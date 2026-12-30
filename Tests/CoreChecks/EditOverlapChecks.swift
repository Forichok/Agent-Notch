import Foundation

struct EditOverlapChecks {
    let a = Agent(id: "a", vendor: .claude, title: "Routes", state: .waiting, project: "Atlas", cwd: "/repo")
    let b = Agent(id: "b", vendor: .codex, title: "Cache", state: .working, project: "Atlas", cwd: "/other")
    let path = "/repo/Routes/Store.swift"

    private func request(_ agent: Agent, _ path: String, cwd: String? = nil, ticket: Int = 1) throws -> PendingAsk {
        var fields: Rec = ["hook_event_name": "PermissionRequest", "session_id": agent.id]
        fields["cwd"] = cwd
        if agent.vendor == .codex {
            fields["tool_name"] = "apply_patch"
            fields["tool_input"] = ["command": "*** Begin Patch\n*** Update File: old\n*** Move to: \(path)\n*** End Patch"]
        } else {
            fields["tool_name"] = "Write"
            fields["tool_input"] = ["file_path": path, "content": "text"]
        }
        let event = try XCTUnwrap(HookEvent(vendor: agent.vendor, payload: fields))
        return PendingAsk(ticket: ticket, event: event, at: 990)
    }

    func pending() throws {
        let first = try request(a, "Routes/Store.swift")
        let second = try request(b, "./Routes/../Routes/Store.swift", cwd: "/repo", ticket: 2)
        func check(_ other: PendingAsk, agents: [Agent]? = nil, now: Double = 1000) -> EditOverlap? {
            .find(for: first, pending: [other, first], agents: agents ?? [a, b], writes: [:], now: now)
        }
        let sameFile = try XCTUnwrap(check(second))
        XCTAssertEqual(sameFile.file, path)
        XCTAssertEqual(sameFile.agentID, b.id)
        XCTAssertEqual(sameFile.source, .request(second.ticket))
        let third = try request(b, path, ticket: 3)
        let matches = EditOverlap.matches(for: first, pending: [second, first, third], agents: [a, b],
                                          writes: [b.id: [path: 999]], now: 1000)
        XCTAssertEqual(matches.map(\.source), [.request(2), .request(3)])
        XCTAssertEqual(check(try request(b, path, ticket: 2))?.file, path)
        XCTAssertNil(check(try request(b, "Routes/Store.swift", ticket: 2)), "Separate worktrees")
        XCTAssertNil(check(try request(b, "Store.swift", cwd: "/repo/Tests", ticket: 2)))
        XCTAssertNil(check(try request(a, path, ticket: 3)), "A session is not its own competitor")
        XCTAssertNil(check(second, agents: [a]), "Hidden agent")
        XCTAssertNil(check(second, agents: [b]), "Hidden request")
        XCTAssertNil(check(second, now: 989))
        XCTAssertNil(check(second, now: 1200))
        var wrong = b
        wrong.vendor = .claude
        XCTAssertNil(check(second, agents: [a, wrong]))
        for delivery in [AnswerDelivery.sent, .delivered, .notDelivered] {
            var stale = second
            stale.delivery = delivery
            XCTAssertNil(check(stale))
        }
        XCTAssertNil(EditOverlap.find(for: first, pending: [second], agents: [a, b], writes: [:], now: 1000))

        var writer = b
        writer.vendor = .claude
        let large = try XCTUnwrap(HookEvent(vendor: .claude, payload: [
            "hook_event_name": "PermissionRequest", "session_id": writer.id, "tool_name": "Write",
            "tool_input": ["file_path": path, "content": String(repeating: "x", count: 65536)]
        ]))
        XCTAssertFalse(large.canAllowFromNotch)
        let unreadable = PendingAsk(ticket: 4, event: large, at: 990)
        XCTAssertEqual(check(unreadable, agents: [a, writer])?.source, .request(4),
                       "A large file request still identifies its target")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Route.swift")
        try Data().write(to: file)
        let link = folder.appendingPathComponent("entry.swift")
        let hard = folder.appendingPathComponent("copy.swift")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        try FileManager.default.linkItem(at: file, to: hard)
        let original = try request(a, file.path)
        let lowercase = folder.appendingPathComponent("route.swift")
        var aliases = [link, hard]
        if FileManager.default.fileExists(atPath: lowercase.path) { aliases.append(lowercase) }
        for alias in aliases {
            let another = try request(b, alias.path, ticket: 5)
            let conflict = EditOverlap.find(for: original, pending: [original, another], agents: [a, b], writes: [:], now: 1000)
            XCTAssertEqual(conflict?.source, .request(5), "Two names for the same file")
        }
    }

    func recent() throws {
        let ask = try request(a, path)
        func match(_ by: String, at timestamp: Double, visible: [Agent]? = nil) -> EditOverlap? {
            .find(for: ask, pending: [ask], agents: visible ?? [a, b], writes: [by: [path: timestamp]], now: 1000)
        }
        XCTAssertEqual(match(b.id, at: 400)?.source, .edit(400))
        XCTAssertNil(match(b.id, at: 399))
        XCTAssertNil(match(b.id, at: 1001))
        XCTAssertNil(match(a.id, at: 989))
        XCTAssertNil(match(b.id, at: 989, visible: [a]))
        let another = try request(b, path, ticket: 2)
        let preferred = EditOverlap.find(for: ask, pending: [ask, another], agents: [a, b],
                                         writes: [b.id: [path: 999]], now: 1000)
        XCTAssertEqual(preferred?.source, .request(2))
    }
}
