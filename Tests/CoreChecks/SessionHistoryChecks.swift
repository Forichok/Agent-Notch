import Foundation

struct SessionHistoryChecks {
    func transitions() {
        var feed = SessionHistory()
        var agent = Agent(id: "main", vendor: .codex, title: "Test", state: .working, project: "App")
        agent.lastAt = 25
        feed.observe([], now: 22)
        feed.observe([agent], now: 30)
        XCTAssertEqual(feed.entries.map(\.kind), [.working])
        XCTAssertTrue(feed.entries[0].initial)
        XCTAssertEqual(feed.entries[0].time, 25)
        XCTAssertFalse(feed.hasUnread)
        agent.activity = "Run"
        agent.lastAt = 35
        let old = feed
        feed.observe([agent], now: 36)
        XCTAssertEqual(old, feed)
        agent.state = .waiting
        feed.observe([agent], now: 37)
        agent.state = .working
        feed.observe([agent], now: 38)
        XCTAssertTrue(feed.hasUnread)
        feed.markRead()
        XCTAssertFalse(feed.hasUnread)
        agent.state = .done
        feed.observe([agent], now: 39)
        agent.interrupted = true
        feed.observe([agent], now: 40)
        XCTAssertEqual(feed.entries.map(\.kind), [.interrupted, .done, .resumed, .waiting, .working])
        XCTAssertEqual(feed.entries.first?.time, 40)
        XCTAssertTrue(feed.hasUnread)
    }

    func retention() {
        let a = Agent(id: "a", vendor: .glm, title: "A", state: .done, project: "App")
        var b = Agent(id: "b", vendor: .claude, title: "B", state: .error, project: "Site")
        var hiddenAtLaunch = SessionHistory()
        hiddenAtLaunch.observe([], now: 0)
        hiddenAtLaunch.observe([b], now: 1, synchronizing: true)
        XCTAssertFalse(hiddenAtLaunch.hasUnread)
        var resumed = b
        resumed.state = .working
        hiddenAtLaunch.observe([resumed], now: 2)
        XCTAssertTrue(hiddenAtLaunch.hasUnread)
        XCTAssertEqual(hiddenAtLaunch.entries.first?.initial, false)
        XCTAssertEqual(hiddenAtLaunch.entries.first?.kind, .resumed)

        var feed = SessionHistory()
        feed.observe([a], now: 1)
        feed.observe([a, b], now: 2)
        XCTAssertTrue(feed.hasUnread)
        XCTAssertEqual(feed.entries.first?.kind, .error)
        feed.observe([a], now: 3)
        XCTAssertFalse(feed.hasUnread)
        XCTAssertEqual(feed.entries.map(\.agentID), ["a"])
        feed.observe([a, b], now: 3, synchronizing: true)
        feed.observe([a, b], now: 4)
        XCTAssertFalse(feed.hasUnread)
        XCTAssertEqual(feed.entries.map(\.agentID), ["a"])
        for i in 1...100 {
            b.state = i.isMultiple(of: 2) ? .working : .done
            feed.observe([a, b], now: Double(i + 3))
        }
        XCTAssertEqual(feed.entries.count, 50)
        XCTAssertEqual(Set(feed.entries.map(\.id)).count, 50)
        feed.observe([], now: 104)
        XCTAssertTrue(feed.entries.isEmpty)
        XCTAssertFalse(feed.hasUnread)
    }
}
