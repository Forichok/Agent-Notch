import Foundation
import CoreFoundation

public enum DetailReader {
    /// A bounded tail keeps opening a card cheap even after a long session.
    public static func read(path: String, vendor: Vendor, agentId: String? = nil) -> AgentDetail? {
        read(path: path, vendor: vendor, agentId: agentId, activityOnly: false)
    }

    /// Background observers only need recent activity. Skip the header and historical prompt scans.
    public static func activity(path: String, vendor: Vendor, agentId: String? = nil, cwd: String? = nil) -> AgentDetail? {
        read(path: path, vendor: vendor, agentId: agentId, activityOnly: true, cwd: cwd)
    }

    /// Freeze the input before aggregating paths, processing plans or capping command history.
    public static func activity(for finish: Workday.Finish) -> AgentDetail? {
        guard let path = finish.agent.logPath else { return nil }
        return read(path: path, vendor: finish.agent.vendor, agentId: nil, activityOnly: true,
                    cwd: finish.agent.cwd, finish: finish)
    }

    private static func read(path: String, vendor: Vendor, agentId: String?, activityOnly: Bool,
                             cwd: String? = nil, finish: Workday.Finish? = nil) -> AgentDetail? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        guard var size = try? h.seekToEnd() else { return nil }
        let boundary = finish?.agent.logBoundary
        if let boundary {
            var info = stat()
            guard fstat(h.fileDescriptor, &info) == 0, info.st_dev == boundary.device,
                  info.st_ino == boundary.inode, size >= boundary.end else { return nil }
            size = boundary.end
        }
        let budget: UInt64 = (activityOnly ? 1 : 8) << 20
        var state = DetailState(vendor: vendor)
        state.log.cwd = cwd
        var afterFirst: UInt64 = 0
        state.subagent = agentId != nil
        if size > budget && !activityOnly {
            state.tailed = true
            // Metadata sits in the first 64 KB; Codex puts ~100 KB of instructions before the first prompt.
            guard (try? h.seek(toOffset: 0)) != nil,
                  let header = try? h.read(upToCount: 2 << 20) else { return nil }
            var read = 0
            for line in header.split(separator: 10, omittingEmptySubsequences: false).dropLast() {
                read += line.count + 1
                let meta = read <= 64 << 10
                if !meta && state.detail.startPrompt != nil { break }
                guard let r = try? JSONSerialization.jsonObject(with: Data(line)) as? Rec else { continue }
                if vendor == .claude && agentId == nil && r["isSidechain"] as? Bool == true { continue }
                if meta || (vendor == .codex && read == line.count + 1 && r["type"] as? String == "session_meta") {
                    state.metadata(r, subagent: agentId != nil)
                }
                if state.detail.startPrompt == nil, let text = DetailState.prompt(r, vendor: vendor) {
                    state.detail.startPrompt = UserPrompt(text: text, at: LogText.time(r["timestamp"]))
                    afterFirst = UInt64(read)
                }
            }
        }
        let offset = size > budget ? size - (budget - (64 << 10)) : 0
        var exec = ExecTurn()
        if offset > 0, boundary?.isExec == true {
            // The thread id precedes a possibly very long history of earlier turns.
            if (try? h.seek(toOffset: 0)) != nil, let header = try? h.read(upToCount: 4096),
               let end = header.firstIndex(of: 10),
               let r = try? JSONSerialization.jsonObject(with: header[..<end]) as? Rec,
               r["type"] as? String == "thread.started" {
                exec.thread = r["thread_id"] as? String
            }
        }
        guard (try? h.seek(toOffset: offset)) != nil,
              let data = try? h.read(upToCount: Int(size - offset)) else { return nil }
        let rows = data.split(separator: 10, omittingEmptySubsequences: false)
        // The discarded fragment belongs to the prompt scan, including when the cut lands on a prompt.
        let tailStart = offset + UInt64(rows.first?.count ?? 0)
        // The last slice has no newline, even if it already forms valid JSON.
        let lines = rows.dropLast().dropFirst(offset > 0 ? 1 : 0)
        var parsed = false
        var include = finish == nil
        state.log.codexTurnId = boundary?.codexTurnId
        for line in lines {
            guard let r = try? JSONSerialization.jsonObject(with: Data(line)) as? Rec else { continue }
            if vendor == .claude && agentId == nil && r["isSidechain"] as? Bool == true { continue }
            if let finish {
                if boundary?.isExec == true {
                    exec.observe(r, line: line)
                    if r["type"] as? String == "turn.started" { state = DetailState(vendor: vendor) }
                    include = exec.active
                } else if let stamp = LogText.time(r["timestamp"]) {
                    // An unstamped tool result follows its originating call.
                    include = stamp >= finish.completion.since.timeIntervalSince1970 &&
                              stamp <= finish.completion.at.timeIntervalSince1970
                }
                if !include {
                    // The first poll may have missed the start marker. Carry only the identity
                    // across this cut, never actions or results from the excluded rows.
                    if vendor == .codex, boundary?.codexTurnId == nil, let p = r["payload"] as? Rec,
                       r["type"] as? String == "turn_context" || p["type"] as? String == "task_started" {
                        state.log.codexTurnId = p["turn_id"] as? String
                    }
                    continue
                }
            }
            parsed = true
            state.metadata(r, subagent: agentId != nil)
            if !activityOnly { state.prompt(r) }
            if vendor == .claude { state.claude(r) } else { state.codex(r, turn: boundary?.codexTurnId) }
        }
        if offset > 0, agentId == nil, !activityOnly {
            let promptEnd = tailStart + (rows.count > 1 ? 1 : 0)
            if afterFirst < promptEnd {
                state.earlierPrompts(in: h, after: afterFirst, before: promptEnd)
            }
            state.detail.promptsExcludeStart = state.detail.startPrompt != nil && afterFirst <= tailStart + 1
        }
        if let boundary, boundary.isExec {
            guard exec.thread == finish?.agent.id, let fingerprint = exec.fingerprint,
                  fingerprint == boundary.execFingerprint else { return nil }
        }
        guard parsed || state.detail.startPrompt != nil || !state.detail.prompts.isEmpty else { return nil }
        return state.finish()
    }
}

/// Shared accumulation; vendor readers only interpret their own record shapes.
struct DetailState {
    var log: SessionLog
    var detail = AgentDetail()
    var commandIds: [String: Int] = [:]
    /// Native execution results take precedence over echoes in tool output.
    var nativeCommandResults: Set<Int> = []
    var desktop = DesktopActivity()
    var failures: [String: Int] = [:]
    var rejected: Set<String> = []
    var failedCommands: Set<Int> = []
    var sessions: [String: Int] = [:]
    /// Exec repeats the last stream error in its terminal turn.failed summary.
    var execStreamError: String?
    /// Only the tail was read: its first prompt is not where the session began.
    var tailed = false
    /// A subagent's "user" turns are its parent's brief and follow-ups, not the owner's words.
    var subagent = false
    var fileCallId: String?
    /// Timestamp of the record being read, stamped on the files it changes.
    var fileAt: Double?
    var fileEvents: [(String?, FileChange)] = []
    var fileStartedAt: [String: Double] = [:]
    var fileResults: [String: Double] = [:]
    var fileOrigins: [Int: Int] = [:]
    var desktopFileCalls: [String: Set<String>] = [:]
    var desktopFilePaths: [String: Set<String>] = [:]
    var taskOrder: [String] = []
    var tasks: [String: PlanItem] = [:]
    var taskCreates: [String: PlanItem] = [:]
    var pendingTaskUpdates: [String: Rec] = [:]
    init(vendor: Vendor) { log = SessionLog(id: "", vendor: vendor) }

    mutating func metadata(_ r: Rec, subagent: Bool) {
        if log.vendor == .claude {
            ClaudeLine.apply(r, to: &log, isSubagent: subagent)
            return
        }
        let prior = log.codexTurnId
        CodexLine.apply(r, to: &log)
        if prior != log.codexTurnId {
            // Never match a new tool against a process, literal or proposed edit
            // left unresolved by the preceding turn. Retain its history.
            desktop.pending.removeAll()
            desktop.unresolved.removeAll()
            desktop.unnamed.removeAll()
            desktop.finishedProcesses.removeAll()
            desktopFileCalls.removeAll()
            desktopFilePaths.removeAll()
            sessions.removeAll()
        }
    }

    func resolvedFilePath(_ path: String) -> String {
        path.hasPrefix("/") ? URL(fileURLWithPath: path).standardized.path
            : log.cwd.map { URL(fileURLWithPath: $0).appendingPathComponent(path).standardized.path } ?? path
    }

    mutating func file(_ path: String?, added: Int, removed: Int, confirmedAt: Double? = nil, origin: Int? = nil) {
        guard let path, !path.isEmpty else { return }
        let entry = FileChange(path: resolvedFilePath(path), added: added, removed: removed, at: fileAt, confirmedAt: confirmedAt)
        if let fileCallId, let fileAt { fileStartedAt[fileCallId] = fileAt }
        fileOrigins[fileEvents.count] = origin
        fileEvents.append((fileCallId, entry))
    }

    mutating func confirmFiles(_ id: String?, at timestamp: Any?) {
        guard let id, let start = fileStartedAt[id], let end = LogText.time(timestamp), end >= start else { return }
        fileResults[id] = min(fileResults[id] ?? end, end)
    }

    func aggregatedFiles() -> [FileChange] {
        var files: [String: (index: Int, change: FileChange)] = [:]
        var unconfirmed: [String: Int] = [:]
        var confirmations: [(path: String, origin: Int, end: Double)] = []
        for (index, (id, change)) in fileEvents.enumerated() where !desktop.replaced.contains(index) {
            if let id, rejected.contains(id) { continue }
            // A Desktop result can arrive after another write to the same path has begun.
            let origin = fileOrigins[index] ?? index
            if let end = change.confirmedAt ?? id.flatMap({ fileResults[$0] }) {
                confirmations.append((change.path, origin, end))
            } else {
                unconfirmed[change.path] = max(unconfirmed[change.path] ?? origin, origin)
            }
            var entry = change
            entry.confirmedAt = nil
            if let previous = files[entry.path]?.change {
                entry.added += previous.added
                entry.removed += previous.removed
                entry.at = [previous.at, entry.at].compactMap { $0 }.max()
            }
            files[entry.path] = (index, entry)
        }
        for (path, origin, end) in confirmations where origin > (unconfirmed[path] ?? -1) {
            let previous = files[path]?.change.confirmedAt
            files[path]?.change.confirmedAt = max(previous ?? end, end)
        }
        return files.values.sorted { $0.index > $1.index }.map(\.change)
    }

    static func executionDirectory(_ fields: Rec) -> String? {
        (fields["workdir"] ?? fields["cwd"]) as? String
    }

    mutating func command(_ id: String?, _ text: String?, _ at: Any?, executionDirectory: String? = nil) {
        guard let text, !text.isEmpty else { return }
        if let id { commandIds[id] = detail.commands.count }
        detail.commands.append(CommandRun(command: text, at: LogText.time(at), executionDirectory: executionDirectory))
    }

    mutating func result(_ id: String?, ok: Bool?, text: String?, at timestamp: Any? = nil, native: Bool = false,
                         completedAt: Double? = nil) {
        let index = id.flatMap { commandIds[$0] }
        if let index, desktop.confirmed.contains(index) || (!native && nativeCommandResults.contains(index)) { return }
        if let i = index, detail.commands.indices.contains(i), native || ok != nil {
            let keepTime = detail.commands[i].ok == ok && (!native || nativeCommandResults.contains(i))
            let previous = keepTime ? detail.commands[i].finishedAt : nil
            if ok != nil, let start = detail.commands[i].at, let end = completedAt ?? LogText.time(timestamp), end >= start {
                detail.commands[i].finishedAt = min(previous ?? end, end)
            } else {
                detail.commands[i].finishedAt = previous
            }
            detail.commands[i].ok = ok
            if native { nativeCommandResults.insert(i) }
        }
        if let i = index, detail.commands.indices.contains(i),
           FinishSummary.isCommit(detail.commands[i]), ok != false, let text {
            // Normal and root commits: [branch abc1234] / [branch (root-commit) abc1234].
            detail.commands[i].commit = text.firstMatch(#"(?m)^\[[^\]\r\n]+ (?:\(root-commit\) )?([0-9a-f]{7,40})\](?: |$)"#)
                ?? detail.commands[i].commit
        }
        if ok == false {
            if let id, !rejected.insert(id).inserted { return }
            if let i = index, !failedCommands.insert(i).inserted { return }
            if let text { error(text) }
        }
    }

    mutating func error(_ text: String) {
        let first = text.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let normalized = first.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if !normalized.isEmpty { failures[normalized, default: 0] += 1 }
    }

    mutating func message(_ text: String) {
        if !text.isEmpty { detail.lastMessage = String(text.prefix(600)) }
    }

    private static let promptLimit = 50

    /// A large tool result can push the user's last reply out of the activity tail.
    /// Search only for candidate user records, newest first. Keep command and file parsing bounded to the tail.
    mutating func earlierPrompts(in file: FileHandle, after first: UInt64, before end: UInt64) {
        let missing = Self.promptLimit - detail.prompts.count
        guard missing > 0 else { detail.promptsLimited = true; return }
        // Include the closing LF without moving the left edge of the history window.
        let length = min(end - first, (32 << 20) + 1)
        let clipped = end - length > first
        detail.promptsLimited = clipped
        // One preceding LF distinguishes a full record at the edge from a partial one.
        let count = length + (clipped ? 1 : 0)
        guard (try? file.seek(toOffset: end - count)) != nil,
              let data = try? file.read(upToCount: Int(count)), data.count == count else {
            detail.promptsLimited = true
            return
        }
        let newline = Data([10])
        guard let lastLF = data.range(of: newline, options: .backwards) else { return }
        let marker = Data(#""user""#.utf8)
        var earlier: [UserPrompt] = []
        var upper = lastLF.lowerBound
        while upper > data.startIndex,
              let match = data.range(of: marker, options: .backwards, in: data.startIndex..<upper) {
            let previous = data.range(of: newline, options: .backwards, in: data.startIndex..<match.lowerBound)
            if clipped && previous == nil { break }
            let start = previous?.upperBound ?? data.startIndex
            let stop = data.range(of: newline, in: match.upperBound..<upper)?.lowerBound ?? upper
            upper = previous?.lowerBound ?? data.startIndex
            guard let r = try? JSONSerialization.jsonObject(with: data[start..<stop]) as? Rec,
                  !(log.vendor == .claude && r["isSidechain"] as? Bool == true),
                  let text = Self.prompt(r, vendor: log.vendor) else { continue }
            earlier.append(UserPrompt(text: text, at: LogText.time(r["timestamp"])))
            if earlier.count > missing {
                detail.promptsLimited = true
                break
            }
        }
        if first == 0 && !detail.promptsLimited { detail.startPrompt = earlier.popLast() }
        detail.prompts.insert(contentsOf: earlier.reversed(), at: 0)
    }

    mutating func prompt(_ r: Rec) {
        guard let text = Self.prompt(r, vendor: log.vendor) else { return }
        detail.prompts.append(UserPrompt(text: text, at: LogText.time(r["timestamp"])))
    }

    /// Harness inserts open with a tag or a fixed header; what is left is the owner's own text.
    static func prompt(_ r: Rec, vendor: Vendor) -> String? {
        let parts: [String]
        if vendor == .claude {
            guard r["type"] as? String == "user", r["isMeta"] as? Bool != true,
                  r["isCompactSummary"] as? Bool != true else { return nil }
            if let kind = (r["origin"] as? Rec)?["kind"] as? String, kind != "human" { return nil }
            let content = (r["message"] as? Rec)?["content"]
            parts = (content as? String).map { [$0] }
                ?? (content as? [Rec] ?? []).filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
        } else {
            let p = r["payload"] as? Rec ?? [:]
            guard r["type"] as? String == "response_item", p["type"] as? String == "message",
                  p["role"] as? String == "user" else { return nil }
            parts = (p["content"] as? [Rec] ?? []).filter { $0["type"] as? String == "input_text" }
                .compactMap { $0["text"] as? String }
        }
        let own = parts.map(ownText).filter { text in
            !text.isEmpty && !wrapped(text) && !["[Request interrupted", "# AGENTS.md instructions"].contains { text.hasPrefix($0) }
        }
        guard !own.isEmpty else { return nil }
        let text = own.joined(separator: "\n")
        return text.count > 4000 ? String(text.prefix(3999)) + "…" : text
    }

    private static let harness = try! NSRegularExpression(
        pattern: #"<(system-reminder|ide_[a-z_]+|bash-[a-z]+|local-command-[a-z]+|cross-session-message|task-notification)\b[^>]*>[\s\S]*?</\1>"#)
    /// A whole text inside one tag is a harness insert; "<Button> is misaligned" is the owner's.
    private static let wrapper = try! NSRegularExpression(pattern: #"^<([a-zA-Z][\w-]*)\b[^>]*>[\s\S]*</\1>$"#)
    static func wrapped(_ text: String) -> Bool {
        wrapper.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
    private static let pasted = try! NSRegularExpression(pattern: #"<pasted_content\b[^>]*>([\s\S]*?)</pasted_content\b[^>]*>"#)

    /// Drops what the harness wrapped around the owner's text, unwraps pasted text, spells slash commands as typed.
    static func ownText(_ raw: String) -> String {
        if raw.hasPrefix("<command-"), let name = raw.firstMatch(#"<command-name>([^<]*)</command-name>"#) {
            let args = raw.firstMatch(#"<command-args>([\s\S]*?)</command-args>"#) ?? ""
            let command = name.hasPrefix("/") ? name : "/" + name
            return (command + " " + args).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var text = raw
        for (regex, template) in [(harness, ""), (pasted, "$1")] {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func finish() -> AgentDetail {
        if !tailed || (!subagent && !detail.promptsLimited) {
            detail.startPrompt = detail.startPrompt ?? detail.prompts.first
        }
        if !subagent && detail.prompts.count > Self.promptLimit {
            detail.promptsLimited = true
            detail.promptsExcludeStart = true
        }
        detail.prompts = subagent ? [] : Array(detail.prompts.suffix(Self.promptLimit))
        detail.files = aggregatedFiles()
        detail.pendingCommandAt = desktop.unnamed.values.max()
        if !desktop.discarded.isEmpty {
            detail.commands = detail.commands.enumerated().compactMap { desktop.discarded.contains($0.offset) ? nil : $0.element }
        }
        detail.commands = Array(detail.commands.suffix(30))
        detail.errors = failures.filter { log.vendor == .codex || $0.value > 1 }.map { DetailError(text: $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.text < $1.text : $0.count > $1.count }
        detail.errors = Array(detail.errors.prefix(3))
        if let cwd = log.cwd {
            let base = URL(fileURLWithPath: cwd).standardized.path + "/"
            for i in detail.files.indices where detail.files[i].path.hasPrefix(base) {
                detail.files[i].path = String(detail.files[i].path.dropFirst(base.count))
            }
        }
        detail.meta = DetailMeta(model: log.model, effort: log.effort, startedAt: log.startedAt,
                                 lastAt: log.lastAt == 0 ? nil : log.lastAt, cwd: log.cwd,
                                 branch: log.branch, worktree: SessionLog.worktreeName(cwd: log.cwd))
        return detail
    }

    static func lines(_ value: Any?) -> Int {
        guard let s = value as? String, !s.isEmpty else { return 0 }
        return s.split(separator: "\n", omittingEmptySubsequences: false).count - (s.hasSuffix("\n") ? 1 : 0)
    }

    static func text(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        return (value as? [Rec])?.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    static func args(_ value: Any?) -> Rec {
        if let r = value as? Rec { return r }
        guard let s = value as? String, let data = s.data(using: .utf8) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? Rec) ?? [:]
    }

    static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number as? Int
    }
}
