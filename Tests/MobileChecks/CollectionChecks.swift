import Foundation
import Darwin

@main
struct CollectionChecks {
    private static let now: TimeInterval = 1_760_000_100

    static func main() async {
        if CommandLine.arguments.count > 1 {
            runFakeOrca(Array(CommandLine.arguments.dropFirst()))
        }
        do {
            try await testCollection()
            try await testBudget()
            print("Mobile collection checks passed")
        } catch {
            print("Mobile collection check failed: \(error)")
            exit(1)
        }
    }

    private static func testCollection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fake = directory.appendingPathComponent("orca")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[0]), to: fake)
        let orca = MobileOrca(executableURL: fake, timeout: 1.5)
        let collector = MobileCollection(orca: orca)
        let withoutOrca = MobileCollection(orca: nil)
        let noCLI = try await withoutOrca.collect(agents: [], localName: "This Mac", filter: ListFilter(),
                                                  selected: [], now: now, redacted: false)
        try expect(noCLI.hosts.count == 1 && noCLI.hosts[0].health == .online, "Orca is optional")

        var old = Agent(id: "old-done", vendor: .codex, title: "Long finished", state: .done, project: "visible")
        old.lastAt = now - 86_401
        var waiting = Agent(id: "waiting", vendor: .codex, title: "Same task", state: .waiting, project: "visible", ask: "private question")
        waiting.lastAt = now - 120_000
        waiting.explicitTitle = "Same task"
        let child = Agent(id: "child", vendor: .claude, title: "Child task", state: .working, project: "visible", parentId: waiting.id)
        let hidden = Agent(id: "hidden", vendor: .claude, title: "Hidden local task", state: .waiting, project: "hidden", ask: "held request")
        let agents = [old, waiting, child, hidden]
        let filter = ListFilter(hiddenProjects: ["hidden"])
        let local = try await collector.collect(agents: agents, localName: "This Mac", filter: filter,
                                                selected: [], now: now, redacted: false)
        try expect(local.hosts.count == 1 && local.hosts[0].id == MobileSources.localHostID, "sources share a local machine")
        let localRows = local.hosts[0].agents
        try expect(localRows.count == 3 && localRows.filter { $0.task == "Same task" }.count == 2, "independent sources and retention")
        try expect(localRows.contains { $0.state == .waiting && $0.updatedAt == waiting.lastAt }, "old attention still shows")
        try expect(localRows.contains { $0.parentID != nil }, "included child keeps its parent")
        try expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("inventory").path),
                   "normal collection never lists saved environments")

        let entries = try await orca.listEnvironments()
        let paired = entries[0]
        try expect(entries.count == 9, "all available choices")
        try expect(Set(entries.map(\.name)).count == 9, "identically named computers need distinct labels")
        try Data().write(to: directory.appendingPathComponent("slow"))
        let manyOrca = MobileOrca(executableURL: fake, timeout: 3)
        let oneOff = MobileCollection(orca: manyOrca, purpose: .oneTimeSnapshot)
        let targets = try await manyOrca.listEnvironments()
        try expect(targets.count == 16, "manual snapshot fixture")
        let transfer = try await oneOff.collect(agents: [], localName: "This Mac", filter: filter,
                                                selected: targets, now: now, redacted: false)
        try FileManager.default.removeItem(at: directory.appendingPathComponent("slow"))
        try expect(transfer.hosts.last?.agents.first?.orcaID == "paired-session",
                   "one-time snapshot skipped the last selected computer after two slow groups")
        let many = try await collector.collect(agents: [], localName: "This Mac", filter: filter,
                                               selected: entries, now: now, redacted: false)
        try expect(many.hosts.count == 10 && many.hosts.filter { $0.health == .online }.count == 2,
                   "large selections keep offline machines visible")
        try expect(many.hosts[1].name == paired.name, "consistent label on Mac and phone")
        let sameName = try await collector.collect(agents: [], localName: paired.name, filter: filter,
                                                   selected: [paired], now: now, redacted: false)
        try expect(sameName.hosts[0].name != sameName.hosts[1].name, "local and paired must be distinct before sizing")

        try Data().write(to: directory.appendingPathComponent("barrier"))
        let both = try await collector.collect(agents: agents, localName: "This Mac", filter: filter,
                                              selected: [paired], now: now + 5, redacted: false)
        try FileManager.default.removeItem(at: directory.appendingPathComponent("barrier"))
        try expect(both.hosts.count == 2 && both.hosts.allSatisfy { $0.health == .online }, "local and paired queries run at the same time")
        let saved = both.hosts[1]
        try expect(saved.agents.first?.orcaID == "paired-session" && saved.checkedAt == now + 5, "paired online data")
        try Data().write(to: directory.appendingPathComponent("offline"))
        let offline = try await collector.collect(agents: agents, localName: "This Mac", filter: filter,
                                                 selected: [paired], now: now + 20, redacted: false)
        try expect(offline.hosts[1].health == .offline && offline.hosts[1].id == saved.id &&
                   offline.hosts[1].checkedAt == saved.checkedAt && offline.hosts[1].agents == saved.agents,
                   "offline retains the last successful machine and time")
        let expanded = try await collector.collect(agents: agents, localName: "This Mac", filter: filter,
                                                   selected: [paired, entries[1]], now: now + 21, redacted: false)
        try expect(expanded.hosts[1] == offline.hosts[1] && expanded.hosts[2].checkedAt == nil,
                   "adding a machine retains the disconnected computer and marks never-seen entries")
        await collector.forget([entries[1].id])
        try Data().write(to: directory.appendingPathComponent("local-offline"))
        let changedFilter = try await collector.collect(agents: agents, localName: "This Mac", filter: ListFilter(codex: false),
                                                       selected: [paired], now: now + 30, redacted: false)
        try expect(changedFilter.hosts[0].health == .partial && changedFilter.hosts[0].agents.count == 2,
                   "local CLI failure leaves visible Notch rows")
        try expect(changedFilter.hosts[1].health == .offline && changedFilter.hosts[1].checkedAt == nil &&
                   changedFilter.hosts[1].agents.isEmpty, "changed filter clears prior offline data")
        try FileManager.default.removeItem(at: directory.appendingPathComponent("local-offline"))

        try FileManager.default.removeItem(at: directory.appendingPathComponent("offline"))
        _ = try await collector.collect(agents: agents, localName: "This Mac", filter: filter,
                                        selected: [paired], now: now + 40, redacted: false)
        try Data().write(to: directory.appendingPathComponent("offline"))
        let privateSnapshot = try await collector.collect(agents: agents, localName: "This Mac", filter: filter,
                                                         selected: [paired], now: now + 50, redacted: true)
        try expect(privateSnapshot == privateSnapshot.redactingDetails() && privateSnapshot.redacted,
                   "privacy applies to every source and machine")
        try expect(privateSnapshot.hosts[1].checkedAt == nil && privateSnapshot.hosts[1].agents.isEmpty,
                   "switching privacy clears previous offline data")

        try FileManager.default.removeItem(at: directory.appendingPathComponent("offline"))
        _ = try await collector.collect(agents: [], localName: "This Mac", filter: filter,
                                        selected: [paired], now: now + 60, redacted: false)
        _ = try await collector.collect(agents: [], localName: "This Mac", filter: filter,
                                        selected: [], now: now + 70, redacted: false)
        try Data().write(to: directory.appendingPathComponent("offline"))
        let reselected = try await collector.collect(agents: [], localName: "This Mac", filter: filter,
                                                    selected: [paired], now: now + 80, redacted: false)
        try expect(reselected.hosts[1].checkedAt == nil && reselected.hosts[1].agents.isEmpty, "deselecting deletes cached rows")
    }

    private static func testBudget() async throws {
        let collection = MobileCollection(orca: nil)
        let rows = (0..<8_000).map { index in
            Agent(id: "agent-\(index)", vendor: .codex, title: "Task pending review Update systems and verify the completed work",
                  state: index > 7_994 ? .waiting : .working, project: "project for integration checks", startedAt: now)
        }
        let result = try await collection.collect(agents: rows, localName: "This Mac", filter: ListFilter(),
                                                  selected: [], now: now, redacted: false)
        let host = result.hosts[0]
        try expect(try result.encoded().count <= 512 * 1_024, "wire byte limit")
        try expect(host.health == .partial && host.omitted > 0 && host.omitted + host.agents.count == rows.count,
                   "trimming counts every omitted row and keeps the host")
        try expect(host.agents.filter { $0.state == .waiting }.count == 5, "wire trimming reserves attention rows")
        let queue = rows.enumerated().map { index, item in
            var next = item
            next.state = .waiting
            next.lastAt = now - Double(index)
            return next
        }
        let overflow = try await collection.collect(agents: queue, localName: "This Mac", filter: ListFilter(),
                                                    selected: [], now: now, redacted: false)
        let waits = overflow.hosts[0].agents.compactMap(\.waitingSince)
        try expect(waits.min() == now - 7_999 && waits.max() != now, "overload must keep the longest wait first")
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message) }
    }

    private static func runFakeOrca(_ args: [String]) -> Never {
        let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        func marker(_ name: String) -> URL { directory.appendingPathComponent(name) }
        func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: marker(name).path) }
        func waitForPeer(_ online: String, _ peer: String) {
            guard has("barrier") else { return }
            try? Data().write(to: marker(online))
            let deadline = ProcessInfo.processInfo.systemUptime + 0.8
            while !has(peer) {
                guard ProcessInfo.processInfo.systemUptime < deadline else { exit(4) }
                usleep(10_000)
            }
        }
        if has("slow"), args.first == "agent", !args.contains("paired-16") { usleep(2_400_000) }
        switch args {
        case ["host", "list", "--json"]:
            try? Data().write(to: marker("inventory"))
            let rows = (1...(has("slow") ? 16 : 9)).map { index in
                #"{"kind":"environment","id":"paired-\#(index)","name":"Work Mac","selector":"env:paired-\#(index)"}"#
            }.joined(separator: ",")
            print(#"{"ok":true,"result":{"hosts":[\#(rows)]}}"#)
        case ["agent", "list", "--environment", "local", "--json"]:
            if has("local-offline") { exit(3) }
            waitForPeer("local-started", "paired-started")
            print(#"""
            {"ok":true,"result":{"truncated":false,"hostScope":{"hostIds":["local-id"],"omittedHostIds":["unrelated"]},
            "agents":[{"orcaSessionId":"local-session","hostId":"local-id","kind":"chat","title":"Same task","agent":"codex","state":"working","repo":"visible"},
                     {"orcaSessionId":"hidden-session","hostId":"local-id","title":"Hidden Orca task","agent":"codex","state":"waiting","repo":"hidden"}]}}
            """#)
        case ["agent", "list", "--environment", "paired-1", "--json"],
             ["agent", "list", "--environment", "paired-16", "--json"]:
            if has("offline") { exit(3) }
            waitForPeer("paired-started", "local-started")
            print(#"""
            {"ok":true,"result":{"truncated":false,"hostScope":{"hostIds":["paired-host"],"omittedHostIds":[]},
            "agents":[{"orcaSessionId":"paired-session","hostId":"paired-host","kind":"chat","title":"Remote task","agent":"codex","state":"working","repo":"visible"}]}}
            """#)
        default:
            exit(2)
        }
        exit(0)
    }
}
