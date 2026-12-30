import Foundation

struct DesktopTitleChecks {
    private let stamp = "2026-12-28T15:00:00Z"

    func liveTitle() throws {
        try withRollout { file, scanner, now in
            try write([
                meta(),
                event("task_started"),
                prompt("# AGENTS.md instructions for the sample project\n\nUse the local tools."),
                prompt("<environment_context>sample checkout</environment_context>"),
                prompt("Assistant output", role: "assistant")
            ], to: file)
            XCTAssertEqual(scanner.poll(now: now)?.first?.title, "master")

            try append([
                prompt("Repair the menu focus\nUse the keyboard to verify it."),
                prompt("Yes, proceed.")
            ], to: file)
            XCTAssertEqual(scanner.poll(now: now.addingTimeInterval(1))?.first?.title, "Repair the menu focus")
        }
    }

    func coldTitle() throws {
        try withRollout { file, scanner, now in
            try write([meta(), prompt("<system-reminder>internal text</system-reminder>")], to: file)
            let chunk = Data((String(repeating: " ", count: 4095) + "\n").utf8)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            for _ in 0..<24 { try handle.write(contentsOf: chunk) }
            try handle.write(contentsOf: lines([
                event("task_started"),
                prompt("Repair the menu focus"),
                event("task_complete")
            ]))
            for _ in 0..<550 { try handle.write(contentsOf: chunk) }
            let newer = "2026-12-28T15:00:02Z"
            try handle.write(contentsOf: lines([
                event("task_started", at: newer),
                prompt("Keep the existing shortcut", at: newer)
            ]))

            var bytes = 0
            scanner.didRead = { bytes += $0 }
            let agent = try XCTUnwrap(scanner.poll(now: now.addingTimeInterval(2))?.first)
            XCTAssertEqual(agent.title, "Repair the menu focus")
            XCTAssertEqual(agent.state, .working)
            XCTAssertEqual(agent.promptAt, LogText.time(newer))
            XCTAssertEqual(agent.lastAt, LogText.time(newer))
            XCTAssertTrue(bytes <= Int(LogScanner.tailBytes) + (320 << 10))

            bytes = 0
            let update = try lines([event("task_complete", at: newer)])
            try handle.write(contentsOf: update)
            let finished = try XCTUnwrap(scanner.poll(now: now.addingTimeInterval(3))?.first)
            XCTAssertEqual(finished.title, "Repair the menu focus")
            XCTAssertEqual(finished.state, .done)
            XCTAssertEqual(bytes, update.count)
        }
    }

    func commandActivity() {
        var log = SessionLog(id: "desktop", vendor: .codex)
        CodexLine.apply(event("task_started", at: "2026-12-28T15:00:01Z", turn: "first"), to: &log)
        CodexLine.apply(["type": "response_item", "payload": [
            "type": "custom_tool_call", "name": "exec",
            "input": #"const example = 'tools.exec_command({cmd:"echo example"})';"#
        ]], to: &log)
        XCTAssertNil(log.activity)

        CodexLine.apply(command("make old", at: stamp), to: &log)
        XCTAssertNil(log.activity)
        CodexLine.apply(command("make check", at: "2026-12-28T15:00:02Z", turn: "first"), to: &log)
        XCTAssertEqual(log.activity, "shell · make check")
        XCTAssertFalse(log.turnEnded)

        let ended = "2026-12-28T15:00:03Z"
        CodexLine.apply(event("task_complete", at: ended), to: &log)
        CodexLine.apply(command("make late", at: "2026-12-28T15:00:04Z"), to: &log)
        XCTAssertNil(log.activity)
        XCTAssertTrue(log.turnEnded)
        XCTAssertEqual(log.lastAt, LogText.time(ended))

        CodexLine.apply(event("task_started", at: "2026-12-28T15:00:05Z", turn: "second"), to: &log)
        CodexLine.apply(command("make late", at: "2026-12-28T15:00:06Z", turn: "first"), to: &log)
        XCTAssertNil(log.activity)
        XCTAssertEqual(log.lastAt, LogText.time("2026-12-28T15:00:05Z"))
    }

    func delayedResultOutsideTail() throws {
        try withRollout { file, scanner, now in
            try write([meta(), event("task_started", turn: "new")], to: file)
            var day = Workday(started: now)
            day.observe(try XCTUnwrap(scanner.poll(now: now)), at: now)
            try append([
                ["type": "padding", "content": String(repeating: "x", count: 2 << 20)],
                event("item_completed", at: "2026-12-28T15:00:02Z", turn: "new", item: [
                    "id": "recent", "type": "CommandExecution", "command": ["swift", "test"],
                    "status": "failed", "exit_code": 1]),
                command("swift test", at: "2026-12-28T15:00:03Z", turn: "old"),
                event("task_complete", at: "2026-12-28T15:00:04Z", turn: "new")
            ], to: file)
            day.observe(try XCTUnwrap(scanner.poll(now: now + 5)), at: now + 5)
            let finish = try XCTUnwrap(day.latest["desktop"])
            XCTAssertEqual(DetailReader.activity(for: finish)?.commands.map(\.ok), [false])
        }
    }

    private func meta() -> Rec {
        ["type": "session_meta", "timestamp": stamp, "payload": [
            "id": "desktop", "originator": "Codex Desktop", "source": "vscode", "git": ["branch": "master"]
        ]]
    }

    private func event(_ type: String, at: String? = nil, turn: String? = nil, item: Rec? = nil) -> Rec {
        var payload: Rec = ["type": type]
        payload["turn_id"] = turn
        payload["item"] = item
        return ["type": "event_msg", "timestamp": at ?? stamp, "payload": payload]
    }

    private func command(_ text: String, at: String, turn: String? = nil) -> Rec {
        event("item_completed", at: at, turn: turn, item: [
            "id": text, "type": "CommandExecution", "command": ["/bin/zsh", "-lc", text],
            "status": "completed", "exit_code": 0, "aggregated_output": "private output"
        ])
    }

    private func prompt(_ text: String, role: String = "user", at: String? = nil) -> Rec {
        ["type": "response_item", "timestamp": at ?? stamp, "payload": [
            "type": "message", "role": role, "content": [["type": "input_text", "text": text]]
        ]]
    }

    private func withRollout(_ check: (URL, LogScanner, Date) throws -> Void) throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let now = Date(timeIntervalSince1970: try XCTUnwrap(LogText.time(stamp)))
        let date = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let day = String(format: ".codex/sessions/%04d/%02d/%02d", date.year!, date.month!, date.day!)
        let dir = home.appendingPathComponent(day)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scanner = LogScanner(home: home, execRuns: { [] }, rolloutParents: { [:] })
        try check(dir.appendingPathComponent("rollout-desktop.jsonl"), scanner, now)
    }

    private func lines(_ records: [Rec]) throws -> Data {
        var result = Data()
        for record in records {
            result.append(try JSONSerialization.data(withJSONObject: record))
            result.append(10)
        }
        return result
    }

    private func write(_ records: [Rec], to file: URL) throws {
        try lines(records).write(to: file)
    }

    private func append(_ records: [Rec], to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: lines(records))
    }
}
