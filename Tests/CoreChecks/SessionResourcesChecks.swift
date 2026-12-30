import Darwin
import Foundation

struct SessionResourcesChecks {
    func run() throws {
        let home = URL(fileURLWithPath: ".build/local-resources", isDirectory: true)
            .appendingPathComponent("fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }

        let process = try XCTUnwrap(Proc.startTime(getpid()))
        let name = Proc.name(getpid())
        try claude(home, process: process, name: name)
        try codex(home, name: name)
    }

    private func claude(_ home: URL, process: ProcessStart, name: String) throws {
        let root = ConfigRoots(home: home, environment: [:]).root(.claude)
        let id = UUID().uuidString
        let log = root.appendingPathComponent("projects/fixture/\(id).jsonl")
        try write(log, #"{"type":"session","sessionId":"\#(id)"}"#)
        let status = root.appendingPathComponent("sessions/\(getpid()).json")
        let started = Int64(process.seconds * 1_000 + process.microseconds / 1_000)
        let agent = Agent(id: id, vendor: .claude, title: "fixture", state: .working, project: "fixture",
                          chatId: id, logPath: log.path)
        func record(id: String, startedAt: String) throws {
            try write(status, #"{"sessionId":"\#(id)","pid":\#(getpid()),"status":"busy","startedAt":\#(startedAt)}"#)
        }
        func scope(_ agent: Agent) -> SessionResources.Scope? {
            SessionResources.resolve(for: agent, home: home, expectedName: name)?.scope
        }

        try record(id: id, startedAt: String(started - 1))
        XCTAssertNil(scope(agent), "a stale PID record must not bind to a newer process")
        try record(id: id, startedAt: "true")
        XCTAssertNil(scope(agent), "a nonnumeric start time must not bind")
        try record(id: "other", startedAt: String(started + 1))
        XCTAssertNil(scope(agent), "a live PID in the same project does not identify this session")
        try record(id: id, startedAt: String(started + 1))
        XCTAssertEqual(scope(agent), .sessionProcess)

        var subagent = agent
        subagent.id += "/child"
        subagent.parentId = id
        XCTAssertNil(scope(subagent), "parent status never attributes the process to its helper")
        var finished = agent
        finished.state = .done
        XCTAssertNil(scope(finished))
        var interrupted = agent
        interrupted.interrupted = true
        XCTAssertNil(scope(interrupted))
        var ended = agent
        ended.turnEnded = true
        XCTAssertNil(scope(ended))
    }

    private func codex(_ home: URL, name: String) throws {
        let root = ConfigRoots(home: home, environment: [:]).logs(.codex)
        let id = UUID().uuidString
        let log = root.appendingPathComponent("2026/12/28/rollout-2026-12-28T10-00-00-\(id).jsonl")
        try write(log, #"{"type":"session_meta","payload":{"id":"\#(id)"}}"#)
        let agent = Agent(id: id, vendor: .codex, title: "fixture", state: .working, project: "fixture",
                          chatId: id, logPath: log.path)
        func scope(_ agent: Agent) -> SessionResources.Scope? {
            SessionResources.resolve(for: agent, home: home, expectedName: name)?.scope
        }

        let reader = try FileHandle(forReadingFrom: log)
        defer { try? reader.close() }
        XCTAssertNil(scope(agent), "a viewer opening the log does not identify its writer")
        let writer = Darwin.open(log.path, O_WRONLY | O_APPEND)
        XCTAssertTrue(writer >= 0)
        defer { if writer >= 0 { Darwin.close(writer) } }
        XCTAssertEqual(scope(agent), .sharedCodexProcess)
        XCTAssertNil(SessionResources.resolve(for: agent, home: home, expectedName: "unrelated"))
        var wrong = agent
        wrong.id = UUID().uuidString
        XCTAssertNil(scope(wrong))

        let started = ContinuousClock.now
        let measurement = try XCTUnwrap(sample(agent, home: home, name: name, cancel: false))
        XCTAssertEqual(measurement.scope, .sharedCodexProcess)
        XCTAssertTrue(measurement.residentBytes > 0)
        XCTAssertTrue(measurement.cpuPercent.isFinite && measurement.cpuPercent >= 0)
        XCTAssertTrue(started.duration(to: .now) >= .seconds(1))
        XCTAssertNil(sample(agent, home: home, name: name, cancel: true))
        try batch(agent, root: root, home: home, name: name)

        let other = Process()
        other.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        other.arguments = ["--lineage-child"]
        other.standardOutput = FileHandle(fileDescriptor: writer, closeOnDealloc: false)
        try other.run()
        defer { other.terminate(); other.waitUntilExit() }
        XCTAssertNil(scope(agent), "two writers with the same name make ownership ambiguous")

        try FileManager.default.moveItem(at: log, to: root.appendingPathComponent("old.jsonl"))
        try write(log, #"{"type":"session_meta","payload":{"id":"\#(id)"}}"#)
        XCTAssertNil(scope(agent), "a writer of the replaced inode does not own the new log")
    }

    private func batch(_ agent: Agent, root: URL, home: URL, name: String) throws {
        var rows = [agent]
        var writers = [Int32]()
        defer { for fd in writers { Darwin.close(fd) } }
        for _ in 0..<6 {
            var row = agent
            row.id = UUID().uuidString
            let log = root.appendingPathComponent("rollout-fixture-\(row.id).jsonl")
            row.logPath = log.path
            try write(log, "{}")
            let fd = Darwin.open(log.path, O_WRONLY | O_APPEND)
            guard fd >= 0 else { return XCTFail("could not create fixture writer") }
            writers.append(fd)
            rows.append(row)
        }
        rows[3].interrupted = true
        rows[4].state = .done
        rows[5].vendor = .glm
        rows[6].turnEnded = true
        let inputs = rows + [agent]
        let measured = DispatchSemaphore(value: 0)
        let result = Box<[Agent.ID: SessionResources.Reading]>([:])
        let started = ContinuousClock.now
        let task = Task.detached {
            result.value = await SessionResources.sample(for: inputs, home: home, expectedName: name)
            measured.signal()
        }
        guard measured.wait(timeout: .now() + 2.8) == .success else {
            task.cancel()
            return XCTFail("rows must share one sampling interval")
        }
        XCTAssertTrue(started.duration(to: .now) >= .seconds(1))
        XCTAssertEqual(Set(result.value.keys), Set(rows.prefix(3).map(\.id)))
        let first = try XCTUnwrap(result.value[agent.id])
        XCTAssertTrue(result.value.values.allSatisfy { $0 == first })
        let demo = SessionResources.example(scope: .sharedCodexProcess, cpuPercent: 120, residentBytes: 12, processNumber: 1)
        XCTAssertTrue(first.process != demo.process)
        XCTAssertEqual(demo.measurement.cpuPercent, 120)
    }

    private func sample(_ agent: Agent, home: URL, name: String, cancel: Bool) -> SessionResources.Measurement? {
        let measured = DispatchSemaphore(value: 0)
        let (start, begin) = AsyncStream<Void>.makeStream()
        let result = Box<SessionResources.Measurement?>(nil)
        let task = Task.detached {
            var ready = start.makeAsyncIterator()
            _ = await ready.next()
            result.value = await SessionResources.sample(for: agent, home: home, expectedName: name)
            measured.signal()
        }
        if cancel { task.cancel() }
        begin.finish()
        guard measured.wait(timeout: .now() + 8) == .success else {
            task.cancel()
            XCTFail("resource sample did not return")
            return nil
        }
        return result.value
    }

    private func write(_ file: URL, _ text: String) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (text + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
