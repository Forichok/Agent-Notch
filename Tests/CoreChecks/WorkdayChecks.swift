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
        a.state = .working
        day.observe([a], at: now + 50)
        XCTAssertEqual(day.agents(at: now + 35).first?.project, "dock")
        XCTAssertEqual(day.agents(at: now + 51).first?.project, "new")
        day.remove { $0.project == "dock" }
        XCTAssertTrue(day.agents(at: now + 35).isEmpty)
        XCTAssertTrue(day.completions.isEmpty)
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
