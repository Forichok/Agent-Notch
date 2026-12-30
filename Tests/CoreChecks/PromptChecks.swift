import Foundation

/// The owner's own words in a session: the first prompt and every later one, without harness inserts.
struct PromptChecks {
    let detail = DetailChecks()

    func claude() throws {
        func user(_ content: Any, _ extra: Rec = [:], at: String = "2026-10-13T10:00:00Z") -> Rec {
            ["type": "user", "timestamp": at, "message": ["role": "user", "content": content]].merging(extra) { $1 }
        }
        let human: Rec = ["origin": ["kind": "human"]]
        try detail.fixture([
            user([["type": "text", "text": "<system-reminder>\nworktree\n</system-reminder>"],
                  ["type": "text", "text": "Сделай вкладку\nс запросами"]], human),
            user("Stop hook feedback:\nreview", ["isMeta": true]),
            user("<task-notification>\n<task-id>b1</task-id>", ["origin": ["kind": "task-notification"]]),
            user("This session is being continued from a previous conversation", ["isCompactSummary": true]),
            user("<bash-input>git status</bash-input>", human),
            user([["type": "tool_result", "tool_use_id": "t", "content": "ok"]]),
            user([["type": "text", "text": "[Request interrupted by user]"]]),
            user("Another Claude session sent a message:\nhi", ["isMeta": true, "origin": ["from": "local_x"]]),
            user("продолжай", human, at: "2026-10-13T10:05:00Z"),
            user("  ", human),
            ["type": "user", "isSidechain": true, "message": ["content": "subagent brief"]]
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude))
            XCTAssertEqual(d.prompts.map(\.text), ["Сделай вкладку\nс запросами", "продолжай"])
            XCTAssertEqual(d.startPrompt?.text, "Сделай вкладку\nс запросами")
            XCTAssertEqual(d.prompts.last?.at, LogText.time("2026-10-13T10:05:00Z"))
            XCTAssertEqual(CardContent.prompts(d).later.map(\.text), ["продолжай"])
        }
    }

    func codex() throws {
        func said(_ text: String, at: String = "2026-10-13T10:01:00Z") -> Rec {
            ["type": "response_item", "timestamp": at,
             "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": text]]]]
        }
        try detail.fixture([
            ["type": "session_meta", "payload": ["cwd": "/repo"]],
            said("# AGENTS.md instructions\n\n<INSTRUCTIONS>rules</INSTRUCTIONS>"),
            said("<environment_context>\n<cwd>/repo</cwd>\n</environment_context>"),
            said("Card: X-1\nTask: собрать карточку"),
            // Older Codex writes the same prompt again as an event: it must not double.
            ["type": "event_msg", "payload": ["type": "user_message", "message": "Card: X-1\nTask: собрать карточку"]],
            ["type": "response_item", "payload": ["type": "message", "role": "assistant",
                "content": [["type": "output_text", "text": "готово"]]]],
            said("а теперь тесты", at: "2026-10-13T10:09:00Z")
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.prompts.map(\.text), ["Card: X-1\nTask: собрать карточку", "а теперь тесты"])
            XCTAssertEqual(d.startPrompt?.text, "Card: X-1\nTask: собрать карточку")
            XCTAssertEqual(d.prompts.last?.at, LogText.time("2026-10-13T10:09:00Z"))
        }
    }

    /// Pasted text, slash commands and reminders glued to the owner's text keep the owner's part.
    func wrapped() throws {
        func user(_ content: Any) -> Rec { ["type": "user", "origin": ["kind": "human"], "message": ["content": content]] }
        try detail.fixture([
            user("<pasted_content id=\"08af\">\nКАРТОЧКА: X-1\nсделай\n</pasted_content>\nвот задача"),
            user("<command-message>decide</command-message>\n<command-name>/decide</command-name>\n<command-args>выбор макета</command-args>"),
            // Real logs usually repeat the id on the closing tag.
            user([["type": "text", "text": "<pasted_content id=\"c5b2\">\nЗадача: карточка\n</pasted_content id=\"c5b2\">"]]),
            user("<system-reminder>\nworktree\n</system-reminder>\nпочини сборку"),
            user("<ide_opened_file>The user opened a.swift</ide_opened_file>"),
            user("<bash-input>git status</bash-input><bash-stdout>clean</bash-stdout>"),
            user("поясни, что значит <command-name>/x</command-name> в логе"),
            user("<new-harness-insert kind=\"x\">\nкакой-то служебный текст\n</new-harness-insert>"),
            user("<Button> в настройках съехала, поправь")
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude))
            XCTAssertEqual(d.prompts.map(\.text), ["КАРТОЧКА: X-1\nсделай\n\nвот задача", "/decide выбор макета", "Задача: карточка",
                                                    "почини сборку", "поясни, что значит <command-name>/x</command-name> в логе",
                                                    "<Button> в настройках съехала, поправь"])
        }
    }

    /// A subagent's "user" turns come from its parent: only the task it was given is shown.
    func subagent() throws {
        try detail.fixture([
            ["type": "user", "isSidechain": true, "message": ["content": "найди роуты загрузки"]],
            ["type": "user", "isSidechain": true, "message": ["content": "а ещё проверь тесты"]]
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude, agentId: "a1"))
            XCTAssertEqual(d.startPrompt?.text, "найди роуты загрузки")
            XCTAssertTrue(d.prompts.isEmpty)
        }
    }

    /// Codex puts ~100 KB of instructions before the first prompt; a long log must still find it.
    func codexLongHead() throws {
        func said(_ text: String) -> Rec {
            ["type": "response_item", "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": text]]]]
        }
        try detail.fixture([
            ["type": "session_meta", "payload": ["cwd": "/repo", "base_instructions": String(repeating: "i", count: 150 << 10)]],
            said("<environment_context>\n<cwd>/repo</cwd>\n</environment_context>"),
            said("Card: X-2"),
            ["type": "padding", "value": String(repeating: "x", count: 9 << 20)],
            said("а теперь тесты")
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.startPrompt?.text, "Card: X-2")
            XCTAssertEqual(d.prompts.map(\.text), ["а теперь тесты"])
        }
    }

    /// A long session is read from its tail, but the first prompt still comes from the head.
    func startSurvivesTail() throws {
        try detail.fixture([
            ["type": "user", "message": ["content": "первый запрос"], "origin": ["kind": "human"]],
            ["type": "padding", "value": String(repeating: "x", count: 9 << 20)],
            ["type": "user", "message": ["content": "поздний запрос"], "origin": ["kind": "human"]]
        ]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude))
            XCTAssertEqual(d.startPrompt?.text, "первый запрос")
            XCTAssertEqual(d.prompts.map(\.text), ["поздний запрос"])
        }
    }

    /// Large screenshot records can move a follow-up outside both the header and the activity tail.
    func betweenHeadAndTail() throws {
        func said(_ text: String) -> Rec {
            ["type": "response_item", "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": text]]]]
        }
        let padding: Rec = ["type": "padding", "value": String(repeating: "x", count: 3 << 20)]
        try detail.fixture([said("start"), padding, said("install"), said("<environment_context>test</environment_context>"),
                            said("restart"), padding, padding, padding, said("check")]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .codex))
            XCTAssertEqual(d.startPrompt?.text, "start")
            XCTAssertEqual(d.prompts.map(\.text), ["install", "restart", "check"])
            XCTAssertEqual(CardContent.prompts(d).later.map(\.text), ["check", "restart", "install"])
        }
        let start: Rec = ["type": "user", "message": ["content": "initial"]]
        let reply: Rec = ["type": "user", "message": ["content": "again"]]
        let hidden: Rec = ["type": "user", "message": ["content": "helper"], "isSidechain": true]
        try detail.fixture([start, reply, hidden, padding, padding, padding, reply]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude))
            XCTAssertEqual(d.prompts.map(\.text), ["again", "again"])
            let child = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude, agentId: "helper"))
            XCTAssertTrue(child.prompts.isEmpty)
        }
    }

    func promptAtCut() throws {
        func user(_ text: String) -> Rec { ["type": "user", "message": ["content": text]] }
        let start = user("start"), cut = user("cut"), tail = user("tail")
        let bytes = (8 << 20) - (64 << 10)
        func size(_ row: Rec) throws -> Int { try JSONSerialization.data(withJSONObject: row).count + 1 }
        let length = try bytes - size(tail) - size(cut) / 2 - size(["type": "padding", "value": ""])
        let padding: Rec = ["type": "padding", "value": String(repeating: "x", count: length)]
        let header: Rec = ["type": "padding", "value": String(repeating: "x", count: 128 << 10)]
        let before: [Rec] = [start, header] + (1...60).map { user("step \($0)") } + [cut]
        try detail.fixture(before + [padding, tail]) { path in
            let bytesOnDisk = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe).count
            XCTAssertTrue(bytesOnDisk > 8 << 20, "exercise the bounded tail")
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude))
            XCTAssertEqual(d.startPrompt?.text, "start")
            XCTAssertEqual(d.prompts.count, 50)
            XCTAssertEqual(d.prompts.suffix(2).map(\.text), ["cut", "tail"])
        }
        // The extra scan must accept a complete record starting exactly at its left edge.
        try detail.fixture([start, header, cut]) { path in
            let file = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
            defer { try? file.close() }
            _ = try file.seekToEnd()
            try file.write(contentsOf: Data("{}".utf8))
            let spaces = try (32 << 20) - size(cut) - 2
            let block = Data(repeating: 32, count: 1 << 20)
            for _ in 0..<(spaces / block.count) { try file.write(contentsOf: block) }
            try file.write(contentsOf: block.prefix(spaces % block.count))
            try file.write(contentsOf: Data([10]))
            try file.write(contentsOf: JSONSerialization.data(withJSONObject: tail) + Data([10]))
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude))
            XCTAssertTrue(d.promptsLimited)
            XCTAssertEqual(d.prompts.map(\.text), ["cut", "tail"])
        }
        let screenshot: Rec = ["type": "padding", "value": String(repeating: "x", count: 9 << 20)]
        try detail.fixture([start, start, cut, screenshot]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude))
            XCTAssertEqual(d.startPrompt?.text, "start")
            XCTAssertEqual(d.prompts.map(\.text), ["start", "cut"])
            XCTAssertEqual(CardContent.prompts(d).later.map(\.text), ["cut", "start"])
        }
        let block: Rec = ["type": "padding", "value": String(repeating: "x", count: 3 << 20)]
        try detail.fixture([block, start, block, block, tail]) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude))
            XCTAssertEqual(d.startPrompt?.text, "start")
            XCTAssertEqual(CardContent.prompts(d).later.map(\.text), ["tail"])
        }
    }

    /// Long prompts are kept whole up to a cap; only the newest prompts are kept.
    func bounds() throws {
        let rows: [Rec] = (0..<80).map { ["type": "user", "message": ["content": "запрос \($0)"]] }
            + [["type": "user", "message": ["content": String(repeating: "я", count: 9000)]]]
        try detail.fixture(rows) { path in
            let d = try XCTUnwrap(DetailReader.read(path: path, vendor: .claude))
            XCTAssertEqual(d.prompts.count, 50)
            XCTAssertEqual(d.startPrompt?.text, "запрос 0")
            XCTAssertEqual(d.prompts.last?.text.count, 4000)
            XCTAssertEqual(d.prompts.last?.text.last, "…")
        }
    }

    /// An update adds the tab without changing a saved preset: «Кратко» stays brief, «Своё» gets it.
    func migration() {
        let old = CardBlock.allCases.filter { $0 != .prompts }
        let brief = old.map { DisplayPart($0, enabled: [.done, .remaining].contains($0)) }
        XCTAssertEqual(Set(DisplayOrder.visible(DisplayPreset.migrate(brief))), [.done, .remaining])
        let detailed = old.map { DisplayPart($0, enabled: DisplayPreset.detailed.cardBlocks.contains($0)) }
        XCTAssertTrue(DisplayOrder.visible(DisplayPreset.migrate(detailed)).contains(.prompts))
        let own = old.map { DisplayPart($0, enabled: [.done, .files].contains($0)) }
        XCTAssertTrue(DisplayOrder.visible(DisplayPreset.migrate(own)).contains(.prompts))
        // Already saved with the tab: the owner's switch wins.
        let off = CardBlock.allCases.map { DisplayPart($0, enabled: $0 != .prompts) }
        XCTAssertFalse(DisplayOrder.visible(DisplayPreset.migrate(off)).contains(.prompts))
    }
}
