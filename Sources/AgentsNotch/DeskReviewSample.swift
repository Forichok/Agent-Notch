import Foundation
import NotchCore

/// Disposable logs exercise the same background reader as a live desk.
@MainActor
enum DeskReviewSample {
    static let path = "/Projects/atlas/ios/Routes/OfflineStore.swift"
    static let test = "swift test --filter OfflineRouteTests"

    static func load(_ store: Store, folder: URL) throws -> [Agent] {
        try load(store, folder: folder, multiple: false)
    }

    static func loadMultiple(_ store: Store, folder: URL) throws -> [Agent] {
        try load(store, folder: folder, multiple: true)
    }

    private static func load(_ store: Store, folder: URL, multiple: Bool) throws -> [Agent] {
        let log = folder.appendingPathComponent("routes.jsonl")
        let other = folder.appendingPathComponent("tiles.jsonl")
        let repeatLog = folder.appendingPathComponent("verify.jsonl")
        let cwd = "/Projects/atlas/ios"
        let cache = cwd + "/Routes/TileCache.swift"
        let calendar = Calendar.current
        let today = Date()
        let start = calendar.date(bySettingHour: 14, minute: 0, second: 0, of: today) ?? today
        func stamp(_ offset: Double) -> String { (start + offset).ISO8601Format() }
        func item(_ offset: Double, _ value: Rec) -> Rec {
            ["type": "event_msg", "timestamp": stamp(offset), "payload": ["type": "item_completed", "item": value]]
        }
        func write(_ records: [Rec], to url: URL) throws {
            var data = Data()
            for record in records { data.append(try JSONSerialization.data(withJSONObject: record)); data.append(10) }
            try data.write(to: url, options: .withoutOverwriting)
        }
        var updates = [path: ["type": "update", "unified_diff": "@@ -1 +1 @@\n-return nil\n+return cache[id]"]]
        if multiple { updates[cache] = ["type": "update", "unified_diff": "@@ -1 +1 @@\n-return nil\n+return tiles[id]"] }
        var original: Rec = ["type": "CommandExecution", "id": "test", "status": "completed",
                             "command": ["/bin/zsh", "-lc", test], "exit_code": 0]
        if multiple { original["cwd"] = cwd }
        try write([
            item(30, ["type": "FileChange", "id": "patch", "status": "completed", "changes": updates]),
            item(120, original),
            item(123, ["type": "CommandExecution", "id": "status", "status": "completed",
                       "command": ["/bin/zsh", "-lc", "git status --short"], "exit_code": 0])
        ], to: log)
        func edit(_ file: String, id: String, at: Double, from: String, to: String) -> [Rec] {
            [["type": "assistant", "timestamp": stamp(at), "cwd": cwd, "message": ["content": [[
                "type": "tool_use", "name": "Edit", "id": id, "input": [
                    "file_path": file, "old_string": from, "new_string": to]]]]],
             ["type": "user", "timestamp": stamp(at + 10), "message": ["content": [[
                "type": "tool_result", "tool_use_id": id, "is_error": false, "content": "Updated"]]]]]
        }
        var edits = edit(path, id: "edit", at: 350, from: "return cache[id]", to: "return cache.route(id)")
        if multiple {
            edits += edit(cache, id: "edit-cache", at: 430, from: "return tiles[id]", to: "return tiles.cached(id)")
            let args = try JSONSerialization.data(withJSONObject: ["cmd": test, "workdir": cwd])
            try write([
                ["type": "response_item", "timestamp": stamp(389), "payload": ["type": "function_call", "name": "exec_command",
                    "call_id": "repeat", "arguments": String(decoding: args, as: UTF8.self)]],
                ["type": "event_msg", "timestamp": stamp(421), "payload": ["type": "exec_command_end",
                    "call_id": "repeat", "exit_code": 0]]
            ], to: repeatLog)
        }
        try write(edits, to: other)

        var agents = [
            Agent(id: "routes", vendor: .codex, title: Loc.t("Offline routes", "Маршруты без сети"),
                  state: .working, project: "Atlas", cwd: cwd, logPath: log.path, branch: "feat/offline"),
            Agent(id: "tiles", vendor: .claude, title: Loc.t("Map cache", "Кэш карты"),
                  state: .working, project: "Atlas", cwd: cwd, logPath: other.path, branch: "feat/offline")
        ]
        if multiple {
            agents.append(Agent(id: "verify", vendor: .codex, title: Loc.t("Offline test run", "Тест маршрутов"),
                                state: .working, project: "Atlas QA", cwd: cwd, logPath: repeatLog.path, branch: "feat/offline"))
        }
        func observe(_ time: Double) {
            let observation = start + time
            // WorkDesk publishes at the later of the sample time and the reader's wall clock.
            let activity = max(observation, Date()).timeIntervalSince1970
            for i in agents.indices { agents[i].lastAt = activity }
            store.useFixture(agents)
            store.desk.sync(store.deskProjects, settings: store.settings, now: observation)
        }
        // Both completions start in the reader queue together, without an earlier live scan.
        observe(0)
        agents[0].state = .done
        observe(125)
        agents[1].state = .done
        store.desk.start(store)
        observe(multiple ? 445 : 365)
        return agents
    }
}
