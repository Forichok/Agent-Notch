import Foundation
import Darwin

@main
struct SourceChecks {
    private static let now: TimeInterval = 1_760_000_100

    static func main() async {
        if CommandLine.arguments.count > 1 {
            runFakeOrca(Array(CommandLine.arguments.dropFirst()))
        }
        do {
            try await testOrca()
            try testNotchRows()
            print("Mobile source checks passed")
        } catch {
            print("Mobile source check failed: \(error)")
            exit(1)
        }
    }

    private static func testNotchRows() throws {
        var parent = Agent(id: "parent", vendor: .claude, title: "parent prompt text", state: .working, project: "auth",
                           cwd: "/private/auth", activity: "Bash · aws s3 cp PRIVATE", logPath: "/private/log")
        parent.lastAt = now - 7
        parent.explicitTitle = "Fix login"
        let child = Agent(id: "child", vendor: .codex, title: "prompt text resembling a safe label", state: .waiting, project: "auth",
                          parentId: parent.id, ask: "private question", startedAt: now - 12)
        let host = MobileSources.notchHost(agents: [parent, child], name: "This Mac", now: now)
        try expect(host.id == MobileSources.localHostID && host.health == .online, "Notch host")
        try expect(host.agents.count == 2, "Notch includes child")
        try expect(host.agents[0].task == "Fix login" && host.agents[0].action == .running, "Notch safe labels and action")
        try expect(host.agents[0].updatedAt == now - 7, "Notch update time")
        try expect(host.agents[1].parentID == host.agents[0].id, "Notch cross-vendor parent")
        try expect(host.agents[1].task == "Codex", "Notch prompt derived fallback has no task text")
        try expect(host.agents[1].orcaID == nil && host.agents[1].state == .waiting, "Notch request state")
        try assertNoPrivateFields(host, forbidden: ["prompt text", "private", "aws s3", "private question"])
        for (command, expected) in [
            ("shell · xcodebuild -project PrivateApp.xcodeproj test", MobileAction.testing),
            ("exec_command · swift test --filter InternalTest", .testing),
            ("Bash · npm run build", .building), ("Bash · pnpm test", .testing),
            ("shell · rg -n MyFunction", .searching), ("shell · cat private.txt", .reading),
            ("shell · git diff", .reviewing), ("shell · echo test", .running),
            ("shell · echo foo && swift test", .running)
        ] {
            var work = parent
            work.activity = command
            let result = MobileSources.notchHost(agents: [work], name: "Mac", now: now)
            try expect(result.agents.first?.action == expected, "classify broad activity locally without copying the command")
            try assertNoPrivateFields(result, forbidden: ["InternalTest", "MyFunction", "private.txt", "PrivateApp", "swift test"])
        }
    }

    private static func testOrca() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fake = directory.appendingPathComponent("orca")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[0]), to: fake)
        setenv("ORCA_PAIRING_CODE", "private-code", 1)
        setenv("ORCA_ENVIRONMENT", "private-environment", 1)
        defer {
            unsetenv("ORCA_PAIRING_CODE")
            unsetenv("ORCA_ENVIRONMENT")
        }

        let cli = MobileOrca(executableURL: fake, timeout: 0.6, maxOutputBytes: 16_384)
        let environments = try await cli.listEnvironments()
        try expect(environments.map(\.id) == ["paired-1", "multiple", "bad", "hang", "big"], "saved environments only")
        try expect(environments[0].name == "Work Mac" && environments[0].selector == "env:paired-1", "saved environment fields")
        let filter = ListFilter(glm: false, hiddenProjects: ["hidden", "/private/masked"])
        let local = try await cli.snapshot(environment: .local, localName: "This Mac", filter: filter, now: now)
        try expect(local.count == 1 && local[0].id == MobileSources.localHostID, "combined local host key")
        try expect(local[0].health == .partial && local[0].omitted == 2, "missing row host or active pane contributes to partial coverage")
        let rows = local[0].agents
        try expect(rows.count == 5, "independent rows, duplicate session, expired temporary and visibility")
        guard let session = rows.first(where: { $0.orcaID == "Session-1" }),
              let temporary = rows.first(where: { $0.temporary && $0.state == .working }),
              let working = rows.first(where: { $0.orcaID == "RUN-3" }) else { throw Failure("Orca row identities") }
        try expect(session.provider == "codex" && session.project == "auth" && session.task == "Fix login", "Orca labels")
        try expect(session.state == .blocked && session.updatedAt == now - 10, "newest session state and millisecond conversion")
        try expect(working.state == .working && working.action == .testing, "Orca action type")
        try expect(temporary.task == "Claude", "terminal command title replaced with vendor")
        try expect(temporary.orcaID == nil && temporary.id != session.id, "temporary Orca row cannot copy an ID")
        try assertNoPrivateFields(local[0], forbidden: ["PRIVATE", "/private", "secret", "curl", "machine-a", "pane-1"])

        let worktree = directory.appendingPathComponent("feature")
        let repository = directory.appendingPathComponent("hidden-repository")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: repository.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try Data("gitdir: \(repository.path)/.git/worktrees/feature".utf8).write(to: worktree.appendingPathComponent(".git"))
        let strictFilter = ListFilter(glm: false, hiddenProjects: [
            "hidden", "/private/masked", "foo@bar", "/work/ambiguous", #"C:\Fleet\secret"#, "hidden-repository"
        ])
        try Data().write(to: directory.appendingPathComponent("privacy-fixture"))
        let privateLocal = try await cli.snapshot(environment: .local, localName: "This Mac", filter: strictFilter, now: now)
        let visibleLocalIDs = Set(privateLocal[0].agents.compactMap(\.orcaID))
        try expect(!visibleLocalIDs.contains("raw-hidden-name"), "raw project basename filters before sanitation")
        try expect(!visibleLocalIDs.contains("ambiguous-project"), "path filter hides ambiguous matching project name")
        try expect(visibleLocalIDs.contains("known-other-project"), "known unrelated absolute path stays visible")
        try expect(!visibleLocalIDs.contains("windows-hidden"), "Windows paths are compared lexically")
        try expect(!visibleLocalIDs.contains("hidden-worktree"), "local worktree uses canonical project name")
        let unicode = privateLocal[0].agents.filter { $0.orcaID.map { $0 == "é" } == true }
        try expect(Set(unicode.map(\.id)).count == 2, "composed and decomposed session IDs stay distinct")
        try expect(Set(unicode.compactMap { $0.orcaID.map { Data($0.utf8) } }) ==
                   [Data("é".utf8), Data("e\u{301}".utf8)], "copyable Unicode session IDs preserve exact UTF-8 bytes")
        try expect(!privateLocal[0].agents.contains(where: { $0.orcaID?.contains("\n") == true || $0.orcaID == "../junk" }),
                   "unsafe session IDs cannot be copied")
        let privatePaired = try await cli.snapshot(environment: .paired(environments[0]), localName: "This Mac",
                                                  filter: strictFilter, now: now)
        try expect(privatePaired[0].agents.count == 1, "paired filtering uses raw names and Windows paths")
        try FileManager.default.removeItem(at: directory.appendingPathComponent("privacy-fixture"))

        let later = try await cli.snapshot(environment: .local, localName: "This Mac", filter: filter, now: now + 20)
        try expect(later[0].agents.first(where: { $0.temporary && $0.state == .working })?.id == temporary.id, "temporary identity remains stable within TTL")
        let expired = try await cli.snapshot(environment: .local, localName: "This Mac", filter: filter, now: now + 400)
        try expect(!expired[0].agents.contains(where: { $0.temporary && $0.state == .done }), "temporary completed identity expires against row update")
        try expect(expired[0].agents.contains(where: { $0.temporary && $0.state == .working }), "temporary working row survives five minutes")
        try expect(expired[0].agents.contains(where: { $0.temporary && $0.state == .waiting }), "temporary waiting row survives five minutes")
        let oldWait = try await cli.snapshot(environment: .local, localName: "This Mac", filter: filter, now: now + 86_400)
        try expect(oldWait[0].agents.contains(where: { $0.temporary && $0.state == .waiting }), "still-active waiting row survives one day")

        let paired = try await cli.snapshot(environment: .paired(environments[0]), localName: "This Mac", filter: filter, now: now)
        try expect(paired.count == 1 && paired[0].name == "Work Mac", "explicit stable environment ID targets the saved environment")
        try expect(paired[0].id == MobileOrca.pairedHostID(environmentID: "paired-1", hostID: "machine-a"), "stable paired host ID")
        try expect(paired[0].health == .online && paired[0].omitted == 0, "unrelated omitted hosts do not mark a scoped reply partial")
        try expect(paired[0].agents.count == 1 && paired[0].agents[0].id != session.id, "different origins cannot share a session ID")
        let multiple = try await cli.snapshot(environment: .paired(environments[1]), localName: "This Mac", filter: filter, now: now)
        try expect(multiple.count == 2 && Set(multiple.map(\.id)).count == 2, "distinct UTF-8 machine identities remain separate")
        try expect(Set(multiple.flatMap(\.agents).map(\.id)).count == 2, "equal session key on distinct machines")

        for (index, error) in [
            (2, MobileOrca.ReadError.invalidResponse),
            (3, .timedOut),
            (4, .outputTooLarge),
        ] {
            let start = ProcessInfo.processInfo.systemUptime
            do {
                _ = try await cli.snapshot(environment: .paired(environments[index]), localName: "This Mac", filter: filter, now: now)
                throw Failure("invalid CLI outcome was accepted")
            } catch let actual as MobileOrca.ReadError {
                try expect(actual == error, "typed CLI failure")
                try expect(ProcessInfo.processInfo.systemUptime - start < 2, "bounded CLI failure")
            }
        }
        let recovered = try await cli.snapshot(environment: .local, localName: "This Mac", filter: filter, now: now)
        try expect(recovered[0].agents.count == 5, "remote failures do not affect local polling")
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message) }
    }

    private static func assertNoPrivateFields(_ host: MobileHost, forbidden: [String]) throws {
        let json = String(decoding: try JSONEncoder().encode(host), as: UTF8.self)
        try expect(!forbidden.contains(where: { json.contains($0) }), "snapshot contains a private field")
    }

    private static func runFakeOrca(_ args: [String]) -> Never {
        guard getenv("ORCA_PAIRING_CODE") == nil, getenv("ORCA_ENVIRONMENT") == nil else { exit(2) }
        let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let privacyFixture = FileManager.default.fileExists(atPath: directory.appendingPathComponent("privacy-fixture").path)
        switch args {
        case ["host", "list", "--json"]:
            print(#"""
            {"ok":true,"result":{"hosts":[
                {"kind":"environment","id":"paired-1","name":"Work Mac","selector":"env:paired-1"},
                {"kind":"environment","id":"multiple","name":"Multiple","selector":"env:multiple"},
                {"kind":"environment","id":"bad","name":"Bad","selector":"env:bad"},
                {"kind":"environment","id":"hang","name":"Hang","selector":"env:hang"},
                {"kind":"environment","id":"big","name":"Big","selector":"env:big"},
                {"kind":"environment","id":"local","name":"This Mac","selector":"local"},
                {"kind":"environment","id":"--include-wsl","name":"Option","selector":"env:option"},
                {"kind":"ssh","id":"server","name":"SSH","selector":"ssh:server"},
                {"kind":"wsl","id":"ubuntu","name":"WSL","selector":"wsl:ubuntu"}
            ]}}
            """#)
        case ["agent", "list", "--environment", "local", "--json"] where privacyFixture:
            let workspace = directory.appendingPathComponent("feature").path
            let rows = [
                #"{"orcaSessionId":"raw-hidden-name","hostId":"machine-a","agent":"codex","repo":"/work/foo@bar","state":"working"}"#,
                #"{"orcaSessionId":"ambiguous-project","hostId":"machine-a","agent":"codex","repo":"ambiguous","workspace":"main","state":"working"}"#,
                #"{"orcaSessionId":"known-other-project","hostId":"machine-a","agent":"codex","repo":"/public/ambiguous","workspace":"main","state":"working"}"#,
                #"{"orcaSessionId":"windows-hidden","hostId":"machine-a","agent":"codex","repo":"c:/fleet/SECRET/branch","state":"working"}"#,
                #"{"orcaSessionId":"hidden-worktree","hostId":"machine-a","agent":"codex","repo":"external-label","workspace":"\#(workspace)","state":"working"}"#,
                #"{"orcaSessionId":"é","hostId":"machine-a","agent":"codex","state":"working"}"#,
                #"{"orcaSessionId":"é","hostId":"machine-a","agent":"codex","state":"working"}"#,
                #"{"orcaSessionId":"bad\njunk","hostId":"machine-a","agent":"codex","state":"working"}"#,
                #"{"orcaSessionId":"../junk","hostId":"machine-a","agent":"codex","state":"working"}"#,
            ].joined(separator: ",")
            print(#"{"ok":true,"result":{"truncated":false,"hostScope":{"hostIds":["machine-a"],"omittedHostIds":[]},"agents":[\#(rows)]}}"#)
        case ["agent", "list", "--environment", "local", "--json"]:
            print(#"""
            {"ok":true,"result":{"truncated":false,
             "hostScope":{"hostIds":["machine-a"],"omittedHostIds":["unrelated-host"]},
             "agents":[
                {"orcaSessionId":"Session-1","hostId":"machine-a","paneKey":"pane-1","title":"Fix login","kind":"chat","agent":"CODEX",
                 "repo":"/private/auth","workspace":"/private/auth/worktree","state":"working","mainAgentState":"working","updatedAt":1760000001000,"lastAssistantMessage":"PRIVATE"},
                {"orcaSessionId":"Session-1","hostId":"machine-a","paneKey":"pane-1","title":"Fix login","kind":"chat","agent":"CODEX",
                 "repo":"/private/auth","workspace":"/private/auth/worktree","state":"blocked","mainAgentState":"working","updatedAt":1760000090000},
                {"hostId":"machine-a","paneKey":"pane-2","agent":"claude","kind":"terminal","title":"docker compose up",
                 "repo":"auth","state":"working","updatedAt":1760000089000},
                {"orcaSessionId":"RUN-3","hostId":"machine-a","paneKey":"pane-3","agent":"claude","kind":"chat","title":"Run checks",
                 "repo":"auth","mainAgentState":"working","workingMode":"testing","updatedAt":1760000089000},
                {"hostId":"machine-a","paneKey":"pane-old","agent":"codex","title":"Old task","state":"done","updatedAt":1759999600000},
                {"hostId":"machine-a","paneKey":"pane-finished","agent":"codex","title":"Finished task","state":"done","updatedAt":1760000090000},
                {"hostId":"machine-a","paneKey":"pane-waiting","agent":"codex","title":"Waiting task","state":"waiting","updatedAt":1759999600000},
                {"hostId":"machine-a","agent":"codex","title":"Missing pane","state":"working","updatedAt":1760000090000},
                {"orcaSessionId":"hidden-project","hostId":"machine-a","agent":"codex","repo":"hidden","state":"working"},
                {"orcaSessionId":"hidden-path","hostId":"machine-a","agent":"claude","repo":"auth","workspace":"/private/masked/wt","state":"working"},
                {"orcaSessionId":"hidden-vendor","hostId":"machine-a","agent":"GLM","repo":"auth","state":"working"},
                {"orcaSessionId":"unattributed","agent":"codex","repo":"auth","state":"working"}
             ]}}
            """#)
        case ["agent", "list", "--environment", "paired-1", "--json"] where privacyFixture:
            print(#"""
            {"ok":true,"result":{"truncated":false,"hostScope":{"hostIds":["machine-a"],"omittedHostIds":[]},
            "agents":[{"orcaSessionId":"safe","hostId":"machine-a","agent":"codex","state":"working"},
                      {"orcaSessionId":"raw-hidden-name","hostId":"machine-a","agent":"codex","repo":"/work/foo@bar","state":"working"},
                      {"orcaSessionId":"workspace-only","hostId":"machine-a","agent":"codex","workspace":"/work/foo@bar","state":"working"},
                      {"orcaSessionId":"workspace-windows","hostId":"machine-a","agent":"codex","workspace":"C:\\Work\\FOO@BAR","state":"working"},
                      {"orcaSessionId":"windows-hidden","hostId":"machine-a","agent":"codex","repo":"c:\\fleet\\secret\\branch","state":"working"}]}}
            """#)
        case ["agent", "list", "--environment", "paired-1", "--json"]:
            print(#"""
            {"ok":true,"result":{"truncated":false,
             "hostScope":{"hostIds":["machine-a"],"omittedHostIds":["unrelated-host"]},
             "agents":[{"orcaSessionId":"Session-1","hostId":"machine-a","agent":"codex","state":"working"}]}}
            """#)
        case ["agent", "list", "--environment", "multiple", "--json"]:
            print(#"""
            {"ok":true,"result":{"truncated":false,
             "hostScope":{"hostIds":["\u00e9","e\u0301"],"omittedHostIds":[]},
             "agents":[{"orcaSessionId":"same","hostId":"\u00e9","state":"done"},
                       {"orcaSessionId":"same","hostId":"e\u0301","state":"working"}]}}
            """#)
        case ["agent", "list", "--environment", "bad", "--json"]:
            print(#"{"ok":false,"error":{"message":"PRIVATE"}}"#)
        case ["agent", "list", "--environment", "hang", "--json"]:
            _ = signal(SIGTERM, SIG_IGN)
            print("{}")
            fflush(nil)
            sleep(10)
        case ["agent", "list", "--environment", "big", "--json"]:
            let block = Data(repeating: 88, count: 16_384)
            while true { FileHandle.standardOutput.write(block) }
        default:
            exit(3)
        }
        exit(0)
    }
}
