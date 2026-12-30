import Foundation
#if canImport(NotchCore)
import NotchCore
#endif

struct ContextTailChecks {
    func matchesForwardReader() throws {
        let file = fixtureURL()
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNil(ContextFill.read(path: file.path, vendor: .codex))

        let latest = codex(42)
        let older = codex(15)
        let expected = ContextUsage(usedTokens: 42, windowTokens: 200_000)
        try check("", at: file, expected: nil)
        try check(latest, at: file, expected: expected)
        try check(String(latest.dropLast()), at: file, expected: nil)
        try check(older + latest + "\n[]\n{bad JSON}\n" + codex(80).dropLast(),
                  at: file, expected: expected)
        let noInfo = #"{"type":"event_msg","payload":{"type":"token_count","info":null}}"# + "\n"
        let invalidWindow = #"{"type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":0}}}"# + "\n"
        let invalidUsage = #"{"type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":200000}}}"# + "\n"
        try check(older + latest + noInfo, at: file, expected: expected)
        try check(older + latest + invalidWindow + noInfo, at: file, expected: nil)
        try check(older + latest + invalidUsage, at: file, expected: nil)
        try check(latest.replacingOccurrences(of: "\n", with: "\r\n"),
                  at: file, vendor: .glm, expected: expected)

        let padding = String(repeating: "🙂", count: 50_000)
        let largeRecord = codex(42, padding: padding)
        let unrelated = "{\"type\":\"response_item\",\"padding\":\"\(padding)\"}\n"
        try check(largeRecord, at: file, expected: expected)
        try check(older + largeRecord + unrelated + unrelated.dropLast(),
                  at: file, expected: expected)
        var visitedTypes: [String?] = []
        UsageLog.scanTailReversed(file.path) { record in
            visitedTypes.append(record["type"] as? String)
            return UsageLog.tokenInfo(record) != nil
        }
        XCTAssertEqual(visitedTypes, ["response_item", "event_msg"])
        try check(older + latest + String(repeating: "x", count: 65_536),
                  at: file, expected: expected)

        let claude = #"{"type":"assistant","message":{"model":"claude-opus-4","usage":{"input_tokens":100,"cache_read_input_tokens":250000}}}"# + "\n"
        let synthetic = #"{"type":"assistant","message":{"model":"<synthetic>","usage":{}}}"# + "\n"
        try check(claude + unrelated + synthetic, at: file, vendor: .claude,
                  expected: ContextUsage(usedTokens: 250_100, windowTokens: 1_000_000))
    }

    func boundedTail() throws {
        let file = fixtureURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let limit = 4 << 20
        let latest = codex(42)
        let tail = latest + String(repeating: "x", count: limit - latest.utf8.count)
        let expected = ContextUsage(usedTokens: 42, windowTokens: 200_000)
        try check(tail, at: file, expected: expected)
        try check("x\n" + tail, at: file, expected: nil)
        try check("x\n" + tail.dropLast(), at: file, expected: expected)
        try check(codex(15) + String(repeating: "x", count: limit) + "\n" + latest,
                  at: file, expected: expected)
        try check(codex(15) + String(repeating: "x", count: limit), at: file, expected: nil)
    }

    private func fixtureURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("context-tail-\(UUID()).jsonl")
    }

    private func codex(_ tokens: Int, padding: String = "") -> String {
        """
        {"type":"event_msg","padding":"\(padding)","payload":{"type":"token_count","info":{"model_context_window":200000,"last_token_usage":{"total_tokens":\(tokens)}}}}

        """
    }

    private func check(_ fixture: String, at file: URL, vendor: Vendor = .codex,
                       expected: ContextUsage?, line: UInt = #line) throws {
        try Data(fixture.utf8).write(to: file)
        let reference = UsageLog.tail(file.path).reversed().map { $0 as NSDictionary }
        var records: [NSDictionary] = []
        UsageLog.scanTailReversed(file.path) { record in
            records.append(record as NSDictionary)
            return false
        }
        XCTAssertTrue(records == reference, "records differ from forward read", line: line)
        XCTAssertEqual(ContextFill.read(path: file.path, vendor: vendor), expected, line: line)
    }
}
