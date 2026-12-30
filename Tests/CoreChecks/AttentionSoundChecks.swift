import Foundation

struct AttentionSoundChecks {
    func scope() {
        var policy = SessionSoundPolicy()
        var agent = Agent(id: "a", vendor: .codex, title: "a", state: .working, project: "p")
        agent.promptAt = 10
        policy.enable(for: agent, now: 20)
        XCTAssertEqual(policy.active, ["a"])
        XCTAssertTrue(policy.allows(.permissionRequested, for: "a"))
        XCTAssertTrue(policy.allows(.questionAsked, for: "a"))
        XCTAssertTrue(policy.allows(.planProposed, for: "a"))
        XCTAssertFalse(policy.allows(.agentFinished, for: "a"))
        XCTAssertFalse(policy.allows(.allowed, for: "a"))
        XCTAssertTrue(policy.allows(.agentFinished, for: "b"))

        agent.state = .waiting
        agent.promptAt = 19 // The scanner catches up with the current turn.
        policy.update([agent])
        XCTAssertEqual(policy.active, ["a"])
        agent.promptAt = 21
        policy.update([agent])
        XCTAssertTrue(policy.active.isEmpty)

        policy.enable(for: agent, now: 22)
        agent.interrupted = true
        policy.update([agent])
        XCTAssertTrue(policy.active.isEmpty)

        agent.interrupted = false
        policy.enable(for: agent, now: 22)
        agent.state = .done
        policy.update([agent])
        policy.enable(for: agent, now: 23)
        XCTAssertTrue(policy.active.isEmpty)

        agent.state = .working
        policy.enable(for: agent, now: 24)
        policy.disable(for: "a")
        XCTAssertTrue(policy.allows(.agentFinished, for: "a"))
        policy.enable(for: agent, now: 25)
        policy.update([])
        XCTAssertTrue(policy.active.isEmpty)
    }

    func reminders() {
        typealias Schedule = AttentionReminderSchedule
        var schedule = Schedule()
        let hook = Schedule.Candidate(id: .hook(11), requestedAt: 10, expiresAt: 110)
        let native = Schedule.Candidate(id: .waiting("a", promptAt: 1, ask: "read?"))
        XCTAssertEqual(schedule.update([hook, native], now: 10), [])
        XCTAssertEqual(schedule.update([hook, native], now: 69.99), [])
        XCTAssertEqual(schedule.update([hook, native], now: 70), [hook.id])
        XCTAssertEqual(schedule.update([hook, native], now: 71), [hook.id], "The island was busy, try the same ticket again")
        schedule.markSeen(hook.id)
        XCTAssertEqual(schedule.update([hook, native], now: 95), [])
        XCTAssertEqual(schedule.update([hook, native], now: 309.99), [])
        XCTAssertEqual(schedule.update([native], now: 310), [native.id])
        schedule.markSeen(native.id)
        XCTAssertEqual(schedule.update([native], now: 311), [])

        var read = Schedule()
        _ = read.update([hook, native], now: 10)
        read.markSeen(hook.id)
        read.markSeen(native.id)
        XCTAssertEqual(read.update([hook, native], now: 75), [])
        XCTAssertEqual(read.update([native], now: 500), [])
        XCTAssertEqual(read.update([], now: 501), []) // The old wait ended.
        XCTAssertEqual(read.update([native], now: 502), [])
        XCTAssertEqual(read.update([native], now: 802), [native.id])

        var stale = Schedule()
        XCTAssertEqual(stale.update([hook], now: 110), [])
        var hiddenSchedule = Schedule()
        XCTAssertEqual(hiddenSchedule.update([hook], now: 10), [])
        let hidden = Schedule.Candidate(id: hook.id, requestedAt: 10, expiresAt: 110, eligible: false)
        XCTAssertEqual(hiddenSchedule.update([hidden], now: 50, deliver: false), [])
        XCTAssertEqual(hiddenSchedule.update([hook], now: 75), [])
        let replacement = Schedule.Candidate(id: .hook(12), requestedAt: 70, expiresAt: 170)
        XCTAssertEqual(hiddenSchedule.update([replacement], now: 130, deliver: false), [])
        XCTAssertEqual(hiddenSchedule.update([replacement], now: 131), [replacement.id])

        var handled = Schedule()
        _ = handled.update([hook], now: 10)
        XCTAssertEqual(handled.update([], now: 70), [])
    }

    func attribution() {
        var watcher = SoundAgentWatcher()
        var a = Agent(id: "a", vendor: .claude, title: "a", state: .working, project: "p")
        var b = Agent(id: "b", vendor: .codex, title: "b", state: .working, project: "p")
        XCTAssertEqual(watcher.updateAttributed([a, b]), [])
        a.state = .waiting
        b.state = .done
        XCTAssertEqual(watcher.updateAttributed([a, b]), [
            AgentSound(agent: a, event: .permissionRequested),
            AgentSound(agent: b, event: .agentFinished)
        ])
    }
}
