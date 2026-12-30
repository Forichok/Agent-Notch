import Foundation
#if canImport(NotchCore)
import NotchCore
#endif

func checkProposedChanges() throws {
    try checkFileChanges()
    try checkPatchChanges()
    try checkPreviewLimits()
    try checkAmbiguousFinishes()
}

private func checkAmbiguousFinishes() throws {
    func patch(_ file: String, _ new: String, _ name: String = "PermissionRequest") throws -> HookEvent {
        let body = "*** Begin Patch\n*** Update File: \(file)\n@@\n-orig\n+\(new)\n*** End Patch"
        return try previewEvent("apply_patch", ["command": body], vendor: .codex, name: name)
    }
    let a = try patch("Dock.swift", "v1")
    let b = try patch("Dock.swift", "v2")
    let end = try patch("Dock.swift", "v1", "PostToolUse")
    let huge = String(repeating: "line", count: 8000)
    let edit: Rec = ["file_path": "same", "old_string": "a", "new_string": "b"]
    let first = try previewEvent("Edit", edit)
    let second = try previewEvent("Edit", ["file_path": "same", "old_string": "a", "new_string": "c"])
    let post = try previewEvent("Edit", edit, name: "PostToolUse")
    for (one, two, done) in [(a, b, end), (first, second, post),
                             (try patch("a", huge), try patch("b", huge), try patch("a", huge, "PostToolUse"))] {
        var state = HookState()
        _ = state.receive(one, ticket: 1, now: 1)
        _ = state.receive(two, ticket: 2, now: 2)
        XCTAssertEqual(state.receive(done, ticket: nil, now: 3), [])
        XCTAssertEqual(state.pending.map(\.ticket), [1, 2])
        XCTAssertTrue(state.send(state.pending[0]))
        state.delivery(1, .delivered)
        // The helper has already acknowledged the first call when its PostToolUse arrives.
        XCTAssertEqual(state.receive(done, ticket: nil, now: 4), [])
        XCTAssertEqual(state.pending.map(\.ticket), [2])
    }
    var state = HookState()
    var identified = a, identifiedEnd = end
    identified.toolUseID = "identified"
    identifiedEnd.toolUseID = "identified"
    _ = state.receive(identified, ticket: 1, now: 1)
    _ = state.receive(b, ticket: 2, now: 2)
    XCTAssertEqual(state.receive(identifiedEnd, ticket: nil, now: 3), [1])
    XCTAssertEqual(state.pending.map(\.ticket), [2])
    let pending = try patch("other", huge)
    _ = state.receive(pending, ticket: 3, now: 4)
    XCTAssertEqual(state.receive(try patch("mismatch", huge, "PostToolUse"), ticket: nil, now: 5), [])
}

private func previewEvent(_ tool: String, _ input: Any?, vendor: Vendor = .claude,
                          name: String = "PermissionRequest") throws -> HookEvent {
    var payload: Rec = ["hook_event_name": name, "session_id": "preview-fixture", "tool_name": tool]
    payload["tool_input"] = input
    return try XCTUnwrap(HookEvent(vendor: vendor, payload: payload))
}

private func checkFileChanges() throws {
    let path = "fixtures/Palette: old.txt"
    let edit: Rec = ["file_path": path, "old_string": "teal\n", "new_string": "blue\n", "replace_all": true]
    let event = try previewEvent("Edit", edit)
    guard case .replace(let file, let edits) = event.proposedChange, edits.count == 1 else {
        return XCTFail("PermissionRequest discarded its replacement")
    }
    XCTAssertEqual(file, path)
    XCTAssertEqual(event.proposedChange?.filePaths, [path])
    XCTAssertTrue(edits[0].old == "teal\n" && edits[0].new == "blue\n" && edits[0].replaceAll)
    XCTAssertEqual(event.full, path)
    XCTAssertTrue(event.needsClick)
    XCTAssertTrue(event.canAllowFromNotch)
    XCTAssertNil(event.toolInput)
    XCTAssertTrue(!event.askLine.contains("teal") && !event.askLine.contains("blue"))
    var hooks = HookState()
    _ = hooks.receive(event, ticket: 1, now: 1)
    let agents = hooks.apply(to: [], now: 1, project: { _ in "Fixtures" })
    XCTAssertEqual(agents.first?.ask, event.askLine)

    let multi: Rec = ["file_path": path, "edits": [
        ["old_string": "move", "new_string": "sort"],
        ["old_string": "sort", "new_string": "", "replace_all": false]
    ]]
    guard case .replace(let target, let replacements) = try previewEvent("MultiEdit", multi).proposedChange,
          replacements.count == 2 else { return XCTFail("MultiEdit lost its edit sequence") }
    XCTAssertEqual(target, path)
    XCTAssertTrue(replacements[0].old == "move" && replacements[0].new == "sort" && !replacements[0].replaceAll)
    XCTAssertTrue(replacements[1].old == "sort" && replacements[1].new.isEmpty && !replacements[1].replaceAll)

    let proposed = "**verbatim**\r\n\tblue e\u{301}\n"
    for vendor: Vendor in [.claude, .glm] {
        let write = try previewEvent("Write", ["file_path": path, "content": proposed], vendor: vendor)
        guard case .write(let target, let content) = write.proposedChange else {
            return XCTFail("Write did not expose proposed contents")
        }
        XCTAssertEqual(target, path)
        XCTAssertTrue(content.utf8.elementsEqual(proposed.utf8))
    }
    let empty = try previewEvent("Write", ["file_path": path, "content": ""])
    XCTAssertTrue(empty.isRisky)
    XCTAssertTrue(empty.proposedChange == .write(path: path, content: ""))
    XCTAssertTrue(try previewEvent("Edit", edit, name: "PreToolUse").proposedChange == nil)
    XCTAssertTrue(try previewEvent("Edit", edit, name: "PostToolUse").proposedChange == nil)
    XCTAssertTrue(try previewEvent("Edit", edit, vendor: .codex).proposedChange == nil)
    XCTAssertTrue(try previewEvent("shell", edit).proposedChange == nil)
    XCTAssertNil(HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: "fixture", tool: "Edit").proposedChange)

    for flag: Any in [1, "true", NSNull()] {
        var bad = edit
        bad["replace_all"] = flag
        let discarded = try previewEvent("Edit", bad).proposedChange
        XCTAssertTrue(discarded == .incomplete(.unsupportedInput))
        XCTAssertEqual(discarded?.filePaths, [])
    }
    for badPath in ["", "  ", "path\nname", "path\u{1B}name", "path\u{202E}name"] {
        let write = try previewEvent("Write", ["file_path": badPath, "content": "value"])
        XCTAssertTrue(write.proposedChange == .incomplete(.unsupportedInput))
        XCTAssertTrue(write.needsClick)
        XCTAssertNil(write.full)
        XCTAssertNil(write.detail)
        XCTAssertTrue(!write.canAllowFromNotch)
    }
    for value in ["control\u{1B}value", "control\rvalue"] {
        let write = try previewEvent("Write", ["file_path": path, "content": value])
        XCTAssertTrue(write.proposedChange == .incomplete(.unsupportedInput))
        XCTAssertTrue(write.needsClick)
    }
    let malformed: Rec = ["file_path": path, "edits": [["old_string": "move", "new_string": "sort"], ["new_string": "missing old"]]]
    XCTAssertTrue(try previewEvent("MultiEdit", malformed, vendor: .glm).proposedChange == .incomplete(.unsupportedInput))
    XCTAssertTrue(try previewEvent("Write", nil).proposedChange == .incomplete(.unsupportedInput))
}

private func checkPatchChanges() throws {
    let text = [
        "*** Begin Patch",
        "*** Add File: fixtures/new: note.txt",
        "+new figure",
        "*** Update File: fixtures/old name.txt",
        "*** Move to: fixtures/new name.txt",
        "@@ section",
        " context",
        "-previous title",
        "+current title",
        "@@",
        "-boring",
        "+interesting",
        "*** End of File",
        "*** Delete File: fixtures/retired.txt",
        "*** End Patch",
        ""
    ].joined(separator: "\r\n")
    for input: Any in [["command": text, "description": "Review changes"], text, ["patch": text], ["input": text]] {
        let event = try previewEvent("apply_patch", input, vendor: .codex)
        guard case .patch(let verbatim, let files) = event.proposedChange else {
            return XCTFail("A standard multi-file patch did not produce a preview")
        }
        XCTAssertTrue(verbatim.utf8.elementsEqual(text.utf8))
        XCTAssertEqual(files, [
            .add(path: "fixtures/new: note.txt"),
            .update(path: "fixtures/old name.txt", moveTo: "fixtures/new name.txt"),
            .delete(path: "fixtures/retired.txt")
        ])
        XCTAssertEqual(event.proposedChange?.filePaths, [
            "fixtures/new: note.txt", "fixtures/old name.txt", "fixtures/new name.txt", "fixtures/retired.txt"
        ])
        XCTAssertTrue(!event.askLine.contains("figure") && !event.askLine.contains("previous title"))
        XCTAssertTrue(event.needsClick && event.isRisky)
        XCTAssertTrue(event.withoutPreview.detail?.contains("new name.txt") == true)
        XCTAssertTrue(event.withoutPreview.full?.contains("current title") != true)
        XCTAssertNil(event.toolInput)
    }
    let directed = "*** Begin Patch\n*** Environment ID: local\n*** Add File: a\n+private_marker\n*** End Patch"
    let command = ["command": directed]
    let target = try previewEvent("apply_patch", command, vendor: .codex)
    XCTAssertEqual(target.proposedChange?.filePaths, ["a"])
    XCTAssertTrue(!target.isRisky && target.needsClick)
    let completed = try previewEvent("apply_patch", command, vendor: .codex, name: "PostToolUse")
    XCTAssertNil(completed.proposedChange)
    XCTAssertTrue(completed.detail == target.detail && completed.full == "a")
    for value in [directed + "extra", String(repeating: "private_marker", count: 3000)] {
        let incomplete = try previewEvent("apply_patch", ["command": value], vendor: .codex)
        XCTAssertTrue(incomplete.needsClick && incomplete.proposedChange?.filePaths.isEmpty == true)
        XCTAssertNil(incomplete.detail)
        XCTAssertNil(incomplete.full)
    }

    let unicode = "*** Begin Patch\n*** Add File: \u{301}name\n+\u{301}text\n*** End Patch"
    let unicodeChange = try previewEvent("apply_patch", unicode, vendor: .codex).proposedChange
    XCTAssertTrue(unicodeChange?.filePaths.first?.utf8.elementsEqual("\u{301}name".utf8) == true)

    let rename = "*** Begin Patch\n*** Update File: a\n*** Move to: b\n*** End Patch"
    let moved = try previewEvent("apply_patch", rename, vendor: .codex).proposedChange
    XCTAssertTrue(moved == .patch(text: rename, files: [.update(path: "a", moveTo: "b")]))
    XCTAssertTrue(try previewEvent("apply_patch", rename, vendor: .glm).proposedChange == nil)
    XCTAssertTrue(try previewEvent("apply_patch", ["input": text, "patch": rename], vendor: .codex).proposedChange == .incomplete(.unsupportedInput))
    XCTAssertTrue(try previewEvent("apply_patch", ["command": text, "input": rename], vendor: .codex).proposedChange == .incomplete(.unsupportedInput))

    for partial in [
        "*** Begin Patch\n*** Add File: a\n+hello",
        "*** Begin Patch\n*** Add File: \n+hello\n*** End Patch",
        "*** Begin Patch\n*** Add File: a\nhello\n*** End Patch",
        "*** Begin Patch\n*** Add File: a\n+hello\u{2028}*** Delete File: b\n*** End Patch",
        "*** Begin Patch\n*** Delete File: a\n-hello\n*** End Patch",
        "*** Begin Patch\n*** Update File: a\n*** Move to: \n@@\n-old\n+new\n*** End Patch",
        "*** Begin Patch\n*** Update File: a\n@@\n context\n*** End Patch",
        "*** Begin Patch\n*** Update File: a\n@@\n-old\n+new\n@@\n*** End Patch",
        "*** Begin Patch\n*** Update File: a\n@@\n-old\n+new\n*** End of File\n+extra\n*** End Patch",
        "*** Begin Patch\n*** Delete File: a\n*** End Patch\ntrailing data"
    ] {
        let discarded = try previewEvent("apply_patch", partial, vendor: .codex).proposedChange
        XCTAssertTrue(discarded == .incomplete(.malformedPatch))
        XCTAssertEqual(discarded?.filePaths, [])
    }
}

private func checkPreviewLimits() throws {
    let path = "é"
    let pathBytes = path.utf8.count
    let allowed = String(repeating: "🙂", count: (24 * 1024 - pathBytes) / 4) + "é"
    XCTAssertEqual(allowed.utf8.count + pathBytes, 24 * 1024)
    let bounded = try previewEvent("Write", ["file_path": path, "content": allowed]).proposedChange
    XCTAssertTrue(bounded == .write(path: path, content: allowed))
    let overflow = try previewEvent("Write", ["file_path": path, "content": allowed + "a"]).proposedChange
    XCTAssertTrue(overflow == .incomplete(.tooLarge))
    let split = String(repeating: "é", count: 7 * 1024)
    let union = try previewEvent("Edit", ["file_path": path, "old_string": split, "new_string": split]).proposedChange
    XCTAssertTrue(union == .incomplete(.tooLarge))

    let lines = String(repeating: "line\n", count: 299)
    let lineBoundary = try previewEvent("Write", ["file_path": path, "content": lines]).proposedChange
    XCTAssertTrue(lineBoundary == .write(path: path, content: lines))
    let lineOverflow = try previewEvent("Write", ["file_path": path, "content": lines + "line"]).proposedChange
    XCTAssertTrue(lineOverflow == .incomplete(.tooLarge))

    let edit = ["old_string": "teal", "new_string": "blue"]
    let editBoundary = try previewEvent("MultiEdit", ["file_path": path, "edits": Array(repeating: edit, count: 10)]).proposedChange
    guard case .replace(_, let edits) = editBoundary, edits.count == 10 else {
        return XCTFail("Exactly ten replacements should fit")
    }
    let editOverflow = try previewEvent("MultiEdit", ["file_path": path, "edits": Array(repeating: edit, count: 11)]).proposedChange
    XCTAssertTrue(editOverflow == .incomplete(.tooLarge))

    let headers = (0..<11).map { "*** Delete File: old\($0)" }
    let mark = "*** Begin Patch\n"
    let end = "\n*** End Patch"
    let patch = mark + headers.prefix(10).joined(separator: "\n") + end
    let patchBoundary = try previewEvent("apply_patch", patch, vendor: .codex).proposedChange
    XCTAssertEqual(patchBoundary?.filePaths.count, 10)
    let patchOverflow = try previewEvent("apply_patch", mark + headers.joined(separator: "\n") + end, vendor: .codex).proposedChange
    XCTAssertTrue(patchOverflow == .incomplete(.tooLarge))
}
