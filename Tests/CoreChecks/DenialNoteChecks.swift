import Foundation

func checkDenialNotes() throws {
    let message = "Не меняй \"cache\".\nUse the existing adapter."
    for vendor in [Vendor.claude, .codex] {
        let event = HookEvent(vendor: vendor, name: "PermissionRequest", sessionId: "note",
                              tool: vendor == .claude ? "Bash" : "shell")
        XCTAssertTrue(event.supportsDenialNote)
        XCTAssertNil(event.denial(with: " \n   "))
        XCTAssertNil(event.denial(with: String(repeating: "🌊", count: 2000)))
        let decision = try XCTUnwrap(event.denial(with: " \n" + message + " "))
        XCTAssertEqual(decision, .denyWith(message: message))
        let json = try XCTUnwrap(HookReply.stdout(event: event.name, tool: event.tool, decision: decision))
        let output = HookDecision.object(json)?["hookSpecificOutput"] as? Rec
        let fields = try XCTUnwrap(output?["decision"] as? Rec)
        XCTAssertEqual(fields["behavior"] as? String, "deny")
        XCTAssertEqual(fields["message"] as? String, message)
    }
    let malformed = try XCTUnwrap(HookEvent(vendor: .codex, payload: [
        "hook_event_name": "PermissionRequest", "session_id": "note", "tool_name": "apply_patch",
        "tool_input": ["command": "incomplete"]]))
    XCTAssertFalse(malformed.canAllowFromNotch)
    XCTAssertEqual(malformed.denial(with: message), .denyWith(message: message))
    for event in [
        HookEvent(vendor: .glm, name: "PermissionRequest", sessionId: "a", tool: "Bash"),
        HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: "b", tool: "AskUserQuestion"),
        HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: "c", tool: "ExitPlanMode"),
        HookEvent(vendor: .codex, name: "PostToolUse", sessionId: "d", tool: "shell")
    ] {
        XCTAssertNil(event.denial(with: message))
    }
}
