import Foundation

extension DetailState {
    private static let execOutputPrefix = #"\A(?:Chunk ID: [^\r\n]+\r?\n)?(?:Wall time: [0-9.]+ seconds\r?\n)?"#
    private static let execExitHeader = execOutputPrefix
        + #"(?:Process exited with code |Exit code: )(-?\d+)\r?\n(?:Original token count: \d+\r?\n)?(?:Final output|Output):(?:\r?\n|\z)"#
    private static let execSessionHeader = execOutputPrefix + #"Process running with session ID (\d+)(?:\r?\n|\z)"#

    private static func codexFailed(_ payload: Rec) -> Bool {
        ["failed", "declined"].contains(payload["status"] as? String)
    }

    static func session(in value: Rec, text: String) -> String? {
        sessionKey(value["session_id"]) ?? sessionKey((value["metadata"] as? Rec)?["session_id"])
            ?? text.firstMatch(execSessionHeader)
    }

    mutating func codex(_ r: Rec, turn: String? = nil) {
        if let type = r["type"] as? String, type.hasPrefix("item.") || type.hasPrefix("turn.") || type == "error" {
            codexExec(r)
            return
        }
        let p = r["payload"] as? Rec ?? [:]
        let kind = p["type"] as? String ?? ""
        if r["type"] as? String == "event_msg" {
            if kind == "item_completed", let item = p["item"] as? Rec {
                if let current = turn ?? log.codexTurnId, let owner = p["turn_id"] as? String, owner != current { return }
                completedDesktopItem(item, event: p, at: r["timestamp"])
                return
            }
            if kind == "error" || kind == "stream_error" {
                if let text = p["message"] as? String { error(text) }
            }
            if kind == "agent_message", let text = p["message"] as? String { message(text) }
            if kind == "exec_command_end" {
                let ok: Bool? = Self.codexFailed(p) ? false : Self.integer(p["exit_code"]).map { $0 == 0 }
                result(p["call_id"] as? String, ok: ok,
                       text: p["aggregated_output"] as? String ?? p["output"] as? String,
                       at: r["timestamp"], native: true)
            }
            if kind == "patch_apply_end", let id = p["call_id"] as? String {
                let success = Self.boolean(p["success"])
                if Self.codexFailed(p) || success == false {
                    result(id, ok: false, text: p["stderr"] as? String ?? Self.eventError(p))
                } else if success == true {
                    confirmFiles(id, at: r["timestamp"])
                }
            }
            return
        }
        guard r["type"] as? String == "response_item" else { return }
        if kind == "web_search_call" {
            let id = p["id"] as? String
            activity(id, Self.webCommand(p), r["timestamp"])
            let status = p["status"] as? String
            result(id, ok: status == "completed" ? true : status == "failed" ? false : nil,
                   text: Self.eventError(p))
            return
        }
        if kind == "message", p["role"] as? String == "assistant" {
            let text = (p["content"] as? [Rec] ?? []).filter { $0["type"] as? String == "output_text" }
                .compactMap { $0["text"] as? String }.joined(separator: "\n")
            message(text)
        }
        if kind == "agent_message" {
            if let text = Self.text(p["content"]) { message(text) }
        }
        if kind == "function_call_output" || kind == "custom_tool_call_output" {
            let id = p["call_id"] as? String
            if let id, let paths = desktopFilePaths.removeValue(forKey: id) {
                for path in paths { desktopFileCalls[path]?.remove(id) }
            }
            let output = p["output"]
            let text = Self.text(output) ?? ""
            let obj = output as? Rec ?? Self.args(text)
            let metadata = obj["metadata"] as? Rec ?? [:]
            let session = Self.session(in: obj, text: text)
            if let session, let id, let i = commandIds[id], !desktop.confirmed.contains(i) { sessions[session] = i }
            var processes = Set([session].compactMap { $0 })
            if let blocks = output as? [Rec], blocks.count > 1 {
                // Each text block may be a separate tool result. Never look for IDs inside stdout.
                for block in blocks {
                    guard let text = block["text"] as? String else { continue }
                    if let id = Self.session(in: Self.args(text), text: text) { processes.insert(id) }
                }
            }
            if desktop.close(id, at: LogText.time(r["timestamp"]), commands: detail.commands, processes: processes) { return }
            let code = Self.integer(obj["exit_code"] ?? metadata["exit_code"])
                ?? text.firstMatch(Self.execExitHeader).flatMap(Int.init)
            let failed = Self.codexFailed(p) || Self.codexFailed(obj) || Self.codexFailed(metadata)
            let ok: Bool? = failed ? false : session == nil ? code.map { $0 == 0 } : nil
            let errorText = obj["output"] as? String ?? text.components(separatedBy: "Output:\n").last ?? text
            let timestamp = kind == "function_call_output" ? r["timestamp"] : nil
            result(id, ok: ok, text: errorText, at: timestamp)
            if kind == "function_call_output", ok == true { confirmFiles(id, at: timestamp) }
            return
        }
        guard kind.hasSuffix("_call") else { return }
        let rawName = p["name"] as? String ?? (kind == "local_shell_call" ? "shell" : "")
        let name = rawName.split(separator: ".").last.map(String.init) ?? rawName
        let input = p["arguments"] ?? p["input"]
        let args = Self.args(input)
        let id = p["call_id"] as? String ?? p["id"] as? String
        fileCallId = id
        fileAt = LogText.time(r["timestamp"])
        let start = (commands: detail.commands.count, files: fileEvents.count)
        switch name {
        case "exec":
            codeCalls(input as? String ?? "", id: id, at: r["timestamp"])
        case "write_stdin":
            if let session = Self.sessionKey(args["session_id"]), let i = sessions[session], let id { commandIds[id] = i }
        case "update_plan":
            if let plan = args["plan"] as? [Rec] {
                detail.plan = plan.compactMap {
                    guard let text = $0["step"] as? String else { return nil }
                    return PlanItem(text: text, status: PlanStatus(logValue: $0["status"] as? String))
                }
            }
        case "apply_patch":
            if let patch = args["patch"] as? String ?? args["input"] as? String ?? input as? String { self.patch(patch) }
        case "exec_command", "shell", "shell_command":
            let action = p["action"] as? Rec ?? args
            let literal = action["cmd"] as? String ?? action["command"] as? String
            let cmd = literal ?? (action["command"] as? [String])?.joined(separator: " ")
            command(id, cmd, r["timestamp"], executionDirectory: literal == nil ? nil : Self.executionDirectory(action))
        default: break
        }
        let files = start.files..<fileEvents.count
        if let id, !files.isEmpty {
            let paths = Set(files.map { fileEvents[$0].1.path })
            desktopFilePaths[id] = paths
            for path in paths { desktopFileCalls[path, default: []].insert(id) }
        }
        desktop.record(id, wrapper: name == "exec", at: fileAt, commands: start.commands..<detail.commands.count, files: files)
    }

    mutating func patch(_ text: String) {
        var path: String?
        var added = 0, removed = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if ["*** Update File: ", "*** Add File: ", "*** Delete File: "].contains(where: { line.hasPrefix($0) }) {
                file(path, added: added, removed: removed)
                path = line.components(separatedBy: ": ").dropFirst().joined(separator: ": ")
                added = 0; removed = 0
            } else if line == "*** End Patch" {
                file(path, added: added, removed: removed); path = nil
            } else if path != nil {
                if line.hasPrefix("+") { added += 1 }
                if line.hasPrefix("-") { removed += 1 }
            }
        }
        file(path, added: added, removed: removed)
    }
}
