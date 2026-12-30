import Foundation
import NotchCore

@MainActor
func checkDeskFinishes() async throws {
    guard let scratch = ScratchDefaults("desk-finishes") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.apply(.everything)
    settings.sounds = false
    settings.workAlerts = false
    let store = Store(settings: settings)
    let desk = store.desk
    desk.start(store)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }

    let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
    let log = folder.appendingPathComponent("finish.jsonl")
    var agent = Agent(id: "reused", vendor: .claude, title: "Offline maps", state: .working, project: "Atlas", logPath: log.path)

    func command(_ second: Double, failed: Bool) throws -> Data {
        let row: [String: Any] = ["type": "assistant", "timestamp": (start + second).ISO8601Format(),
                                  "message": ["content": [["type": "tool_use", "name": "Bash", "id": "test-\(second)",
                                                           "input": ["command": "swift test"]]]]]
        let result: [String: Any] = ["type": "user", "message": ["content": [
            ["type": "tool_result", "tool_use_id": "test-\(second)", "is_error": failed, "content": "fixture"]]]]
        return try JSONSerialization.data(withJSONObject: row) + Data([10]) + JSONSerialization.data(withJSONObject: result) + Data([10])
    }
    func observe(_ time: Double, state: AgentState) {
        agent.state = state
        agent.lastAt = (start + time).timeIntervalSince1970
        store.useFixture([agent])
        desk.sync(store.deskProjects, settings: settings, now: start + time)
    }
    func expect(_ success: Bool, _ message: String) throws {
        if !success { throw NSError(domain: "DeskFinishes", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
    func summary(historical: Bool = false) async throws -> String? {
        for _ in 0..<120 {
            if let target = historical ? desk.day.finished.first : agent,
               let result = desk.summary(for: target, historical: historical) { return result }
            try await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    try command(2, failed: true).write(to: log)
    observe(0, state: .working)
    observe(4, state: .done)
    let failed = FinishSummary.line(AgentDetail(commands: [CommandRun(command: "swift test", ok: false)]))
    try expect(try await summary() == failed, "Missing failed test in the first result")

    observe(8, state: .working)
    var watcher = FinishWatcher()
    _ = watcher.update([agent], now: (start + 8).timeIntervalSince1970)
    try expect(desk.day.finished.first?.state == .done, "Continuing a session erased its last result")
    try expect(desk.summary(for: agent) == nil, "A new run inherited the last run's failed tests")
    try expect(try await summary(historical: true) == failed, "My Day lost the last test result")
    let first = try command(2, failed: true)
    try (first + command(10, failed: false) + command(18, failed: true)).write(to: log)
    observe(12, state: .done)
    try expect(desk.summary(for: agent) == nil, "The second result showed the previous run while loading")
    let passed = FinishSummary.line(AgentDetail(commands: [CommandRun(command: "swift test", ok: true)]))
    try expect(try await summary() == passed, "A completed run included a command logged after it ended")
    let toast = watcher.update([agent], now: (start + 12).timeIntervalSince1970).first.map(FinishNotice.read)
    try expect(toast?.line == passed, "A later test changed an earlier completion notice")

    observe(16, state: .working)
    observe(20, state: .done)
    observe(22, state: .working)
    try expect(try await summary(historical: true) == failed, "My Day kept the wrong summary after a fast resume")
    try expect(desk.day.latest[agent.id]?.completion.at == start + 20, "My Day replaced the finish time with the resume time")
    try expect(desk.summary(for: agent) == nil, "A late read replaced the current run's state")
    try expect(desk.day.completions.count == 3, "Resuming a session rewrote the day total")

    func use(_ second: Double, _ name: String, _ input: Rec) throws -> Data {
        let row: Rec = ["type": "assistant", "timestamp": (start + second).ISO8601Format(),
                        "message": ["content": [["type": "tool_use", "name": name, "id": "tool-\(second)", "input": input]]]]
        return try JSONSerialization.data(withJSONObject: row) + Data([10])
    }
    let change: Rec = ["file_path": "Atlas.swift", "content": "first"]
    let futurePlan: Rec = ["todos": [["content": "Future task", "status": "pending"]]]
    try (use(12, "TodoWrite", futurePlan) + use(23, "Write", change) + use(31, "Write", change)).write(to: log)
    observe(25, state: .done)
    let fileResult = FinishSummary.line(AgentDetail(files: [FileChange(path: "Atlas.swift", added: 1, removed: 0)]))
    try expect(try await summary() == fileResult, "An old plan or a later edit to the same file changed the result")
    observe(29, state: .working)
    try (use(31, "Write", change) + use(36, "TodoWrite", futurePlan)).write(to: log)
    observe(33, state: .done)
    try expect(try await summary() == fileResult, "A newer plan appeared in an earlier result")
    settings.workAlerts = true
    observe(34, state: .done)
    try expect(desk.summary(for: agent) == fileResult, "Turning on alerts erased a completed result")
}
