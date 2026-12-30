import Foundation
import SQLite3

/// GLM in ZCode: the session reader on a synthetic store, the hook installer for `cli/config.json`,
/// the hook event ZCode sends, and what else names the third vendor.
struct GLMChecks {
    private let fm = FileManager.default

    // MARK: reader

    /// Every session of the fixture, read as the scanner reads them.
    func readerStates() throws {
        let store = try Store()
        let sub1 = "sess_subagent_agent_11111111-1111-4111-8111-111111111111"
        let sub2 = "sess_subagent_agent_22222222-2222-4222-8222-222222222222"
        let sub3 = "sess_subagent_agent_33333333-3333-4333-8333-333333333333"
        let sub4 = "sess_subagent_agent_44444444-4444-4444-8444-444444444444"
        let sub5 = "sess_subagent_agent_55555555-5555-4555-8555-555555555555"
        try store.metadata("s-parent", "agent_11111111-1111-4111-8111-111111111111",
                           ["description": "general-purpose", "profileSnapshot": ["name": "Explore"], "profileId": "explore"])
        try store.metadata("s-coldparent", "agent_22222222-2222-4222-8222-222222222222", ["description": "search the reader"])
        try store.metadata("s-parent", "agent_33333333-3333-4333-8333-333333333333",
                           ["profileSnapshot": ["name": "Explore"], "profileId": "explore"])
        try store.metadata("s-parent", "agent_44444444-4444-4444-8444-444444444444", ["profileId": "reviewer"])

        let logs = store.read()
        XCTAssertEqual(logs.count, 18, logs.map(\.id).sorted().joined(separator: " "))
        XCTAssertTrue(logs.allSatisfy { $0.vendor == .glm })
        XCTAssertFalse(store.sessions.schemaChanged)
        XCTAssertNil(store.sessions.lastError)
        XCTAssertEqual(store.sessions.summary, "ok, 18 session(s)")
        let a = agents(logs)

        // A tool that runs.
        let working = try XCTUnwrap(a["s-working"])
        XCTAssertEqual(working.state, .working)
        XCTAssertEqual(working.title, "Add GLM support")
        XCTAssertEqual(working.explicitTitle, "Add GLM support")
        XCTAssertEqual(working.model, "GLM-5.4")
        XCTAssertEqual(working.shortModel, "glm")
        XCTAssertFalse(working.isLight)
        XCTAssertEqual(working.effort, .high)
        XCTAssertEqual(working.activity, "Bash · swift build")
        XCTAssertNil(working.ask)
        XCTAssertEqual(working.cwd, "/work/alpha")
        XCTAssertEqual(working.project, "alpha")
        XCTAssertFalse(working.turnEnded)
        XCTAssertEqual(working.startedAt, Store.now - 600)
        XCTAssertEqual(try XCTUnwrap(logs.first { $0.id == "s-working" }).turnStartedAt, Store.now - 600)

        // ZCode asked about a tool, which is `running` by then: only `tool_usage` tells it from one that works.
        // Reminders stored as `user` rows are not the prompt.
        let permission = try XCTUnwrap(a["s-permission"])
        XCTAssertEqual(permission.state, .waiting)
        XCTAssertEqual(permission.ask, "Bash · rm -rf dist build")
        XCTAssertTrue(permission.hasPendingAsk)
        XCTAssertEqual(permission.title, "check the build")
        XCTAssertNil(permission.explicitTitle)
        XCTAssertTrue(permission.isLight)
        XCTAssertEqual(permission.project, "beta")

        // Scheduled, and nobody was asked: it counts as working, however long it stays that way.
        XCTAssertEqual(a["s-fresh"]?.state, .working)
        XCTAssertNil(a["s-fresh"]?.ask)
        XCTAssertEqual(a["s-fresh"]?.activity, "Bash · ls -la")
        XCTAssertEqual(agents(store.read(now: Store.now + 30), now: Store.now + 30)["s-fresh"]?.state, .working)

        // A question is answered in ZCode's own window; the notch says which one is open.
        XCTAssertEqual(a["s-question"]?.state, .waiting)
        XCTAssertEqual(a["s-question"]?.ask, Loc.t("question: ", "вопрос: ") + "Which approach?")

        // An answer being written, with no tool live.
        XCTAssertEqual(a["s-streaming"]?.state, .working)
        XCTAssertNil(a["s-streaming"]?.activity)

        // The outcome says how the last run ended; a newer prompt opens the next one.
        XCTAssertEqual(a["s-newprompt"]?.state, .working)
        XCTAssertEqual(a["s-newprompt"]?.turnEnded, false)
        XCTAssertEqual(logs.first { $0.id == "s-newprompt" }?.turnStartedAt, Store.now - 2)
        XCTAssertEqual(a["s-done"]?.state, .done)
        XCTAssertEqual(a["s-done"]?.turnEnded, true)
        XCTAssertEqual(a["s-done"]?.interrupted, false)
        XCTAssertNil(a["s-done"]?.activity)
        for id in ["s-interrupted", "s-error"] {
            XCTAssertEqual(a[id]?.state, .done, id)
            XCTAssertEqual(a[id]?.interrupted, true, id)
            XCTAssertEqual(a[id]?.activity, SessionText.interrupted, id)
        }
        XCTAssertEqual(a["s-light"]?.state, .done)
        XCTAssertTrue(a["s-light"]?.isLight == true)
        XCTAssertEqual(a["s-light"]?.shortModel, "glm")

        // Subagents stand under their parent, named by the description it gave them, its profile, or nothing.
        XCTAssertEqual(a[sub1]?.parentId, "s-parent")
        XCTAssertEqual(a[sub1]?.title, "general-purpose")
        XCTAssertEqual(a[sub1]?.state, .working)
        XCTAssertEqual(a[sub1]?.activity, "Read · gamma/Reader.swift")
        XCTAssertEqual(a[sub2]?.parentId, "s-coldparent")
        XCTAssertEqual(a[sub2]?.title, "search the reader")
        // A parent older than the window is still read, to stand on the list above its working subagent.
        let cold = try XCTUnwrap(logs.first { $0.id == "s-coldparent" })
        XCTAssertEqual(cold.cwd, "/work/delta")
        XCTAssertEqual(cold.customTitle, "Cold parent")
        XCTAssertEqual(cold.turnEnded, true)
        XCTAssertEqual(a[sub3]?.title, "Explore")
        XCTAssertEqual(a[sub4]?.title, "reviewer")
        XCTAssertEqual(a[sub5]?.title, "sess_sub")
        XCTAssertEqual(a["s-parent"]?.title, "Refactor the reader")

        // A draft has no project, and deleted, archived and old sessions are not listed.
        XCTAssertNil(a["s-draft"]?.cwd)
        for id in ["s-deleted", "s-archived", "s-old"] { XCTAssertNil(a[id], id) }

        // A store without `tool_usage`, an older ZCode: nothing tells a call that waits from one that works, so a call
        // scheduled but never started, with nothing else moving for two seconds, is taken for a question.
        try store.run("DROP TABLE tool_usage")
        let older = agents(store.read())
        XCTAssertEqual(older["s-permission"]?.state, .working)
        XCTAssertEqual(older["s-permission"]?.activity, "Bash · rm -rf dist build")
        XCTAssertEqual(older["s-fresh"]?.state, .working)
        XCTAssertFalse(store.sessions.schemaChanged)
        XCTAssertNil(store.sessions.lastError)
        let later = agents(store.read(now: Store.now + 3), now: Store.now + 3)
        XCTAssertEqual(later["s-fresh"]?.state, .waiting)
        XCTAssertEqual(later["s-fresh"]?.ask, "Bash · ls -la")
    }

    /// The same session read again after ZCode moved it on: the row decides, the clock only ages a pending tool.
    func readerFollowsTheRun() throws {
        let store = try Store()
        let before = store.read()
        let done = try XCTUnwrap(before.first { $0.id == "s-done" })
        XCTAssertEqual(done.lastAt, Store.now - 300)

        // A finished session whose row did not move is not read again: its messages may even be gone.
        try store.run("DELETE FROM part WHERE session_id = 's-done'")
        try store.run("DELETE FROM message WHERE session_id = 's-done'")
        let reused = try XCTUnwrap(store.read().first { $0.id == "s-done" })
        XCTAssertEqual(reused.lastAt, done.lastAt)
        XCTAssertEqual(reused.model, "GLM-5.4")
        XCTAssertEqual(reused.turnEnded, true)
        // Its row moved: read again, and what is gone from the store is gone from the list.
        try store.run("UPDATE session SET time_updated = time_updated + 1 WHERE id = 's-done'")
        let reread = try XCTUnwrap(store.read().first { $0.id == "s-done" })
        XCTAssertTrue(reread.lastAt != done.lastAt)
        XCTAssertNil(reread.model)
        XCTAssertTrue(abs(reread.lastAt - (Store.now - 300)) < 0.01)

        // The outcome is written while the answer is still open or a call still runs: the run is not over until both are done.
        let ms = Int64(Store.now * 1000)
        try store.run(#"""
            UPDATE message SET data = json_set(data, '$.time.completed', \#(ms - 4500)) WHERE id = 'm-working-a2';
            UPDATE session SET time_updated = \#(ms - 4000), last_outcome = 'completed' WHERE id = 's-working';
            UPDATE session SET time_updated = \#(ms - 39000), last_outcome = 'completed' WHERE id = 's-streaming';
            """#)
        let unfinished = agents(store.read())
        XCTAssertEqual(unfinished["s-working"]?.state, .working)
        XCTAssertEqual(unfinished["s-working"]?.turnEnded, false)
        XCTAssertEqual(unfinished["s-working"]?.activity, "Bash · swift build")
        XCTAssertEqual(unfinished["s-streaming"]?.state, .working)
        XCTAssertEqual(unfinished["s-streaming"]?.turnEnded, false)

        // The person allowed the call in ZCode: it runs, then the run completes.
        try store.run(#"""
            UPDATE tool_usage SET approval_status = 'allowed' WHERE id = 'u-permission-bash';
            UPDATE session SET time_updated = \#(ms - 9000) WHERE id = 's-permission';
            """#)
        let running = try XCTUnwrap(agents(store.read())["s-permission"])
        XCTAssertEqual(running.state, .working)
        XCTAssertNil(running.ask)
        XCTAssertEqual(running.activity, "Bash · rm -rf dist build")
        try store.run(#"""
            UPDATE part SET data = '{"type":"tool","callID":"call_3","tool":"Bash","state":{"status":"completed","input":{"command":"rm -rf dist build"},"output":"","time":{"start":1,"end":2}}}',
                   time_updated = \#(ms - 8000) WHERE id = 'p-permission-bash';
            UPDATE part SET data = '{"type":"tool","callID":"call_3b","tool":"Bash","state":{"status":"completed","input":{"command":"npm run build"},"output":"","time":{"start":2,"end":3}}}',
                   time_updated = \#(ms - 7500) WHERE id = 'p-permission-queued';
            UPDATE message SET data = json_set(data, '$.time.completed', \#(ms - 7000)) WHERE id = 'm-permission-a2';
            UPDATE session SET time_updated = \#(ms - 7000), last_outcome = 'completed' WHERE id = 's-permission';
            UPDATE tool_usage SET approval_status = 'none', status = 'completed' WHERE session_id = 's-permission';
            """#)
        let finished = try XCTUnwrap(agents(store.read())["s-permission"])
        XCTAssertEqual(finished.state, .done)
        XCTAssertNil(finished.ask)
        XCTAssertEqual(finished.turnEnded, true)

        // A run stopped on the way: ZCode closes the rows and records how it ended.
        try store.run(#"""
            UPDATE part SET data = '{"type":"tool","callID":"call_4","tool":"Bash","state":{"status":"error","input":{"command":"ls -la"},"error":"aborted","time":{"start":1,"end":2}}}',
                   time_updated = \#(ms - 400) WHERE id = 'p-fresh-bash';
            UPDATE message SET data = json_set(data, '$.time.completed', \#(ms - 400)) WHERE id = 'm-fresh-a1';
            UPDATE session SET time_updated = \#(ms - 400), last_outcome = 'interrupted' WHERE id = 's-fresh';
            """#)
        let stopped = try XCTUnwrap(agents(store.read())["s-fresh"])
        XCTAssertEqual(stopped.state, .done)
        XCTAssertEqual(stopped.interrupted, true)
        XCTAssertEqual(stopped.activity, SessionText.interrupted)

        // A session from before the outcome column: the value was never recorded, and that is not an interruption.
        try store.run(#"""
            UPDATE session SET time_updated = \#(ms - 300), last_outcome = '' WHERE id = 's-fresh';
            """#)
        let legacy = try XCTUnwrap(agents(store.read())["s-fresh"])
        XCTAssertEqual(legacy.state, .done)
        XCTAssertEqual(legacy.interrupted, false)
        XCTAssertNil(legacy.activity)
        // The same for a parent older than the window, which is read without its rows.
        try store.run("UPDATE session SET last_outcome = '' WHERE id = 's-coldparent'")
        let cold = try XCTUnwrap(store.read().first { $0.id == "s-coldparent" })
        XCTAssertEqual(cold.turnEnded, true)
        XCTAssertEqual(cold.interrupted, false)
    }

    /// Reading changes nothing of what ZCode keeps, and a tick without a change reads nothing at all.
    func readerLeavesTheStoreAlone() throws {
        let store = try Store()
        let sessions = store.sessions
        XCTAssertEqual(store.read().count, 18)
        store.close()
        let folder = store.file.deletingLastPathComponent()
        let listing = Set(try fm.contentsOfDirectory(atPath: folder.path))
        let image = try Data(contentsOf: store.file)
        XCTAssertEqual(store.read().count, 18)
        XCTAssertEqual(store.read(changed: false).count, 18)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).sorted(), listing.sorted())
        XCTAssertEqual(try Data(contentsOf: store.file), image)

        // Without the store there is nothing to show, on a quiet tick too; back in place, it is read again.
        let aside = folder.appendingPathComponent("aside.sqlite")
        try fm.moveItem(at: store.file, to: aside)
        XCTAssertTrue(store.read(changed: false).isEmpty)
        XCTAssertEqual(sessions.summary, "no sessions yet")
        try fm.moveItem(at: aside, to: store.file)
        XCTAssertEqual(store.read().count, 18)
        XCTAssertEqual(sessions.summary, "ok, 18 session(s)")
    }

    /// What cannot be read is said, not guessed: no ZCode, a store that is not one, a schema from another version.
    func readerReportsWhatItCannotRead() throws {
        let empty = try Store(store: false)
        let absent = empty.sessions
        XCTAssertFalse(absent.installed)
        XCTAssertFalse(absent.exists)
        XCTAssertTrue(empty.read(absent).isEmpty)
        XCTAssertEqual(absent.summary, "ZCode is not installed")
        try fm.createDirectory(at: empty.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertTrue(absent.installed)
        XCTAssertFalse(absent.exists)
        XCTAssertEqual(absent.summary, "no sessions yet")
        XCTAssertTrue(empty.read(absent).isEmpty)

        // Not a database.
        try Data([0x00, 0x01, 0x02, 0x03]).write(to: empty.file)
        XCTAssertTrue(absent.exists)
        XCTAssertTrue(empty.read(absent).isEmpty)
        XCTAssertNotNil(absent.lastError)
        XCTAssertFalse(absent.schemaChanged)
        XCTAssertTrue(absent.summary.hasPrefix("not read: "), absent.summary)

        // A column the reader names is gone: nothing is listed and the report says why.
        let store = try Store()
        XCTAssertEqual(store.read().count, 18)
        try store.run("DROP TABLE session_entry")
        let withoutEntries = store.read()
        XCTAssertEqual(withoutEntries.count, 18)
        XCTAssertFalse(store.sessions.schemaChanged)
        XCTAssertEqual(withoutEntries.first { $0.id == "s-working" }?.effort, .high)
        try store.run("ALTER TABLE part RENAME COLUMN time_updated TO stamp")
        XCTAssertTrue(store.read().isEmpty)
        XCTAssertTrue(store.sessions.schemaChanged)
        XCTAssertEqual(store.sessions.summary, "schema changed, not read")

        // `tool_usage` is optional: without the column the reader names, calls are read as of an older ZCode, and
        // a call ZCode asked about is not told from one that works.
        let bare = try Store()
        XCTAssertEqual(agents(bare.read())["s-permission"]?.state, .waiting)
        try bare.run("ALTER TABLE tool_usage RENAME COLUMN approval_status TO approval")
        XCTAssertEqual(agents(bare.read())["s-permission"]?.state, .working)
        XCTAssertEqual(bare.read().count, 18)
        XCTAssertFalse(bare.sessions.schemaChanged)
        XCTAssertNil(bare.sessions.lastError)
    }

    /// The scanner adds ZCode's sessions to its list and watches their folder only where ZCode is.
    func scannerListsZCodeSessions() throws {
        let store = try Store()
        let sub1 = "sess_subagent_agent_11111111-1111-4111-8111-111111111111"
        let scanner = LogScanner(home: store.home, execRuns: { [] })
        XCTAssertTrue(scanner.watchRootPaths.contains(store.home.appendingPathComponent(".zcode").path))
        XCTAssertTrue(scanner.watchPaths.contains(ConfigRoots.physical(store.sessions.directory).path))
        let at = Date(timeIntervalSince1970: Store.now)
        let agents = try XCTUnwrap(scanner.poll(now: at, changes: .full))
        let ours = agents.filter { $0.vendor == .glm }
        XCTAssertEqual(ours.count, 18, ours.map { "\($0.id):\($0.state)" }.sorted().joined(separator: " "))
        XCTAssertTrue(agents.allSatisfy { $0.vendor == .glm })
        XCTAssertEqual(ours.first { $0.id == sub1 }?.parentId, "s-parent")
        XCTAssertEqual(ours.first { $0.id == "s-permission" }?.state, .waiting)
        XCTAssertEqual(ours.first { $0.id == "s-working" }?.activity, "Bash · swift build")
        // A liveness tick and changes elsewhere keep the last logs; one under the store reads again.
        XCTAssertEqual(scanner.poll(now: at.addingTimeInterval(6), changes: .processes)?.filter { $0.vendor == .glm }.count, 18)
        try store.run(#"""
            UPDATE part SET data = '{"type":"tool","callID":"call_5","tool":"AskUserQuestion","state":{"status":"error","input":{"questions":[{"question":"Which approach?"}]},"error":"aborted","time":{"start":1,"end":2}}}' WHERE id = 'p-question-ask';
            UPDATE message SET data = json_set(data, '$.time.completed',
                   (SELECT time_updated FROM session WHERE id = 's-question') - 1000) WHERE id = 'm-question-a1';
            UPDATE session SET time_updated = time_updated + 1, last_outcome = 'interrupted' WHERE id = 's-question';
            """#)
        let quiet = scanner.poll(now: at.addingTimeInterval(6), changes: .paths([store.home.appendingPathComponent("elsewhere").path]))
        XCTAssertEqual(quiet?.first { $0.id == "s-question" }?.state, .waiting)
        let wal = ConfigRoots.physical(store.sessions.directory).appendingPathComponent("db.sqlite-wal").path
        let moved = try XCTUnwrap(scanner.poll(now: at.addingTimeInterval(6), changes: .paths([wal])))
        XCTAssertEqual(moved.first { $0.id == "s-question" }?.state, .done)
        XCTAssertEqual(moved.first { $0.id == "s-question" }?.interrupted, true)

        // Without ZCode on the Mac its folder is neither watched nor read.
        let bare = LogScanner(home: try home(), execRuns: { [] })
        XCTAssertFalse(bare.watchRootPaths.contains { $0.hasSuffix("/.zcode") })
        XCTAssertEqual(bare.poll(now: at, changes: .full)?.count, 0)
    }

    // MARK: hooks

    /// `cli/config.json`: ours go under `hooks.events`, the person's settings stay, and the switch is put back.
    func installerWritesZCodeHooks() throws {
        let home = try home()
        let inst = HookInstaller(home: home)
        let config = inst.file(.glm)
        XCTAssertEqual(config.path, home.appendingPathComponent(".zcode/cli/config.json").path)
        try fm.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = """
        {
          "mcp": {
            "filesystem": {}
          },
          "hooks": {
            "timeoutMs": 5000,
            "enabled": false,
            "events": {
              "Stop": [
                {
                  "hooks": [
                    {
                      "type": "command",
                      "command": "node other.js stop"
                    }
                  ]
                }
              ]
            }
          }
        }

        """
        try original.write(to: config, atomically: true, encoding: .utf8)
        XCTAssertFalse(inst.isInstalled(.glm))
        XCTAssertFalse(inst.hasManagedHook(.glm))
        try inst.install(.glm)
        XCTAssertTrue(inst.isInstalled(.glm))
        XCTAssertTrue(inst.hasManagedHook(.glm))
        let object = try XCTUnwrap(HookDecision.object(String(contentsOf: config, encoding: .utf8)))
        let hooks = try XCTUnwrap(object["hooks"] as? Rec)
        let events = try XCTUnwrap(hooks["events"] as? Rec)
        // The person's own settings and hook.
        XCTAssertEqual((object["mcp"] as? Rec)?.count, 1)
        XCTAssertEqual(((object["mcp"] as? Rec)?["filesystem"] as? Rec)?.count, 0)
        XCTAssertEqual(hooks["timeoutMs"] as? Int, 5_000)
        let stop = try XCTUnwrap((events["Stop"] as? [Rec])?.first?["hooks"] as? [Rec])
        XCTAssertEqual(stop.count, 1)
        XCTAssertEqual(stop.first?["type"] as? String, "command")
        XCTAssertEqual(stop.first?["command"] as? String, "node other.js stop")
        // ZCode runs configuration-file hooks only with its own switch on.
        XCTAssertEqual(hooks["enabled"] as? Bool, true)
        XCTAssertEqual(Set(events.keys), ["Stop", "PermissionRequest", "PreToolUse", "PostToolUse", "UserPromptSubmit"])
        XCTAssertEqual(Set(HookInstaller.events(.glm).map(\.event)), ["PermissionRequest", "PreToolUse", "PostToolUse", "UserPromptSubmit", "Stop"])
        let command = "\"" + inst.helper.path + "\" glm"
        let ask = try XCTUnwrap((events["PermissionRequest"] as? [Rec])?.first?["hooks"] as? [Rec])
        XCTAssertEqual(ask.count, 1)
        XCTAssertEqual(ask.first?["type"] as? String, "command")
        XCTAssertEqual(ask.first?["command"] as? String, command)
        XCTAssertEqual(ask.first?["timeout"] as? Int, HookInstaller.wait + 10)
        for name in ["PreToolUse", "PostToolUse", "UserPromptSubmit"] {
            let entries = try XCTUnwrap((events[name] as? [Rec])?.first?["hooks"] as? [Rec])
            XCTAssertEqual(entries.count, 1, name)
            XCTAssertEqual(entries.first?["type"] as? String, "command", name)
            XCTAssertEqual(entries.first?["command"] as? String, command, name)
            XCTAssertNil(entries.first?["timeout"], name)
            XCTAssertNil(entries.first?["async"], name)
        }
        // Every event but the permission request returns at once: ZCode has no asynchronous hooks.
        XCTAssertTrue(HookInstaller.events(.glm).dropFirst().allSatisfy { $0.opts.isEmpty && $0.matcher == nil && $0.args.isEmpty })
        // The file as it was is kept next to it.
        XCTAssertEqual(try String(contentsOf: config.appendingPathExtension("agents-notch-backup"), encoding: .utf8), original)

        // Written again, nothing doubles.
        let written = try String(contentsOf: config, encoding: .utf8)
        try inst.install(.glm)
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), written)
        // The person switches ZCode's hooks off: ours are written, but ZCode would not run them.
        var switched = hooks
        switched["enabled"] = false
        try JSONSerialization.data(withJSONObject: ["mcp": ["filesystem": [:]] as Rec, "hooks": switched]).write(to: config)
        XCTAssertFalse(inst.isInstalled(.glm))
        XCTAssertTrue(inst.hasManagedHook(.glm))
        try written.write(to: config, atomically: true, encoding: .utf8)

        // Removed: only ours, and the switch goes back where the person had it.
        try inst.uninstall(.glm)
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), original)
        XCTAssertFalse(inst.isInstalled(.glm))
        XCTAssertFalse(inst.hasManagedHook(.glm))

        // A file that cannot be read is left alone, never replaced.
        let junk = Data([0xFF, 0xFE, 0x00, 0x7B])
        try junk.write(to: config)
        var threw = false
        do { try inst.install(.glm) } catch { threw = true }
        XCTAssertTrue(threw)
        XCTAssertEqual(try Data(contentsOf: config), junk)
        XCTAssertFalse(inst.isInstalled(.glm))
        for text in [#"{"hooks": []}"#, #"{"hooks": {"events": []}}"#, "{"] {
            try text.write(to: config, atomically: true, encoding: .utf8)
            threw = false
            do { try inst.install(.glm) } catch { threw = true }
            XCTAssertTrue(threw, text)
            XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), text)
        }
    }

    /// ZCode's own switch: on for a person who had it on, off for one who had it off, gone where there was no file.
    func installerPutsTheSwitchBack() throws {
        func roundTrip(_ original: String?) throws {
            let home = try home()
            let inst = HookInstaller(home: home)
            let config = inst.file(.glm)
            // ZCode is on this Mac: it has a session store.
            let db = ConfigRoots(home: home).glmDatabase()
            try fm.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("sqlite".utf8).write(to: db)
            XCTAssertTrue(ConfigRoots(home: home).glmInstalled())
            if let original {
                try fm.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
                try original.write(to: config, atomically: true, encoding: .utf8)
            }
            XCTAssertEqual(inst.editHooks(install: true), 0)
            XCTAssertTrue(inst.isInstalled(.glm))
            XCTAssertEqual(inst.editHooks(install: false), 0)
            XCTAssertFalse(inst.isInstalled(.glm))
            XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), original ?? "{}\n")
        }
        // On before ours, with nothing else to run.
        try roundTrip("""
        {
          "hooks": {
            "enabled": true
          }
        }

        """)
        // Off before ours, and no events at all.
        try roundTrip("""
        {
          "theme": "dark",
          "hooks": {
            "enabled": false
          }
        }

        """)
        // ZCode without a hooks section.
        try roundTrip("""
        {
          "theme": "dark"
        }

        """)
        // No file before ours.
        try roundTrip(nil)

        // The backup outlives each installation. The person can change the switch between them.
        for initial in [true, false] {
            let home = try home()
            defer { try? fm.removeItem(at: home) }
            let inst = HookInstaller(home: home)
            let config = inst.file(.glm)
            try fm.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
            let other = ["type": "command", "command": "node other.js stop"]
            var backup: Data?
            for enabled: Bool? in [initial, !initial, nil] {
                var hooks: Rec = ["events": ["Stop": [["hooks": [other]]]]]
                hooks["enabled"] = enabled
                let original = try JSONSerialization.data(withJSONObject: ["hooks": hooks])
                if backup == nil { backup = original }
                try original.write(to: config)
                try inst.install(.glm)
                try inst.install(.glm)

                // Repair a partial installation without mistaking our enabled switch for the original.
                var installed = try XCTUnwrap(HookDecision.object(String(contentsOf: config, encoding: .utf8))?["hooks"] as? Rec)
                var events = try XCTUnwrap(installed["events"] as? Rec)
                events.removeValue(forKey: "PreToolUse")
                installed["events"] = events
                try JSONSerialization.data(withJSONObject: ["hooks": installed]).write(to: config)
                try HookInstaller(home: home).install(.glm)
                XCTAssertTrue(inst.isInstalled(.glm))
                if enabled == true {
                    installed["enabled"] = false
                    try JSONSerialization.data(withJSONObject: ["hooks": installed]).write(to: config)
                }
                try HookInstaller(home: home).uninstall(.glm)
                let restored = try XCTUnwrap(HookDecision.object(String(contentsOf: config, encoding: .utf8))?["hooks"] as? Rec)
                XCTAssertEqual(restored["enabled"] as? Bool, enabled)
                XCTAssertTrue(NSDictionary(dictionary: restored).isEqual(to: hooks))
                XCTAssertEqual(try Data(contentsOf: config.appendingPathExtension("agents-notch-backup")), backup)
            }
        }
        try retryZCodeRemoval()
    }

    private func retryZCodeRemoval() throws {
        let home = try home()
        defer { try? fm.removeItem(at: home) }
        let inst = HookInstaller(home: home)
        let config = inst.file(.glm)
        let target = home.appendingPathComponent("dotfiles.json")
        try fm.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: config, withDestinationURL: target)
        let on = "{\n  \"hooks\": {\n    \"enabled\": true\n  }\n}\n"
        let off = on.replacingOccurrences(of: "true", with: "false")
        try on.write(to: target, atomically: true, encoding: .utf8)
        try inst.install(.glm)
        try inst.uninstall(.glm)
        try off.write(to: target, atomically: true, encoding: .utf8)
        try inst.install(.glm)
        let installed = try Data(contentsOf: target)
        try Data("{".utf8).write(to: target)

        let custom = HookInstaller(home: home, environment: ["ZCODE_STORAGE_DIR": "~/elsewhere"])
        try fm.createDirectory(at: custom.file(.glm).deletingLastPathComponent(), withIntermediateDirectories: true)
        try on.write(to: custom.file(.glm), atomically: true, encoding: .utf8)
        try custom.install(.glm)
        do {
            try inst.uninstall(.glm)
            XCTFail("unreadable config should keep its saved switch for retry")
        } catch { }
        XCTAssertEqual(try String(contentsOf: custom.file(.glm), encoding: .utf8), on)
        try installed.write(to: target)
        try inst.uninstall(.glm)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), off)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: config.path), target.path)

        // A pre-existing managed file only has the first backup. Repair should still use that backup.
        try (installed + Data("\n".utf8)).write(to: target)
        try off.write(to: target.appendingPathExtension("agents-notch-backup"), atomically: true, encoding: .utf8)
        try inst.install(.glm)
        try inst.uninstall(.glm)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), off)

        // A broken state record must never leave newly enabled hooks behind.
        let record = inst.helper.deletingLastPathComponent().appendingPathComponent("zcode-switches.json")
        XCTAssertFalse(fm.fileExists(atPath: record.path))
        try Data("{".utf8).write(to: record)
        do {
            try inst.install(.glm)
            XCTFail("installed without recording the switch")
        } catch { }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), off)
    }

    /// ZCode, which not every Mac has, is left alone until it is there.
    func installerLeavesAnAbsentZCodeAlone() throws {
        let home = try home()
        let inst = HookInstaller(home: home)
        defer { unsetenv("ZCODE_STORAGE_DIR") }
        XCTAssertFalse(ConfigRoots(home: home).glmInstalled())
        XCTAssertFalse(inst.zcodeInstalled())
        XCTAssertEqual(inst.editHooks(install: true), 0)
        XCTAssertEqual(inst.editHooks(install: false), 0)
        XCTAssertFalse(fm.fileExists(atPath: home.appendingPathComponent(".zcode").path))

        // Hooks written under another ZCode folder come out of it too, after the variable that named it is gone.
        let custom = home.appendingPathComponent("elsewhere")
        setenv("ZCODE_STORAGE_DIR", custom.path, 1)
        try FileManager.default.createDirectory(at: inst.file(.glm).deletingLastPathComponent(), withIntermediateDirectories: true)
        try inst.install(.glm)
        XCTAssertTrue(inst.isInstalled(.glm))
        XCTAssertTrue(HookInstaller(home: home).zcodeInstalled())
        unsetenv("ZCODE_STORAGE_DIR")
        XCTAssertFalse(inst.isInstalled(.glm))
        XCTAssertEqual(inst.editHooks(install: false), 0)
        XCTAssertEqual(try String(contentsOf: custom.appendingPathComponent("cli/config.json"), encoding: .utf8), "{}\n")
    }

    /// The event as ZCode sends it, and the reply it reads.
    func hookEventFromZCode() throws {
        let payload: [String: Any] = ["hook_event_name": "PermissionRequest", "session_id": "sess_abc", "cwd": "/work/alpha",
            "tool_name": "Bash", "tool_input": ["command": "rm -rf dist"], "tool_use_id": "call_9", "permission_mode": "build",
            "agent_type": "general-purpose", "transcript_path": "/tmp/zcode-hook-1/transcript.jsonl"]
        let event = try XCTUnwrap(HookEvent(vendor: .glm, payload: payload))
        XCTAssertEqual(event.vendor, .glm)
        XCTAssertTrue(event.isPermission)
        XCTAssertTrue(event.waitsForAnswer)
        XCTAssertEqual(event.agentKey, "sess_abc")
        XCTAssertEqual(event.tool, "Bash")
        XCTAssertEqual(event.toolUseID, "call_9")
        XCTAssertEqual(event.full, "rm -rf dist")
        XCTAssertEqual(event.askLine, Loc.t("allow: ", "разрешить: ") + "Bash · rm -rf dist")
        XCTAssertTrue(event.isRisky)
        XCTAssertTrue(event.needsClick)
        XCTAssertNil(AlwaysRule.suggest(for: event))
        // A question is answered in ZCode's window: the notch does not hold it.
        let question = try XCTUnwrap(HookEvent(vendor: .glm, payload: ["hook_event_name": "PreToolUse", "session_id": "sess_abc",
            "tool_name": "AskUserQuestion", "tool_use_id": "call_10", "permission_mode": "build",
            "tool_input": ["questions": [["question": "Which?", "options": [["label": "A"]]]]]]))
        XCTAssertTrue(question.answeredElsewhere)
        XCTAssertFalse(question.isQuestion)
        XCTAssertFalse(question.waitsForAnswer)

        // What ZCode reads back is the shape of Claude Code's reply.
        func specific(_ decision: HookDecision) throws -> Rec? {
            let text = try XCTUnwrap(HookReply.helperStdout(event: event, name: "PermissionRequest", decision: decision))
            return (try XCTUnwrap(HookDecision.object(text)))["hookSpecificOutput"] as? Rec
        }
        let allow = try specific(.allow)
        XCTAssertEqual(allow?["hookEventName"] as? String, "PermissionRequest")
        XCTAssertEqual((allow?["decision"] as? Rec)?["behavior"] as? String, "allow")
        XCTAssertEqual((try specific(.deny)?["decision"] as? Rec)?["behavior"] as? String, "deny")
        XCTAssertNil((try specific(.deny)?["decision"] as? Rec)?["updatedInput"])
        XCTAssertNil(HookReply.helperStdout(event: event, name: "PermissionRequest", decision: .pass))
        let after = try XCTUnwrap(HookEvent(vendor: .glm, payload: ["session_id": "sess_abc", "hook_event_name": "PostToolUse",
                                                                    "tool_name": "Bash", "tool_use_id": "call_9"]))
        XCTAssertNil(HookReply.helperStdout(event: after, name: "PostToolUse", decision: .allow))

        // The whole way: ZCode's helper, the socket, a click, the decision back.
        let server = HookServer(path: "/tmp/notch-glm-\(UUID().uuidString.prefix(8)).sock")
        let got = DispatchSemaphore(value: 0)
        let tickets = Box<[Int]>([])
        server.onEvent = { e, ticket in
            XCTAssertEqual(e.vendor, .glm)
            if let ticket { tickets.value.append(ticket) }
            got.signal()
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        XCTAssertNil(HookClient.send(vendor: .glm, payload: body, wait: 1, path: server.path))
        try server.start()
        defer { server.stop() }
        let answer = Box<HookDecision?>(nil), done = DispatchSemaphore(value: 0), path = server.path
        Thread.detachNewThread {
            answer.value = HookClient.send(vendor: .glm, payload: body, wait: 3, path: path, pathCheck: { _ in true })
            done.signal()
        }
        XCTAssertTrue(got.wait(timeout: .now() + 2) == .success)
        // The answer names the very tool call it is for; ZCode sends its id as `tool_use_id`.
        let ticket = try XCTUnwrap(tickets.value.first)
        server.answer(ticket, .allow)
        XCTAssertTrue(done.wait(timeout: .now() + 1) != .success, "an answer without the call's id is not sent")
        server.answer(ticket, .allow, toolUseID: "call_9")
        XCTAssertTrue(done.wait(timeout: .now() + 2) == .success)
        XCTAssertEqual(answer.value, .allow)
        // A plain event returns at once and asks nothing.
        server.onEvent = { e, _ in XCTAssertEqual(e.vendor, .glm); got.signal() }
        let quick = Data(#"{"session_id":"sess_abc","hook_event_name":"UserPromptSubmit"}"#.utf8)
        XCTAssertNil(HookClient.send(vendor: .glm, payload: quick, wait: 0, path: path, pathCheck: { _ in true }))
        XCTAssertTrue(got.wait(timeout: .now() + 2) == .success)
    }

    // MARK: naming

    /// The third vendor everywhere a name, a shape or a count stands for it.
    func thirdVendorEverywhere() throws {
        XCTAssertEqual(Vendor.allCases, [.claude, .codex, .glm])
        XCTAssertEqual(Vendor.glm.title, "GLM")
        XCTAssertEqual(Vendor(rawValue: "glm"), .glm)
        for (model, light) in [("GLM-5.4", false), ("glm-4.5-air", true), ("GLM-4.5-Flash", true), ("zai-glm-5", false)] {
            let agent = Agent(id: model, vendor: .glm, title: "t", model: model, state: .working, project: "p")
            XCTAssertEqual(agent.isLight, light, model)
            XCTAssertEqual(agent.shortModel, "glm", model)
        }
        XCTAssertTrue(ListFilter().shows(.glm))
        XCTAssertFalse(ListFilter(glm: false).includes(vendor: .glm, project: "p", cwd: nil))
        XCTAssertTrue(ListFilter(glm: false).includes(vendor: .codex, project: "p", cwd: nil))

        // Icons chosen per vendor; settings saved before GLM keep their choices and give GLM «Авто».
        let old = try JSONDecoder().decode(VendorIconPrefs.self, from: Data(#"{"claude":"letters","codex":"sf:bolt.fill"}"#.utf8))
        XCTAssertEqual(old[.glm], .auto)
        XCTAssertEqual(old[.claude], .builtIn(.letters))
        XCTAssertEqual(old[.codex], .symbol("bolt.fill"))
        var prefs = VendorIconPrefs()
        prefs[.glm] = .builtIn(.letters)
        XCTAssertEqual(try JSONDecoder().decode(VendorIconPrefs.self, from: JSONEncoder().encode(prefs)), prefs)
        XCTAssertEqual(AppIcon.bundleID(.glm), "dev.zcode.app")

        // The wing counts GLM agents on their own.
        var crowd = (0..<7).map { Agent(id: "g\($0)", vendor: .glm, title: "g", model: "GLM-5.4", state: .working, project: "repo") }
        crowd += [Agent(id: "c", vendor: .claude, title: "c", state: .working, project: "repo"),
                  Agent(id: "x", vendor: .codex, title: "x", state: .waiting, project: "repo")]
        let layout = Wing.layout(Tree.build(crowd), cramped: true)
        XCTAssertTrue(layout.collapsed)
        guard case let .counters(letter, counts, exceptions) = layout.groups.first, layout.groups.count == 1
        else { return XCTFail("\(layout.groups)") }
        XCTAssertNil(letter)
        XCTAssertEqual(counts, [.glm: 7, .claude: 1])
        XCTAssertEqual(exceptions.map(\.state), [.waiting])
        XCTAssertEqual(Fixtures.agents("glm")?.filter { $0.vendor == .glm }.count, 4)

        // ZCode's folder, read through the same variable ZCode itself reads.
        let home = try home()
        let roots = ConfigRoots(home: home, environment: ["ZCODE_STORAGE_DIR": "~/custom config///"])
        XCTAssertEqual(roots.root(.glm), home.appendingPathComponent("custom config").standardizedFileURL)
        XCTAssertEqual(roots.glmHooksFile().path, home.appendingPathComponent("custom config/cli/config.json").path)
        XCTAssertEqual(roots.glmDatabase().path, home.appendingPathComponent("custom config/cli/db/db.sqlite").path)
        XCTAssertEqual(HookInstaller(home: home).file(.glm).path, home.appendingPathComponent(".zcode/cli/config.json").path)
        var seen: [String] = []
        XCTAssertFalse(roots.glmInstalled(exists: { seen.append($0); return false }))
        XCTAssertEqual(seen, [roots.glmDatabase().path, roots.glmHooksFile().path])
        XCTAssertTrue(roots.glmInstalled(exists: { $0.hasSuffix("config.json") }))

        // Open: ZCode on the session's folder, then the folder itself.
        let store = try Store()
        let list = agents(store.read())
        let plan = JumpResolver.plan(agent: try XCTUnwrap(list["s-working"]), home: store.home)
        XCTAssertEqual(plan.targets, [.zcodeApp(try XCTUnwrap(JumpResolver.zcodeURL("/work/alpha"))), .folder("/work/alpha")])
        XCTAssertNil(plan.resumeCommand)
        XCTAssertFalse(plan.terminalOrigin)
        XCTAssertEqual(JumpResolver.plan(agent: try XCTUnwrap(list["s-draft"]), home: store.home).targets, [.folder(store.home.path)])
        let url = try XCTUnwrap(JumpResolver.zcodeURL("/work/a b"))
        XCTAssertEqual(url.scheme, "zcode")
        XCTAssertEqual(url.host, "workspace")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "/work/a b")

        // The connection report ends the GLM line with what was read of the store.
        Loc.forced = .en
        defer { Loc.forced = .ru }
        let report = ConnectionReport.doctor(installer: HookInstaller(home: store.home), sessions: store.sessions)
        XCTAssertTrue(report.contains("glm: config written: no; helper alive: no; first hook received: no; ZCode sessions: ok, 18 session(s)"), report)
        XCTAssertTrue(report.contains("codex: config written: no; helper alive: no; first hook received: no; Codex waits for trust: no"), report)
        XCTAssertEqual(report.split(separator: "\n").filter { $0.contains(": config written:") }.count, 3)
    }

    // MARK: support

    private func home() throws -> URL {
        let home = fm.temporaryDirectory.appendingPathComponent("notch-glm-home-" + UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    private func project(_ cwd: String?) -> String { cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "-" }

    private func agents(_ logs: [SessionLog], now: Double = Store.now) -> [String: Agent] {
        Dictionary(logs.compactMap { $0.agent(now: now, finishedRetention: 1_800, project: { project($0) }) }.map { ($0.id, $0) },
                   uniquingKeysWith: { a, _ in a })
    }

    /// A temporary home with ZCode's session store, built from the fixture. The connection stays open so a check can move a session on.
    private final class Store {
        /// The fixture's clock: 2026-10-15T09:00:00Z.
        static let now: Double = 1_792_069_200
        let home: URL
        let file: URL
        let sessions: GLMSessions
        private var db: OpaquePointer?

        init(store: Bool = true) throws {
            home = FileManager.default.temporaryDirectory.appendingPathComponent("notch-glm-" + UUID().uuidString)
            file = home.appendingPathComponent(".zcode/cli/db/db.sqlite")
            sessions = GLMSessions(home: home)
            guard store else { return }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try open()
            try run("PRAGMA journal_mode = WAL")
            try run(fixture)
        }

        deinit {
            close()
            try? FileManager.default.removeItem(at: home)
        }

        /// The fixture with its clock and home filled in. `__NOW__ - 5000` becomes a plain number, inside JSON as well.
        var fixture: String {
            get throws {
                let sql = try String(contentsOfFile: "Tests/Fixtures/zcode/schema.sql", encoding: .utf8)
                let now = Int64(Self.now * 1000)
                var text = ""
                var rest = Substring(sql)
                while let range = rest.range(of: "__NOW__") {
                    text.append(contentsOf: rest[..<range.lowerBound])
                    var tail = rest[range.upperBound...]
                    var value = now
                    if tail.hasPrefix(" - ") {
                        let digits = tail.dropFirst(3).prefix { $0.isNumber }
                        value -= Int64(digits) ?? 0
                        tail = tail.dropFirst(3 + digits.count)
                    }
                    text += String(value)
                    rest = tail
                }
                return (text + rest).replacingOccurrences(of: "__HOME__", with: home.path)
            }
        }

        func open() throws {
            guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
                if let db { sqlite3_close(db) }
                self.db = nil
                throw POSIXError(.EIO, userInfo: [NSLocalizedDescriptionKey: "cannot open the fixture store"])
            }
        }

        func close() {
            if let db { sqlite3_close(db) }
            db = nil
        }

        func run(_ sql: String) throws {
            var message: UnsafeMutablePointer<CChar>?
            guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
                let text = message.map { String(cString: $0) } ?? "sqlite error"
                sqlite3_free(message)
                throw POSIXError(.EIO, userInfo: [NSLocalizedDescriptionKey: text])
            }
        }

        func read(_ sessions: GLMSessions? = nil, now: Double = Store.now, changed: Bool = true) -> [SessionLog] {
            (sessions ?? self.sessions).poll(now: now, window: 3_600, changed: changed)
        }

        func metadata(_ parent: String, _ agent: String, _ object: [String: Any]) throws {
            let file = home.appendingPathComponent(".zcode/cli/agents/\(parent)/\(agent)/metadata.json")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: object).write(to: file)
        }
    }
}
