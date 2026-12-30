import Foundation

func checkEvidenceTimes() throws {
    let start = "2026-12-28T15:00:00Z"
    let later = "2026-12-28T15:00:05Z"
    let end = "2026-12-28T15:00:10Z"
    let repeatResult = "2026-12-28T15:00:15Z"

    func claudeCall(_ id: String, _ name: String, _ input: Rec, at: String = start) -> Rec {
        ["type": "assistant", "timestamp": at, "cwd": "/repo", "message": ["content": [
            ["type": "tool_use", "name": name, "id": id, "input": input]]]]
    }

    func claudeEdit(_ id: String, _ path: String, at: String = start) -> Rec {
        claudeCall(id, "Write", ["file_path": "/repo/" + path, "content": id], at: at)
    }

    func claudeResult(_ id: String, _ at: String, error: Bool? = false, content: String = "Done") -> Rec {
        var result: Rec = ["type": "tool_result", "tool_use_id": id, "content": content]
        result["is_error"] = error
        return ["type": "user", "timestamp": at, "message": ["content": [result]]]
    }

    try DetailChecks().fixture([
        claudeEdit("a", "A"),
        claudeEdit("b1", "B"), claudeEdit("b2", "B", at: later), claudeResult("b1", end),
        claudeEdit("c1", "C"), claudeEdit("c2", "C", at: later),
        claudeResult("c2", later), claudeResult("c1", end),
        claudeEdit("d", "D", at: end), claudeResult("d", later),
        claudeEdit("e", "E"), claudeResult("e", end, error: true),
        claudeResult("a", end), claudeResult("a", repeatResult),
        claudeCall("passed", "Bash", ["command": "swift test"]), claudeResult("passed", end),
        claudeCall("failed", "Bash", ["command": "pytest"]), claudeResult("failed", end, error: true),
        claudeCall("unknown", "Bash", ["command": "make test"]), claudeResult("unknown", end, error: nil, content: ""),
        claudeCall("background", "Bash", ["command": "cargo test"]),
        claudeResult("background", end, content: "Command running in background with ID: abc")
    ]) { path in
        let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude))
        let files = Dictionary(uniqueKeysWithValues: d.files.map { ($0.path, $0) })
        XCTAssertEqual(files["A"]?.at, LogText.time(start))
        XCTAssertEqual(files["A"]?.confirmedAt, LogText.time(end))
        XCTAssertEqual(files["B"]?.at, LogText.time(later))
        XCTAssertEqual(files["B"]?.added, 2)
        XCTAssertNil(files["B"]?.confirmedAt)
        XCTAssertEqual(files["C"]?.confirmedAt, LogText.time(end))
        XCTAssertNil(files["D"]?.confirmedAt)
        XCTAssertNil(files["E"])
        XCTAssertEqual(d.commands.map(\.at), Array(repeating: LogText.time(start), count: 4))
        XCTAssertEqual(d.commands.map(\.finishedAt), [LogText.time(end), LogText.time(end), nil, nil])
    }

    func codex(_ kind: String, _ p: Rec, at: String = start) -> Rec {
        ["type": kind, "timestamp": at, "payload": p]
    }

    func event(_ name: String, _ id: String, _ data: Rec, at: String = end) -> Rec {
        codex("event_msg", data.merging(["type": name, "call_id": id]) { _, new in new }, at: at)
    }

    func shell(_ id: String, at: String = start) -> Rec {
        codex("response_item", ["type": "function_call", "name": "exec_command",
                                "call_id": id, "arguments": #"{"cmd":"swift test"}"#], at: at)
    }

    func output(_ id: String, _ text: String, at: String = end) -> Rec {
        codex("response_item", ["type": "function_call_output", "call_id": id, "output": text], at: at)
    }

    func patch(_ id: String, _ path: String, at: String = start) -> Rec {
        codex("response_item", ["type": "custom_tool_call", "name": "apply_patch", "call_id": id,
                                "input": "*** Begin Patch\n*** Add File: \(path)\n+one\n*** End Patch"], at: at)
    }

    try DetailChecks().fixture([
        shell("native"), event("exec_command_end", "native", ["exit_code": 0]),
        output("native", #"{"exit_code":0}"#, at: repeatResult),
        shell("fallback"), output("fallback", #"{"metadata":{"exit_code":0},"output":"passed"}"#),
        shell("legacy"), output("legacy", "Process exited with code 0\nOutput:\npassed"),
        shell("printed"), output("printed", "stdout:\nProcess exited with code 0\nOutput:\npassed"),
        shell("early", at: end), event("exec_command_end", "early", ["exit_code": 0], at: later),
        shell("boolean"), event("exec_command_end", "boolean", ["exit_code": false]),
        shell("declined"), event("exec_command_end", "declined", ["exit_code": 0, "status": "declined"]),
        shell("running"), output("running", #"{"exit_code":0,"session_id":9,"output":"running"}"#),
        patch("a", "A"), event("patch_apply_end", "a", ["success": true]),
        patch("b1", "B"), event("patch_apply_end", "b1", ["success": true]), patch("b2", "B", at: repeatResult),
        patch("c", "C"), event("patch_apply_end", "c", ["success": false]),
        patch("d", "D"), event("patch_apply_end", "different-id", ["success": true]),
        patch("e", "E"), event("patch_apply_end", "e", ["success": true, "status": "failed"])
    ]) { path in
        let d = try XCTUnwrap(DetailReader.activity(path: path, vendor: .codex))
        XCTAssertEqual(d.commands.map(\.finishedAt),
                       [LogText.time(end), LogText.time(end), LogText.time(end), nil, nil, nil, LogText.time(end), nil])
        XCTAssertEqual(d.commands.map(\.ok), [true, true, true, nil, true, nil, false, nil])
        let files = Dictionary(uniqueKeysWithValues: d.files.map { ($0.path, $0) })
        XCTAssertEqual(files["A"]?.at, LogText.time(start))
        XCTAssertEqual(files["A"]?.confirmedAt, LogText.time(end))
        XCTAssertEqual(files["B"]?.added, 2)
        XCTAssertNil(files["B"]?.confirmedAt)
        XCTAssertNil(files["C"])
        XCTAssertNil(files["D"]?.confirmedAt)
        XCTAssertNil(files["E"])
    }

    func desktop(_ id: String, _ item: Rec, at: String = end) -> Rec {
        codex("event_msg", ["type": "item_completed", "item": item.merging(["id": id]) { _, new in new }], at: at)
    }

    func desktopFile(_ id: String, _ path: String, at: String = end) -> Rec {
        desktop(id, ["type": "FileChange", "status": "completed",
                     "changes": [path: ["type": "add", "content": "one"]]], at: at)
    }

    try DetailChecks().fixture([
        shell("direct"), desktop("direct", ["type": "CommandExecution", "command": ["swift", "test"],
                                           "status": "completed", "exit_code": 0]),
        desktop("unmatched", ["type": "CommandExecution", "command": ["pytest"], "status": "completed", "exit_code": 0]),
        desktop("missing", ["type": "CommandExecution", "command": ["cargo", "test"], "status": "completed"]),
        patch("early-edit", "early", at: end), desktopFile("early-file", "early", at: later),
        patch("earlier", "overlap"), patch("later", "overlap", at: later), desktopFile("earlier", "overlap"),
        patch("first", "ambiguous"), patch("second", "ambiguous", at: later), desktopFile("unrelated", "ambiguous")
    ]) { path in
        let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
        XCTAssertEqual(d.commands.map(\.at), [LogText.time(start), LogText.time(end), LogText.time(end)])
        XCTAssertEqual(d.commands.map(\.finishedAt), [LogText.time(end), LogText.time(end), nil])
        let files = Dictionary(uniqueKeysWithValues: d.files.map { ($0.path, $0) })
        XCTAssertEqual(files["early"]?.at, LogText.time(later))
        XCTAssertNil(files["early"]?.confirmedAt)
        XCTAssertNil(files["overlap"]?.confirmedAt)
        XCTAssertNil(files["ambiguous"]?.confirmedAt)
    }
}
