import Foundation

struct LaterEditChecks {
    let subject = Agent(id: "a", vendor: .codex, title: "Routes", state: .done, project: "Maps", cwd: "/repo")
    let peer = Agent(id: "b", vendor: .claude, title: "Cache", state: .working, project: "Maps", cwd: "/repo")
    let passed = CommandRun(command: "swift test", ok: true, at: 20, finishedAt: 50)
    func edit(_ path: String, _ at: Double, _ result: Double?) -> FileChange {
        FileChange(path: path, added: 2, removed: 1, at: at, confirmedAt: result)
    }

    func timeline() throws {
        let file = "Routes/Store.swift"
        var result = AgentDetail(files: [edit(file, 10, 11)], commands: [passed])
        var working = AgentDetail(files: [edit("/repo/Routes/Store.swift", 53, 55)])
        func changes(_ other: Agent? = nil, now: Double = 60) -> [LaterEdit] {
            LaterEdit.evaluate(readings: [
                subject.id: WorkReading(agent: subject, detail: result, context: nil),
                peer.id: WorkReading(agent: other ?? peer, detail: working, context: nil)
            ], now: now)
        }
        let issue = try XCTUnwrap(changes().first)
        XCTAssertEqual(issue.agentID, subject.id)
        XCTAssertEqual(issue.editorID, peer.id)
        XCTAssertEqual(issue.file, "/repo/Routes/Store.swift")
        XCTAssertEqual(issue.finishedAt, 50)
        XCTAssertEqual(issue.editedAt, 55)
        XCTAssertEqual(issue.command(in: result), passed)
        let draft = try XCTUnwrap(issue.recheckPrompt(in: result, cwd: subject.cwd))
        XCTAssertTrue(draft.contains("Routes/Store.swift"))
        XCTAssertFalse(draft.contains("/repo"))
        XCTAssertFalse(draft.contains(passed.command))
        XCTAssertNil(issue.recheckPrompt(in: result, cwd: "/different"))
        var newer = result
        newer.commands = [CommandRun(command: "swift test", ok: true, at: 54, finishedAt: 58)]
        XCTAssertNil(issue.command(in: newer), "A different run was offered in place of the old one")
        XCTAssertNil(issue.recheckPrompt(in: newer, cwd: subject.cwd))
        XCTAssertTrue(changes(now: 54).isEmpty)
        var separate = peer
        separate.cwd = "/repo-copy"
        working.files = [edit(file, 53, 55)]
        XCTAssertTrue(changes(separate).isEmpty, "A different checkout has the same project and path")
        working.files = [edit("Other/Store.swift", 53, 55)]
        XCTAssertTrue(changes().isEmpty)
        for item in [edit(file, 51, nil), edit(file, 40, 50), edit(file, 49, 55), edit(file, 49, 49), edit(file, 50, 50)] {
            working.files = [item]
            XCTAssertTrue(changes().isEmpty)
        }
        working.files = [edit(file, 53, 55)]
        result.files = [edit(file, 10, nil)]
        XCTAssertTrue(changes().isEmpty, "An unconfirmed write tied two agents together")
        result.files = [edit(file, 10, 11)]
        for test in [CommandRun(command: "swift test", ok: false, at: 21, finishedAt: 51),
                     CommandRun(command: "swift test", ok: nil, at: 21),
                     CommandRun(command: "swift test", ok: true, at: 21),
                     CommandRun(command: "swift test", ok: true, at: 56, finishedAt: 60)] {
            result.commands = [passed, test]
            XCTAssertTrue(changes().isEmpty)
        }
        result.commands = [passed]
        result.files = [edit(file, 56, 57), edit("Another.swift", 56, 58)]
        XCTAssertEqual(changes().count, 2)
        XCTAssertEqual(changes().first?.editorID, subject.id)
        XCTAssertEqual(changes().first?.file, "/repo/Another.swift")
        XCTAssertFalse(FinishSummary.line(result).contains("✓"))
        result.commands += [CommandRun(command: "swift test", at: 59)]
        XCTAssertFalse(FinishSummary.line(result).contains("✓"))
        try fileList()
        try reruns()
        try commandEvidence()
    }

    func fileList() throws {
        let files = [edit("Route.swift", 10, 11), edit("Cache.swift", 12, 13)]
        let changes = [edit("Cache.swift", 53, 55), edit("Route.swift", 56, 57)]
        let result = LaterEdit.evaluate(readings: [
            subject.id: WorkReading(agent: subject, detail: AgentDetail(files: files, commands: [passed]), context: nil),
            peer.id: WorkReading(agent: peer, detail: AgentDetail(files: changes), context: nil)
        ], now: 60)
        XCTAssertEqual(result.map(\.file), ["/repo/Route.swift", "/repo/Cache.swift"], "All files should appear newest first")
        XCTAssertEqual(Set(result.map(\.id)).count, 2)
    }

    func reruns() throws {
        let route = "Route.swift", cache = "Cache.swift"
        let checker = Agent(id: "c", vendor: .codex, title: "Tests", state: .working, project: "Maps", cwd: "/repo")
        let original = CommandRun(command: "swift test --filter Routes", ok: true, at: 20, finishedAt: 50, executionDirectory: "/repo")
        let source = AgentDetail(files: [edit(route, 10, 11), edit(cache, 12, 13)], commands: [original])
        let changed = AgentDetail(files: [edit(route, 53, 55), edit(cache, 56, 58)])
        let next = CommandRun(command: original.command, ok: true, at: 56, finishedAt: 60, executionDirectory: "/repo")
        let retry = CommandRun(command: original.command, ok: true, at: 61, finishedAt: 62, executionDirectory: "/repo")
        func changes(_ commands: [CommandRun], writes: AgentDetail = changed, withChecker: Bool = true,
                     other: AgentDetail = AgentDetail()) -> [LaterEdit] {
            var detail = writes
            detail.commands = other.commands
            var readings = [subject.id: WorkReading(agent: subject, detail: source, context: nil),
                            peer.id: WorkReading(agent: peer, detail: detail, context: nil)]
            if withChecker {
                readings[checker.id] = WorkReading(agent: checker, detail: AgentDetail(commands: commands), context: nil)
            }
            return LaterEdit.evaluate(readings: readings, now: 70)
        }
        let list = changes([next])
        XCTAssertEqual(list.map(\.file), ["/repo/Cache.swift", "/repo/Route.swift"])
        XCTAssertNil(list.first?.rerun, "The test started before this edit was confirmed")
        let routeEdit = try XCTUnwrap(list.last)
        XCTAssertEqual(routeEdit.rerun?.agentID, checker.id)
        XCTAssertEqual(routeEdit.rerun?.command(in: AgentDetail(commands: [next, retry])), next)
        XCTAssertNil(routeEdit.rerun?.command(in: AgentDetail(commands: [next, next])))
        XCTAssertNil(routeEdit.recheckPrompt(in: source, cwd: subject.cwd))
        let current = AgentDetail(commands: [next, retry])
        let coverage = try XCTUnwrap(routeEdit.coveragePrompt(in: current, cwd: checker.cwd))
        XCTAssertTrue(coverage.contains("Route.swift"))
        XCTAssertFalse(coverage.contains(original.command) || coverage.contains("/repo"))
        XCTAssertNil(routeEdit.coveragePrompt(in: source, cwd: checker.cwd))
        XCTAssertNil(routeEdit.coveragePrompt(in: current, cwd: "/different"))
        XCTAssertTrue(changes([next], withChecker: false).allSatisfy { $0.rerun == nil })
        let restored = try XCTUnwrap(changes([next], withChecker: false).last)
        XCTAssertTrue(restored.recheckPrompt(in: source, cwd: subject.cwd) != nil)
        let retried = changes([next, retry])
        XCTAssertEqual(retried.compactMap(\.rerun?.finishedAt), [62, 62])
        let refreshed = try XCTUnwrap(retried.last)
        let parallel = CommandRun(command: "swift test --filter Cache", ok: true, at: 61, finishedAt: 62,
                                  executionDirectory: "/repo")
        let parallelOriginal = CommandRun(command: parallel.command, ok: true, at: 20, finishedAt: 50,
                                          executionDirectory: "/repo")
        XCTAssertEqual(refreshed.command(in: AgentDetail(commands: [original, parallelOriginal])), original)
        let simultaneous = AgentDetail(commands: [retry, parallel])
        XCTAssertEqual(refreshed.rerun?.command(in: simultaneous), retry)
        XCTAssertTrue(refreshed.coveragePrompt(in: simultaneous, cwd: checker.cwd) != nil)
        XCTAssertNil(refreshed.rerun?.command(in: AgentDetail(commands: [retry, parallel, retry])))

        let laterFailure = CommandRun(command: retry.command, ok: false, at: 65, finishedAt: 66,
                                      executionDirectory: "/repo")
        let failedRetry = AgentDetail(commands: [retry, laterFailure])
        XCTAssertTrue(refreshed.isRerunSuperseded(in: failedRetry, cwd: checker.cwd))
        XCTAssertNil(refreshed.coveragePrompt(in: failedRetry, cwd: checker.cwd))
        let followupEdit = AgentDetail(files: [edit(route, 63, 64)], commands: [retry])
        XCTAssertTrue(refreshed.isRerunSuperseded(in: followupEdit, cwd: checker.cwd))
        XCTAssertNil(refreshed.coveragePrompt(in: followupEdit, cwd: checker.cwd))
        var siblingFailure = laterFailure
        siblingFailure.executionDirectory = "/alt"
        let unrelated = AgentDetail(files: [edit(route, 63, nil), edit(cache, 63, 64)],
                                    commands: [retry, siblingFailure])
        XCTAssertFalse(refreshed.isRerunSuperseded(in: unrelated, cwd: checker.cwd))
        XCTAssertTrue(refreshed.coveragePrompt(in: unrelated, cwd: checker.cwd) != nil)

        for uncertain in [
            CommandRun(command: original.command, ok: true, at: 55, finishedAt: 60, executionDirectory: "/repo"),
            CommandRun(command: "swift test --filter Cache", ok: true, at: 61, finishedAt: 62, executionDirectory: "/repo"),
            CommandRun(command: original.command, ok: true, at: 61, finishedAt: 62, executionDirectory: "/alt"),
            CommandRun(command: original.command, ok: true, at: 61, finishedAt: 62, executionDirectory: "repo"),
            CommandRun(command: original.command, ok: true, at: 61, finishedAt: 62),
            CommandRun(command: original.command, ok: true, at: 61, finishedAt: 62, executionDirectory: "/repo", hasConfirmedStart: false)
        ] {
            XCTAssertTrue(changes([uncertain]).allSatisfy { $0.rerun == nil }, "Unproven repeat: \(uncertain)")
        }
        XCTAssertTrue(changes([retry, retry]).allSatisfy { $0.rerun == nil }, "Two indistinguishable runs")

        let failure = CommandRun(command: original.command, ok: false, at: 64, finishedAt: 65, executionDirectory: "/repo")
        XCTAssertTrue(changes([retry, failure]).allSatisfy { $0.rerun == nil }, "A later failure supersedes the repeat")
        XCTAssertTrue(changes([retry], other: AgentDetail(commands: [failure])).allSatisfy { $0.rerun == nil },
                      "A later failure from a different visible agent supersedes the repeat")
        let newest = AgentDetail(files: changed.files + [edit(route, 59, 63)])
        XCTAssertNil(changes([retry], writes: newest).first?.rerun, "A second write requires a fresh rerun")
        XCTAssertEqual(changes([retry], writes: newest).last?.rerun?.finishedAt, 62)
    }

    func commandEvidence() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        func read(_ records: [Rec], vendor: Vendor) throws -> [CommandRun] {
            var data = Data()
            for record in records {
                data.append(try JSONSerialization.data(withJSONObject: record))
                data.append(10)
            }
            try data.write(to: url)
            return try XCTUnwrap(DetailReader.activity(path: url.path, vendor: vendor, cwd: "/session")).commands
        }
        let start = "2026-12-01T10:00:00Z", end = "2026-12-01T10:00:05Z"
        let call: Rec = ["type": "response_item", "timestamp": start, "payload": ["type": "function_call",
            "name": "exec_command", "call_id": "cli", "arguments": #"{"cmd":"swift test","workdir":"/other"}"#]]
        let result: Rec = ["type": "event_msg", "timestamp": end, "payload": ["type": "exec_command_end",
            "call_id": "cli", "exit_code": 0]]
        let cli = try XCTUnwrap(read([call, result], vendor: .codex).first)
        XCTAssertEqual(cli.executionDirectory, "/other", "The tool's explicit override is the command directory")
        XCTAssertTrue(cli.hasConfirmedStart)

        let item: Rec = ["type": "CommandExecution", "id": "desktop", "status": "completed",
                         "command": ["/bin/zsh", "-lc", "swift test"], "cwd": "/repo", "exit_code": 0]
        let unmeasured: Rec = ["type": "event_msg", "timestamp": end, "payload": ["type": "item_completed", "item": item]]
        let desktop = try XCTUnwrap(read([unmeasured], vendor: .codex).first)
        XCTAssertEqual(desktop.executionDirectory, "/repo")
        XCTAssertFalse(desktop.hasConfirmedStart)
        var noDirectory = item
        noDirectory.removeValue(forKey: "cwd")
        let unknown: Rec = ["type": "event_msg", "timestamp": end, "payload": ["type": "item_completed", "item": noDirectory]]
        XCTAssertNil(try read([unknown], vendor: .codex).first?.testIdentity, "A session's cwd alone cannot attest a native launch")

        let bash: Rec = ["type": "assistant", "timestamp": start, "cwd": "/recorded", "message": ["content": [
            ["type": "tool_use", "name": "Bash", "id": "a", "input": ["command": "swift test"]],
            ["type": "tool_use", "name": "Bash", "id": "b", "input": ["command": "swift test " + String(repeating: "a", count: 4000)]]]]]
        let bashRuns = try read([bash], vendor: .claude)
        XCTAssertEqual(bashRuns.first?.executionDirectory, "/recorded")
        XCTAssertNil(bashRuns.last?.testIdentity, "A truncated display command cannot attest a match")
    }
}
