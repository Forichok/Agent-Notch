import Foundation

struct WorkdayChecks {
    let now = Date(timeIntervalSince1970: 1797876000)
    private func agent(_ id: String, _ state: AgentState = .working) -> Agent {
        var a = Agent(id: id, vendor: .codex, title: id, state: state, project: "dock",
                      startedAt: now.timeIntervalSince1970 - 1200, cwd: "/tmp/dock")
        a.lastAt = now.timeIntervalSince1970 - 20
        return a
    }

    func replay() {
        var day = Workday(started: now)
        var a = agent("a"), kid = agent("helper")
        kid.parentId = a.id
        day.observe([a, kid, agent("old", .done)], at: now)
        XCTAssertEqual(day.peak, 2)
        XCTAssertEqual(day.completions.count, 0)
        a.state = .waiting
        kid.state = .done
        day.observe([a, kid], at: now + 60)
        a.state = .working
        day.observe([a], at: now + 75)
        a.state = .done
        day.observe([a], at: now + 120)
        day.observe([], at: now + 125)
        XCTAssertEqual(day.completions.map(\.agentID), ["a"])
        XCTAssertEqual(day.changes(since: now + 10).map(\.id), ["a"])
        XCTAssertTrue(day.changes(since: now + 121).isEmpty)
        XCTAssertEqual(day.agents(at: now + 61).first { $0.id == "a" }?.state, .waiting)
        XCTAssertTrue(day.agents(at: now + 126).isEmpty)
        XCTAssertEqual(day.peak, 2)
        day.remove { $0.project == "dock" }
        XCTAssertEqual(day.peak, 0)
        XCTAssertTrue(day.agents(at: now).isEmpty)
        XCTAssertTrue(day.completions.isEmpty)
    }

    func interruptions() {
        var day = Workday(started: now)
        var a = agent("main")
        day.observe([a], at: now)
        a.state = .done
        a.interrupted = true
        day.observe([a], at: now + 60)
        XCTAssertTrue(day.completions.isEmpty)
        a.interrupted = false
        a.state = .working
        day.observe([a], at: now + 92, synchronizing: true)
        XCTAssertTrue(day.changes(since: now + 65).isEmpty)
        a.state = .done
        day.observe([a], at: now + 95)
        day.observe([a], at: now + 98)
        XCTAssertEqual(day.completions.count, 1)
        XCTAssertEqual(day.completions.first?.since, now + 92)
        day.observe([a], at: now + 86400)
        XCTAssertTrue(day.completions.isEmpty)
    }

    func projectMoves() {
        var day = Workday(started: now)
        var a = agent("moving")
        day.observe([a], at: now)
        a.state = .done
        day.observe([a], at: now + 30)
        a.project = "new"
        a.title = "second run"
        a.state = .working
        day.observe([a], at: now + 50)
        XCTAssertEqual(day.agents(at: now + 35).first?.project, "dock")
        XCTAssertEqual(day.agents(at: now + 51).first?.project, "new")
        XCTAssertEqual(day.finished.first?.project, "dock")
        XCTAssertEqual(day.finished.first?.title, "moving")
        XCTAssertEqual(day.finished.first?.state, .done)
        XCTAssertEqual(day.archive[a.id]?.state, .working)
        XCTAssertEqual(day.latest[a.id]?.completion.at, now + 30)
        day.remove { $0.project == "dock" }
        XCTAssertTrue(day.agents(at: now + 35).isEmpty)
        XCTAssertTrue(day.completions.isEmpty)
        XCTAssertTrue(day.finished.isEmpty)
        XCTAssertTrue(day.latest.isEmpty)
    }

    func testRuns() {
        for command in ["test -d .git", "test -f missing", "echo test", "cat scripts/test.sh", "grep pytest docs", "git switch test", "pytest || true",
                        "pytest --version", "pytest --collect-only", "cargo test --no-run", "swift test --list-tests",
                        "swift test list", "npm test -- --help"] {
            XCTAssertEqual(CommandRun(command: command, ok: true).isTest, false, command)
        }
        for command in ["./scripts/test.sh", "sh scripts/test.sh", "pytest -q", "npm test", "cd app && swift test", "make test", "python3 -m pytest"] {
            XCTAssertTrue(CommandRun(command: command, ok: true).isTest, command)
        }
    }

    func execFinishes() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent("exec.jsonl")
        try Data().write(to: file)
        let run = ExecRun(pid: 7, log: file.path, cwd: home.path, model: nil, effort: nil)
        let scanner = LogScanner(home: home, execRuns: { [run] }, rolloutParents: { [:] })
        var day = Workday(started: now)
        func append(_ records: [Rec], at date: Date) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            for record in records {
                try handle.write(contentsOf: JSONSerialization.data(withJSONObject: record) + Data([10]))
            }
            day.observe(try XCTUnwrap(scanner.poll(now: date)), at: date)
        }
        func test(_ code: Int) -> Rec {
            ["type": "item.completed", "item": ["type": "command_execution", "id": "test",
                                                  "command": "swift test", "exit_code": code, "status": "completed"]]
        }
        let start = ["type": "turn.started"], end = ["type": "turn.completed"]
        try append([["type": "thread.started", "thread_id": "stream"], start], at: now)
        try append([test(1), end], at: now + 1)
        let first = try XCTUnwrap(day.latest["stream"])
        try append([start, test(0)], at: now + 2)
        XCTAssertEqual(DetailReader.activity(for: first)?.commands.compactMap(\.ok), [false])
        try append([end], at: now + 3)
        let second = try XCTUnwrap(day.latest["stream"])
        XCTAssertEqual(DetailReader.activity(for: second)?.commands.compactMap(\.ok), [true])
        XCTAssertEqual(DetailReader.activity(for: first)?.commands.compactMap(\.ok), [false])
        var unanchored = first.agent
        unanchored.logBoundary = nil
        let unknown = Workday.Finish(agent: unanchored, completion: first.completion)
        XCTAssertNil(DetailReader.activity(for: unknown))
        let replacement = try Data(contentsOf: file)
        // Shell redirection truncates stdout in place. The inode and length may both survive.
        func overwrite(_ original: Data, replacing before: String, with after: String) throws {
            let updated = Data(String(decoding: original, as: UTF8.self)
                .replacingOccurrences(of: before, with: after).utf8)
            XCTAssertEqual(updated.count, original.count)
            XCTAssertTrue(updated != original)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: updated)
        }
        try overwrite(replacement, replacing: "stream", with: "second")
        XCTAssertNil(DetailReader.activity(for: first))
        try overwrite(replacement, replacing: #""exit_code":1"#, with: #""exit_code":0"#)
        XCTAssertNil(DetailReader.activity(for: first))
        try replacement.write(to: file, options: .atomic)
        XCTAssertNil(DetailReader.activity(for: first))

        // The stream header can lie outside the activity tail, even for a short final turn.
        let large = String(repeating: "x", count: 2 << 20)
        try append([["type": "item.completed", "text": large], start], at: now + 4)
        try append([test(1), end], at: now + 5)
        let last = try XCTUnwrap(day.latest["stream"])
        XCTAssertEqual(last.completion.at, now + 5)
        XCTAssertEqual(DetailReader.activity(for: last)?.commands.compactMap(\.ok), [false])
        try overwrite(Data(contentsOf: file), replacing: "stream", with: "second")
        XCTAssertNil(DetailReader.activity(for: last))
    }

    func readings() {
        var a = agent("a")
        var b = agent("b")
        let t = now.timeIntervalSince1970
        let changed = FileChange(path: "src/view.swift", added: 2, removed: 1, at: t - 10)
        let failed = CommandRun(command: "swift build", ok: false, at: t - 12)
        let detail = AgentDetail(files: [changed], commands: [failed, failed, failed])
        let first = WorkReading(agent: a, detail: detail, context: ContextUsage(usedTokens: 90, windowTokens: 100))
        let second = WorkReading(agent: b, detail: AgentDetail(files: [changed]), context: nil)
        let alerts = WorkSignal.evaluate(agents: [a,b], readings: [a.id:first,b.id:second], now: now)
        XCTAssertEqual(alerts.filter { $0.kind == .overlap }.count, 1)
        XCTAssertTrue(alerts.contains { $0.kind == .repeated })
        XCTAssertTrue(alerts.contains { $0.kind == .context })
        b.cwd = "/tmp/other"
        let different = WorkReading(agent: b, detail: AgentDetail(files: [changed]), context: nil)
        XCTAssertFalse(WorkSignal.evaluate(agents: [a,b], readings: ["a": first,"b":different], now: now).contains { $0.kind == .overlap })
        a.lastAt = t - 1100
        XCTAssertTrue(WorkSignal.evaluate(agents: [a], readings: [:], now: now).contains { $0.kind == .quiet })
        a.state = .done
        XCTAssertTrue(WorkSignal.evaluate(agents: [a], readings: ["a":first], now: now).isEmpty)
        var recovered = detail
        recovered.commands.append(CommandRun(command: "swift build", ok: true, at: t - 1))
        let safe = WorkReading(agent: b, detail: recovered, context: nil)
        XCTAssertFalse(WorkSignal.evaluate(agents: [b], readings: ["b":safe], now: now).contains { $0.kind == .repeated })
    }

    func limits() {
        var trend = WorkLimitTrend()
        func sample(_ percent: Double, _ dt: Double, reset: Double = 3600) -> VendorLimits {
            VendorLimits(vendor: .codex, windows: [LimitWindow(label: "5h", usedPercent: percent, resetsAt: now + reset)], updatedAt: now + dt)
        }
        XCTAssertTrue(trend.observe([sample(80,0)], at: now).isEmpty)
        XCTAssertEqual(trend.observe([sample(85,300)], at: now + 300).first?.minutes, 15)
        XCTAssertEqual(trend.observe([sample(85,300)], at: now + 600).first?.minutes, 10)
        XCTAssertTrue(trend.observe([sample(85,300)], at: now + 1200).isEmpty)
        XCTAssertTrue(trend.observe([sample(8,600,reset:7500)], at: now + 600).isEmpty)
        XCTAssertTrue(trend.observe([sample(90,610,reset:7500)], at: now + 610).isEmpty)
        XCTAssertTrue(trend.observe([sample(91,620,reset:7500)], at: now + 5000).isEmpty)
    }
}
