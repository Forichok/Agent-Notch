import Foundation

struct DesktopActivityChecks {
    private let stamp = "2026-12-28T15:00:00Z"
    private func completed(_ item: Rec) -> Rec {
        ["type": "event_msg", "timestamp": stamp, "payload": ["type": "item_completed", "item": item]]
    }
    private func command(_ id: String, _ text: String, code: Int, process: String? = nil, output: String = "") -> Rec {
        var item: Rec = ["id": id, "type": "CommandExecution", "command": ["/bin/zsh", "-lc", text],
                         "status": code == 0 ? "completed" : "failed", "exit_code": code, "aggregated_output": output]
        item["process_id"] = process
        return completed(item)
    }
    private func call(_ id: String, _ code: String) -> Rec {
        ["type": "response_item", "timestamp": stamp, "payload": [
            "type": "custom_tool_call", "name": "exec", "call_id": id, "input": code]]
    }
    private func output(_ id: String, _ value: String) -> Rec {
        ["type": "response_item", "payload": [
            "type": "custom_tool_call_output", "call_id": id, "output": [["type": "text", "text": value]]]]
    }

    private func at(_ seconds: Int, _ row: Rec, turn: String? = nil, start: Int? = nil) -> Rec {
        var r = row
        r["timestamp"] = String(format: "2026-12-28T15:00:%02dZ", seconds)
        var p = r["payload"] as! Rec
        p["turn_id"] = turn
        if let start {
            let ms = Int(LogText.time(stamp)! * 1000)
            p["started_at_ms"] = ms + start * 1000
            p["completed_at_ms"] = ms + seconds * 1000
        }
        r["payload"] = p
        return r
    }

    private func edit(_ id: String) -> Rec {
        completed(["type": "FileChange", "status": "completed", "id": id,
                   "changes": ["/repo/A": ["type": "add", "content": "first\n"]]])
    }

    func previousTurn() throws {
        let start: Rec = ["type": "event_msg", "payload": ["type": "task_started"]]
        let clock = LogText.time(stamp)!
        for marker in [start, ["type": "turn_context", "payload": Rec()]] {
            try DetailChecks().fixture([
                at(0, start, turn: "old"),
                at(10, marker, turn: "new"),
                at(12, command("current", "swift test", code: 1), turn: "new"),
                at(13, command("late", "swift test", code: 0), turn: "old"),
                at(14, edit("unrelated"), turn: "old")
            ]) { path in
                let agent = Agent(id: "s", vendor: .codex, title: "s", state: .done, project: "A", logPath: path)
                let finish = Workday.Finish(agent: agent, completion: Workday.Completion(
                    agentID: agent.id, project: agent.project, since: Date(timeIntervalSince1970: clock + 11),
                    at: Date(timeIntervalSince1970: clock + 15)))
                for snapshot in [DetailReader.activity(for: finish), DetailReader.read(path: path, vendor: .codex)] {
                    let d = try XCTUnwrap(snapshot)
                    XCTAssertEqual(d.commands.map(\.ok), [false])
                    XCTAssertEqual(d.files, [])
                    XCTAssertTrue(FinishSummary.line(d).contains("✗"))
                }
            }
        }
        let run = #"text(await tools.exec_command({cmd:"swift test"}))"#
        try DetailChecks().fixture([
            at(0, start, turn: "old"), at(1, call("first", run)), at(2, output("first", "")),
            at(4, start, turn: "new"), at(5, call("retry", run)),
            at(6, command("native", "swift test", code: 1), turn: "new"), at(7, output("retry", ""))
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.commands.map(\.ok), [nil, false], "An old unresolved call suppressed a later result")
        }
    }

    func backgroundRetry() throws {
        let test = #"const r = await tools.exec_command({cmd:"swift test", yield_time_ms:250})"#
        let rows: [Rec] = [
            at(1, call("a", test)), at(2, output("a", "")),
            at(3, call("b", test)), at(4, command("later", "swift test", code: 0, process: "124")),
            at(5, output("b", #"{"session_id":234}"#)), at(6, edit("file"))
        ]
        for nativeTimes in [false, true] {
            var log = rows
            if nativeTimes { log[3] = at(4, log[3], start: 1) }
            try DetailChecks().fixture(log) { path in
                let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
                XCTAssertEqual(d.commands.count, 2)
                XCTAssertNil(d.commands.last?.ok)
                XCTAssertFalse(FinishSummary.line(d).contains("✓"))
                XCTAssertNil(WorkReading(agent: Agent(id: "s", vendor: .codex, title: "s", state: .done,
                    project: "A"), detail: d, context: nil).passedTest)
                if nativeTimes { XCTAssertEqual(d.commands.first?.ok, true) }
            }
            log.append(at(8, command("actual", "swift test", code: 1, process: "234")))
            try DetailChecks().fixture(log) { path in
                let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
                XCTAssertEqual(d.commands.count, 2)
                XCTAssertEqual(d.commands.last?.ok, false)
                XCTAssertTrue(FinishSummary.line(d).contains("✗"))
            }
        }
    }

    func nativeOperationsOnly() throws {
        let code = #"""
        let r = await tools.exec_command({cmd:"swift build"})
        if (!r.exit_code) {
            await tools.apply_patch("*** Begin Patch\n*** Add File: A\n+first\n*** End Patch")
            await tools.exec_command({cmd:"git commit -m ready"})
        }
        """#
        let unused = #"const check = async () => await tools.exec_command({cmd:"swift test"});"#
        try DetailChecks().fixture([
            call("a", code), command("native-a", "swift build", code: 1), output("a", #"{"exit_code":1}"#),
            call("b", unused + " await actualBuild()"), command("native-b", "make", code: 0), output("b", "OK")
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.commands.map(\.command), ["swift build", "make"])
            XCTAssertEqual(d.commands.map(\.ok), [false, true])
            XCTAssertEqual(d.files, [])
            XCTAssertFalse(FinishSummary.madeCommit(d, since: nil))
        }
    }

    func dynamicCommands() throws {
        let code = #"const command = "swift test"; text(await tools.exec_command({cmd: command}))"#
        let rows: [Rec] = [
            at(1, call("first", code)), at(2, command("old", "swift test", code: 0), start: 1),
            at(3, output("first", #"{"exit_code":0}"#)),
            at(4, call("second", code)), at(5, output("second", #"{"session_id":345}"#))
        ]
        try DetailChecks().fixture(rows) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.commands.map(\.ok), [true], "The log must preserve the earlier result")
            XCTAssertTrue(!FinishSummary.line(d).contains("✓"), "The next run has not reported its command yet")
        }
        try DetailChecks().fixture(rows + [
            at(7, command("new", "swift test", code: 1, process: "345"), start: 4),
            at(9, command("slow", "swift test", code: 0, process: "346"), start: 3)
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.commands.map(\.ok), [true, false, true])
            XCTAssertTrue(FinishSummary.line(d).contains("✗"), "A slower earlier test masked a failed retry")
            XCTAssertNil(WorkReading(agent: Agent(id: "s", vendor: .codex, title: "s", state: .done,
                project: "A"), detail: d, context: nil).passedTest)
        }
    }

    func mixedCellProcesses() throws {
        let pair = #"const r = await tools.exec_command({cmd:"swift test --filter Routes"}); if (!r.exit_code) text(await tools.exec_command({cmd:"swift test",yield_time_ms:250}))"#
        let dynamic = #"const cmd = "swift test"; const a = await tools.exec_command({cmd,yield_time_ms:250}); store("last",a)"#
        let literal = #"text(await tools.exec_command({cmd:"swift test"}))"#
        let session = #"{"session_id":234}"#
        let agent = Agent(id: "s", vendor: .codex, title: "s", state: .done, project: "A", cwd: "/repo")
        for rows in [
            [at(1, call("a", pair)), at(3, command("test1", "swift test --filter Routes", code: 0, process: "124"), start: 2),
             at(4, output("a", session))],
            [at(1, call("a", dynamic)), at(2, output("a", "")), at(3, call("b", literal)),
             at(4, command("test1", "swift test", code: 0, process: "124")), at(5, output("b", session))]
        ] {
            try DetailChecks().fixture(rows + [at(6, edit("change"))]) { path in
                let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
                XCTAssertNil(d.latestTest()?.ok, "A session ID for an unfinished process was lost")
                XCTAssertNil(WorkReading(agent: agent, detail: d, context: nil).passedTest)
                XCTAssertFalse(FinishSummary.line(d).contains("✓"))
            }
            for exit in [1, 0] {
                try DetailChecks().fixture(rows + [at(8, command("test2", "swift test", code: exit, process: "234"))]) { path in
                    let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
                    XCTAssertEqual(d.commands.map(\.ok), [true, exit == 0])
                    XCTAssertEqual(d.latestTest()?.ok, exit == 0)
                    XCTAssertTrue(FinishSummary.line(d).contains(exit == 0 ? "✓" : "✗"))
                }
            }
        }
    }

    func concurrentEdit() throws {
        let code = #"await Promise.all([tools.exec_command({cmd:"swift test"}),tools.apply_patch("*** Begin Patch\n*** Add File: A\n+one\n*** End Patch")])"#
        for start in [nil, 1, 3] {
            try DetailChecks().fixture([
                ["type": "session_meta", "payload": ["id": "test", "cwd": "/repo"]],
                at(1, call("pair", code)), at(2, command("test", "swift test", code: 0)),
                at(4, edit("new"), start: start), at(5, output("pair", "OK"))
            ]) { path in
                let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
                let file = try XCTUnwrap(d.files.first)
                XCTAssertEqual(file.at, LogText.time(stamp)! + Double(start ?? 1))
                XCTAssertEqual(file.confirmedAt, LogText.time(stamp)! + 4)
                XCTAssertEqual(d.commands.first?.hasLaterEdit(in: d.files), start == 3)
            }
        }
    }

    func nestedCommands() throws {
        let failed = command("exec-2", "swift test", code: 1, output: "Tests failed\ntrace")
        try DetailChecks().fixture([
            call("outer", "await runChecks()"),
            command("exec-1", "swift build", code: 0), failed, failed,
            output("outer", #"{"exit_code":1,"output":"wrapper failed"}"#),
            command("retry", "swift test", code: 1, output: "Tests failed"),
            command("commit", "git commit -m ready", code: 0, output: "[dev d3caffe] ready\n"),
            completed(["id": "argv", "type": "CommandExecution", "status": "declined",
                       "command": ["cat", "a file", "$(echo x)"]]),
            completed(["id": "empty", "type": "CommandExecution", "command": [], "status": "completed"])
        ]) { path in
            for snapshot in [DetailReader.read(path: path, vendor: .codex), DetailReader.activity(path: path, vendor: .codex)] {
                let d = try XCTUnwrap(snapshot)
                XCTAssertEqual(d.commands.map(\.command),
                               ["swift build", "swift test", "swift test", "git commit -m ready", "cat 'a file' '$(echo x)'"])
                XCTAssertEqual(d.commands.map(\.ok), [true, false, false, true, false])
                XCTAssertEqual(d.commands.first?.at, LogText.time(stamp))
                XCTAssertEqual(d.commands.compactMap(\.commit), ["d3caffe"])
                XCTAssertEqual(d.errors, [DetailError(text: "Tests failed", count: 2)])
            }
        }
    }

    func mergedOutcomes() throws {
        try DetailChecks().fixture([
            call("a", #"await tools.exec_command({cmd:"swift test"})"#),
            command("exec-a", "swift test", code: 1, output: "Fail A"),
            output("a", #"{"exit_code":0,"output":"succeeded in forwarding"}"#),
            call("b", #"await tools.exec_command({cmd:"swift test"})"#),
            output("b", #"{"session_id":124}"#),
            command("exec-b", "swift test", code: 0, process: "124"),
            command("exec-c", "swift test", code: 0),
            ["type": "response_item", "payload": ["type": "function_call", "call_id": "d", "name": "exec_command",
                                                   "arguments": #"{"cmd":"make check"}"#]],
            command("d", "make check", code: 1, output: "Fail D"),
            ["type": "event_msg", "payload": ["type": "exec_command_end", "call_id": "d", "exit_code": 1, "output": "Fail D"]],
            call("legacy", #"await tools.exec_command({cmd:"ls"})"#),
            output("legacy", #"{"exit_code":0}"#)
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.commands.map(\.command), ["swift test", "swift test", "swift test", "make check", "ls"])
            XCTAssertEqual(d.commands.map(\.ok), [false, true, true, false, true])
            XCTAssertEqual(d.errors, [DetailError(text: "Fail A", count: 1), DetailError(text: "Fail D", count: 1)])
        }
        try DetailChecks().fixture([
            call("a", #"await tools.exec_command({cmd:"swift test"})"#),
            output("a", #"{"session_id":124}"#),
            call("b", #"await tools.exec_command({cmd:"make test"})"#),
            command("exec-a", "swift test", code: 0, process: "124"),
            output("b", #"{"exit_code":1,"output":"Failed to build"}"#)
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.commands.map(\.ok), [true, false], "A late execution swallowed an unrelated wrapper result")
        }
    }

    func quotedToolNames() throws {
        let code = #"""
        let fixture = String.raw`await tools.exec_command({cmd:"swift test"})
        tools.apply_patch("*** Begin Patch\n*** Update File: Fake.swift\n+sample\n*** End Patch")`
        let example = 'tools.exec_command({cmd:"echo example"})'
        let sample = "tools.exec_command({cmd:\"echo example\"})"
        // tools.shell({command:"ls"})
        /* This spans two lines.
           tools.exec_command({cmd:"skipped"}) */
        mytools.exec_command({cmd:"unrelated"})
        other.tools.exec_command({cmd:"not ours"})
        // кириллица & 🍏
        let run = await tools.exec_command({cmd:"swift build"})
        """#
        XCTAssertEqual(ToolText.codexCall(["type": "custom_tool_call", "name": "exec", "input": code]),
                       "shell · swift build")
        XCTAssertEqual(ToolText.codexCall(["type": "custom_tool_call", "name": "exec",
                                            "input": #"let demo = 'tools.exec_command({cmd:"ls"})'"#]), nil)
        try DetailChecks().fixture([call("a", code), output("a", #"{"exit_code":0}"#)]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.commands.map(\.command), ["swift build"])
            XCTAssertEqual(d.commands.map(\.ok), [true])
            XCTAssertEqual(d.files, [])
        }
    }

    func fileOutcomes() throws {
        let edit: Rec = ["type": "update", "unified_diff": "@@ -1 +1,2 @@\n-old\n+new\n+extra\n"]
        func change(_ id: String, _ status: String, _ path: String) -> Rec {
            completed(["id": id, "type": "FileChange", "status": status, "changes": [path: edit]])
        }
        try DetailChecks().fixture([
            ["type": "session_meta", "payload": ["id": "large", "cwd": "/repo", "instructions": String(repeating: " ", count: 100_000)]],
            ["type": "padding", "payload": ["note": String(repeating: "-", count: 8 << 20)]],
            call("patch", #"tools.apply_patch("*** Begin Patch\n*** Update File: A\n@@\n-old\n+new\n*** End Patch")"#),
            change("exec-A", "completed", "/repo/A"),
            output("patch", "OK")
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.files.map(\.path), ["A"], "Long metadata broke path matching for a relative edit")
            XCTAssertEqual(d.files.first?.added, 2)
            let small = try XCTUnwrap(DetailReader.activity(path: path, vendor: .codex, cwd: "/repo"))
            XCTAssertEqual(d.files, small.files)
        }
        try DetailChecks().fixture([
            ["type": "session_meta", "payload": ["id": "file", "cwd": "/repo"]],
            call("patch", #"tools.apply_patch("*** Begin Patch\n*** Update File: A\n@@\n-old\n+new\n*** End Patch")"#),
            change("exec-A", "completed", "/repo/A"), change("exec-A", "completed", "/repo/A"),
            output("patch", "OK"),
            change("exec-B", "completed", "/repo/A"),
            change("exec-C", "completed", "/repo/B"),
            call("bad", #"tools.apply_patch("*** Begin Patch\n*** Add File: C\n+text\n*** End Patch")"#),
            change("exec-bad", "failed", "/repo/C"), output("bad", "failed"),
            change("exec-aborted", "declined", "/repo/D")
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.files, [FileChange(path: "B", added: 2, removed: 1, at: LogText.time(stamp),
                                                confirmedAt: LogText.time(stamp)),
                                     FileChange(path: "A", added: 4, removed: 2, at: LogText.time(stamp),
                                                confirmedAt: LogText.time(stamp))])
        }
    }
}
