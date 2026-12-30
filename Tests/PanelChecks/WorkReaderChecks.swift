import Foundation
import NotchCore

@MainActor
func checkWorkReaderScale() async throws {
    guard let scratch = ScratchDefaults("work-reader") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.workAlerts = true
    settings.apply(.detailed)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let wallNow = Date()
    let midnight = Calendar.current.dateInterval(of: .day, for: wallNow)?.end ?? wallNow + 600
    let now = min(wallNow, midnight - 600)

    func agent(_ index: Int, edits: [String]) throws -> Agent {
        let id = String(format: "scan-%03d", index)
        let url = folder.appendingPathComponent(id + ".jsonl")
        let timestamp = (wallNow - 2).ISO8601Format()
        let rows = try edits.enumerated().map { offset, path in
            let record: [String: Any] = ["type": "assistant", "timestamp": timestamp,
                "message": ["content": [["type": "tool_use", "name": "Write", "id": "write-\(offset)",
                    "input": ["file_path": "/synthetic/\(path)", "content": "fixture"]]]]]
            return try JSONSerialization.data(withJSONObject: record) + Data([10])
        }
        try rows.reduce(into: Data(), { $0.append($1) }).write(to: url)
        var result = Agent(id: id, vendor: .claude, title: id, state: .working, project: "reader-fixture",
                           startedAt: (now - 60).timeIntervalSince1970, cwd: "/synthetic", logPath: url.path)
        result.lastAt = wallNow.timeIntervalSince1970
        return result
    }

    func expect(_ condition: Bool, _ label: String) throws {
        guard condition else {
            throw NSError(domain: "WorkReaderChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
        }
    }

    func hasOverlap(_ desk: WorkDesk, on file: String) -> Bool {
        desk.signals.contains { $0.kind == .overlap && $0.file == "/synthetic/\(file)" }
    }

    // Each simulated poll publishes once, after all batches have returned from
    // the utility actor. Bound the whole observation window below the first
    // real timer tick, so it can never rescue a missed synthetic poll.
    func waitForOverlap(_ desk: WorkDesk, on file: String, before limit: ContinuousClock.Instant) async throws -> Bool {
        let end = min(limit, ContinuousClock.now.advanced(by: .seconds(10)))
        while ContinuousClock.now < end {
            if hasOverlap(desk, on: file) { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    let busy = Store(settings: settings)
    var agents = try (0..<200).map { index in
        try agent(index, edits: [index == 0 || index == 199 ? "shared.swift" : "file-\(index).swift"])
    }
    busy.useFixture(agents)
    let deadline = ContinuousClock.now.advanced(by: .seconds(45))
    busy.desk.start(busy)
    var lastPoll = now
    for poll in 0..<8 {
        let marker = "poll" + String(repeating: "-", count: poll)
        _ = try agent(0, edits: ["shared.swift", marker])
        _ = try agent(1, edits: [marker])
        // A timer that fires late one minute can fire less than 60 seconds after that on the next.
        let delay = poll.isMultiple(of: 2) ? 0 : 7
        lastPoll = now + Double(60 * poll - delay)
        busy.desk.sync(busy.deskProjects, settings: settings, now: lastPoll)
        let delivered = try await waitForOverlap(busy.desk, on: marker, before: deadline)
        try expect(delivered, "Changed logs missed poll \(poll + 1)")
        if hasOverlap(busy.desk, on: "shared.swift") { break }
    }
    try expect(hasOverlap(busy.desk, on: "shared.swift"), "The last of 200 logs missed a ten-minute overlap")
    _ = try agent(198, edits: ["priority.swift"])
    _ = try agent(199, edits: ["shared.swift", "priority.swift"])
    busy.desk.sync(busy.deskProjects, settings: settings, now: lastPoll + 60)
    let updated = try await waitForOverlap(busy.desk, on: "priority.swift", before: deadline)
    try expect(updated, "Changed logs at the end of the last sweep missed the next poll")
    agents[199].logPath = nil
    busy.useFixture(agents)
    busy.desk.sync(busy.deskProjects, settings: settings, now: lastPoll + 60)
    try expect(!hasOverlap(busy.desk, on: "shared.swift"), "A reading survived its log source disappearing")

    let changing = Store(settings: settings)
    settings.behavior.hiddenProjects = ["hidden-reader-project"]
    var current = try [agent(200, edits: ["control", "hidden", "stopped", "replaced"]), agent(201, edits: ["control"]),
                       agent(202, edits: ["hidden"]), agent(203, edits: ["stopped"]), agent(204, edits: ["replaced"])]
    changing.useFixture(current)
    changing.desk.start(changing)
    changing.desk.sync(changing.deskProjects, settings: settings)
    current[2].project = "hidden-reader-project"
    current[3].state = .done
    current[4].logPath = try agent(205, edits: ["other"]).logPath
    changing.useFixture(current)
    let control = try await waitForOverlap(changing.desk, on: "control", before: deadline)
    try expect(control, "The scan lost the still-visible control pair")
    for path in ["hidden", "stopped", "replaced"] {
        try expect(!hasOverlap(changing.desk, on: path), "A late reading exposed the \(path) session")
    }

    settings.workAlerts = false
    changing.desk.sync(changing.deskProjects, settings: settings)
    settings.workAlerts = true
    changing.desk.sync(changing.deskProjects, settings: settings)
    settings.workAlerts = false
    changing.desk.sync(changing.deskProjects, settings: settings)
    for _ in 0..<12 {
        try expect(changing.desk.signals.isEmpty, "A cancelled scan repopulated disabled alerts")
        try await Task.sleep(for: .milliseconds(10))
    }
    try expect(changing.desk.signals.isEmpty, "A cancelled scan repopulated disabled alerts")
}
