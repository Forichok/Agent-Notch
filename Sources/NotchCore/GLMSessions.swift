import Foundation
import SQLite3

/// GLM in ZCode: one SQLite file, `~/.zcode/cli/db/db.sqlite`, with a `session` row per agent, its `message` rows
/// and the `part` rows under them (text, reasoning, tools). ZCode writes it while the agent runs; this reads it the way
/// `ClaudeLine` and `CodexLine` read a transcript, into the same `SessionLog`.
/// Opened read-only for one read and closed again: nothing here can hold ZCode's writer up or change what it keeps.
public final class GLMSessions: @unchecked Sendable {
    private let database: URL
    private let agentsDirectory: URL
    private let drafts: String
    /// The logs of the last read. Kept until the file changes, so a quiet tick costs no query.
    private var cached: [String: SessionLog] = [:]
    /// `session.time_updated` of each cached log: the row moved whenever a message or part was added or closed.
    private var written: [String: Double] = [:]

    /// Set when the file lacks a column the reader names: a newer ZCode changed its schema, and rows are not guessed.
    public private(set) var schemaChanged = false
    /// Why the last read failed, for the connection report. Nil after a successful one.
    public private(set) var lastError: String?

    /// Only for a store without `tool_usage`, an older ZCode: there a tool that was scheduled and never started, with
    /// nothing else moving for this many seconds, is taken for a call that waits for the person.
    static let permissionWait: Double = 2
    /// The newest parts of a session, newest first: its live tools are among them, and only their inputs are carried over.
    static let recentParts = 64

    /// The columns each statement names. Without one of these nothing can be read.
    static let columns: [(table: String, names: [String])] = [
        ("session", ["id", "parent_id", "title", "directory", "time_created", "time_updated", "time_archived", "time_deleted", "last_outcome"]),
        ("message", ["id", "session_id", "time_created", "data"]),
        ("part", ["id", "message_id", "session_id", "time_created", "time_updated", "data"]),
    ]
    /// The reasoning level is read from `session_entry` when ZCode keeps that table, else from the prompt rows.
    static let entryColumns: [(table: String, names: [String])] = [("session_entry", ["session_id", "type", "time_created", "data"])]
    /// `tool_usage` says of each call whether ZCode is waiting for the person to let it run. A store without the table
    /// is read without that mark.
    static let usageColumns = (table: "tool_usage", names: ["session_id", "tool_call_id", "approval_status"])

    private let config: ConfigRoots

    public init(home: URL) {
        config = ConfigRoots(home: home)
        let root = config.root(.glm)
        database = config.glmDatabase()
        agentsDirectory = root.appendingPathComponent("cli/agents")
        drafts = root.appendingPathComponent("workspace").standardizedFileURL.path + "/"
    }

    public var root: URL { config.root(.glm) }
    /// The directory to watch: ZCode appends to `db.sqlite-wal` as the agent works.
    public var directory: URL { database.deletingLastPathComponent() }
    /// True when ZCode has been used on this Mac at all: its folder is there.
    public var installed: Bool { FileManager.default.fileExists(atPath: root.path) }
    /// True when ZCode has a session store on this Mac.
    public var exists: Bool { FileManager.default.fileExists(atPath: database.path) }

    /// One word for the connection report: whether the last read worked.
    public var summary: String {
        if !installed { return "ZCode is not installed" }
        if !exists { return "no sessions yet" }
        if schemaChanged { return "schema changed, not read" }
        if let lastError { return "not read: " + lastError }
        return "ok, \(cached.count) session(s)"
    }

    /// Every session ZCode wrote to inside `window` seconds, as logs; `agent(now:)` turns each into what the wing draws.
    /// `changed` is false when nothing under the directory moved since the last read.
    public func poll(now: Double, window: Double, changed: Bool) -> [SessionLog] {
        guard exists else {
            cached.removeAll()
            written.removeAll()
            return []
        }
        guard changed else { return Array(cached.values) }
        do {
            try read(now: now, since: now - window)
            schemaChanged = false
            lastError = nil
        } catch {
            // Locked by a migration or changed beyond recognition: what was read last stays, and the next change reads again.
            if error is SchemaChanged {
                cached.removeAll()
                written.removeAll()
                schemaChanged = true
            }
            if lastError != error.localizedDescription {
                NSLog("agents-notch: ZCode sessions not read: %@", error.localizedDescription)
            }
            lastError = error.localizedDescription
        }
        return Array(cached.values)
    }

    private func read(now: Double, since: Double) throws {
        let db = try Database(path: database.path)
        try db.check(Self.columns)
        let entries = db.hasTable("session_entry")
        if entries { try db.check(Self.entryColumns) }
        let usage = db.has(Self.usageColumns.table, Self.usageColumns.names)
        let previous = cached
        var rows: [SessionLog] = []
        var parents: Set<String> = []
        try db.sessions(since: Int64(since * 1000)) { id, parent, title, directory, created, updated, outcome in
            let created = created ?? 0, updated = updated ?? 0
            // A finished session whose row did not move has no new message or part.
            if let old = previous[id], written[id] == updated, old.turnEnded {
                rows.append(old)
                return
            }
            var log = SessionLog(id: id, vendor: .glm, parentId: parent)
            log.cwd = Self.folder(directory, drafts: drafts)
            if let parent {
                parents.insert(parent)
                // "sess_subagent_agent_<id>" keeps its description under the parent's "cli/agents".
                let name = String(id.dropFirst("sess_subagent_".count))
                log.subTitle = Self.subagentTitle(meta: agentsDirectory.appendingPathComponent(parent)
                    .appendingPathComponent(name).appendingPathComponent("metadata.json"))
            } else {
                // ZCode names a session after its first input, or with a title of its own.
                log.customTitle = LogText.clip(title)
                if log.customTitle == nil {
                    log.prompt = (try? db.firstPrompt(id)).flatMap { LogText.clip($0) }
                }
            }
            var parts: [Part] = []
            try db.recentParts(id, usage: usage) { parts.append($0) }
            Self.fill(&log, assistant: try db.lastAssistant(id), promptAt: try db.lastPrompt(id), parts: parts, outcome: outcome,
                      usage: usage, now: now)
            log.touch(updated)
            if log.effort == nil, let level = try db.reasoningLevel(id, entries: entries) { log.effort = Effort(level) }
            // The run starts with the person's prompt; a session without one starts when it was made.
            log.startedAt = log.turnStartedAt ?? created
            written[id] = updated
            rows.append(log)
        }
        // A subagent can still work while its parent's row went cold: the parent stays on the list above it.
        let known = Set(rows.map(\.id))
        for parent in parents.sorted() where !known.contains(parent) {
            if var log = try? db.cold(parent, entries: entries) {
                log.cwd = Self.folder(log.cwd, drafts: drafts)
                rows.append(log)
            }
        }
        cached = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        written = written.filter { cached[$0.key] != nil }
    }

    /// A draft has no project of its own: ZCode made a folder for it under its own workspace.
    static func folder(_ directory: String?, drafts: String) -> String? {
        guard let directory, !directory.isEmpty, !(directory + "/").hasPrefix(drafts) else { return nil }
        return directory
    }

    struct Part {
        var tool: String
        var status: String
        var input: Any?
        var question: String?
        var created: Double
        var updated: Double
        /// Scheduled and not finished: starting, or waiting for the person.
        var live: Bool { status == "pending" || status == "running" }
        /// ZCode asked the person whether this call may run and has no answer yet (`approval_status` is `requested`).
        /// The call is `running` by then, so only `tool_usage` tells it from one that works.
        var requested = false
    }

    struct Assistant {
        var model: String?
        var created: Double
        var completed: Double?
    }

    /// What one session's rows say, newest first in `parts`. `usage` is false for a store without `tool_usage`.
    static func fill(_ log: inout SessionLog, assistant: Assistant?, promptAt: Double?, parts: [Part], outcome: String?, usage: Bool, now: Double) {
        log.model = assistant?.model
        log.turnStartedAt = promptAt
        log.lastAt = 0
        log.touch([promptAt, assistant?.completed ?? assistant?.created, parts.map(\.updated).max()].compactMap { $0 }.max())
        let live = parts.filter(\.live)
        // The assistant row appears when an answer starts and is closed when the answer ends.
        let busy = (assistant.map { $0.completed == nil } ?? false) || !live.isEmpty
        // The outcome says how the last run ended. A prompt newer than the last answer opens a run that has no row yet.
        let newPrompt = (promptAt ?? 0) > (assistant?.completed ?? assistant?.created ?? 0)
        log.turnEnded = !busy && outcome != nil && !newPrompt
        // A run that was stopped, or died with an error, did not finish its work. Sessions older than the column have
        // an empty outcome: never recorded, not interrupted.
        log.interrupted = log.turnEnded && !(outcome ?? "").isEmpty && outcome != "completed"
        log.ask = nil
        log.activity = nil
        guard !log.turnEnded else { return }
        let running = live.contains { $0.status == "running" }
        // ZCode asks in its own window at the same time; without the hooks the notch only shows what it asks for.
        // The oldest call held up is the one asked about; newer ones only wait for their turn behind it.
        let lastMove = parts.compactMap { $0.updated > 0 ? $0.updated : nil }.max() ?? 0
        let stalled = now - lastMove >= Self.permissionWait
        let held = live.last(where: \.requested)
            ?? (usage || running || !stalled ? nil : live.last(where: { $0.status == "pending" }))
        if live.contains(where: { $0.tool == "AskUserQuestion" }), let q = live.compactMap(\.question).first {
            log.ask = Loc.t("question: ", "вопрос: ") + (LogText.clip(q, 60) ?? "")
        } else if let p = held {
            log.ask = ToolText.summary(p.tool, p.input)
        } else if let p = live.first(where: { $0.status == "running" }) ?? live.first {
            log.activity = ToolText.summary(p.tool, p.input)
        }
    }

    /// A subagent's title from its metadata.json: the description the parent gave it, else its profile.
    static func subagentTitle(meta url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), data.count <= 1 << 20,
              let r = try? JSONSerialization.jsonObject(with: data) as? Rec else { return nil }
        return LogText.clip(r["description"] as? String) ?? (r["profileSnapshot"] as? Rec)?["name"] as? String ?? r["profileId"] as? String
    }
}

private struct SchemaChanged: Error {}

/// One read-only connection and the statements the reader needs.
private final class Database {
    private let db: OpaquePointer

    init(path: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open"
            if let handle { sqlite3_close(handle) }
            throw POSIXError(.EIO, userInfo: [NSLocalizedDescriptionKey: message])
        }
        db = handle
        sqlite3_busy_timeout(handle, 25)
    }

    deinit { sqlite3_close(db) }

    func check(_ columns: [(table: String, names: [String])]) throws {
        for (table, names) in columns {
            var found = Set<String>()
            let statement = try Statement(db, "PRAGMA table_info(\(table))")
            while try statement.step() { if let name = statement.text(1) { found.insert(name) } }
            guard names.allSatisfy({ found.contains($0) }) else { throw SchemaChanged() }
        }
    }

    func hasTable(_ name: String) -> Bool {
        guard let statement = try? Statement(db, "PRAGMA table_info(\(name))") else { return false }
        return (try? statement.step()) == true
    }

    /// True when the table is there with every column named. Unlike `check` a missing one is not an error: the table is
    /// optional, and the reader goes without what it says.
    func has(_ table: String, _ names: [String]) -> Bool {
        hasTable(table) && (try? check([(table, names)])) != nil
    }

    /// Not-deleted, not-archived sessions, newest first.
    func sessions(since: Int64, _ row: (String, String?, String?, String?, Double?, Double?, String?) throws -> Void) throws {
        let statement = try Statement(db, """
            SELECT id, parent_id, title, directory, time_created, time_updated, last_outcome FROM session
            WHERE time_deleted IS NULL AND time_archived IS NULL AND time_updated > ?1 ORDER BY time_updated DESC LIMIT 400
            """)
        statement.bind(1, since)
        while try statement.step() {
            guard let id = statement.text(0) else { continue }
            try row(id, statement.text(1), statement.text(2), statement.text(3), statement.int(4).map(seconds),
                    statement.int(5).map(seconds), statement.text(6))
        }
    }

    func lastAssistant(_ id: String) throws -> GLMSessions.Assistant? {
        let statement = try Statement(db, """
            SELECT json_extract(data, '$.modelId'), json_extract(data, '$.time.created'), json_extract(data, '$.time.completed')
            FROM message WHERE session_id = ?1 AND json_extract(data, '$.role') = 'assistant'
            ORDER BY time_created DESC, rowid DESC LIMIT 1
            """)
        statement.bind(1, id)
        guard try statement.step(), let created = statement.int(1) else { return nil }
        return GLMSessions.Assistant(model: statement.text(0), created: seconds(created), completed: statement.int(2).map(seconds))
    }

    /// When the person last typed. Reminders and tool results are stored as `user` rows too; only this kind is a prompt.
    func lastPrompt(_ id: String) throws -> Double? {
        let statement = try Statement(db, """
            SELECT time_created FROM message WHERE session_id = ?1 AND json_extract(data, '$.semantics.kind') = 'user_prompt'
            ORDER BY time_created DESC LIMIT 1
            """)
        statement.bind(1, id)
        return try statement.step() ? statement.int(0).map(seconds) : nil
    }

    func firstPrompt(_ id: String) throws -> String? {
        let statement = try Statement(db, """
            SELECT json_extract(p.data, '$.text') FROM message m JOIN part p ON p.message_id = m.id
            WHERE m.session_id = ?1 AND json_extract(m.data, '$.semantics.kind') = 'user_prompt' AND json_extract(p.data, '$.type') = 'text'
            ORDER BY m.time_created, p.rowid LIMIT 1
            """)
        statement.bind(1, id)
        return try statement.step() ? statement.text(0) : nil
    }

    /// The newest tool parts, newest first. Only live ones need their input, so the large outputs are never carried over.
    /// With `usage`, each is joined to its row of `tool_usage` by the call id, which says whether ZCode asked about it.
    func recentParts(_ id: String, usage: Bool, _ row: (GLMSessions.Part) -> Void) throws {
        let join = usage ? """
            LEFT JOIN tool_usage u ON u.session_id = ?1 AND u.tool_call_id = json_extract(p.data, '$.callID')
            """ : ""
        let approval = usage ? ", u.approval_status" : ""
        let statement = try Statement(db, """
            SELECT json_extract(p.data, '$.tool'), json_extract(p.data, '$.state.status'), json_extract(p.data, '$.state.input'),
                   p.time_created, p.time_updated\(approval)
            FROM (SELECT rowid, data, time_created, time_updated FROM part WHERE session_id = ?1 ORDER BY rowid DESC LIMIT \(GLMSessions.recentParts)) p
            \(join)
            WHERE json_extract(p.data, '$.type') = 'tool'
            """)
        statement.bind(1, id)
        while try statement.step() {
            guard let tool = statement.text(0), let status = statement.text(1) else { continue }
            let input = statement.text(2).flatMap { $0.data(using: .utf8) }.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            var part = GLMSessions.Part(tool: tool, status: status, input: input, question: nil,
                                        created: seconds(statement.int(3) ?? 0), updated: seconds(statement.int(4) ?? 0))
            part.requested = usage && statement.text(5) == "requested"
            if tool == "AskUserQuestion", let questions = (input as? Rec)?["questions"] as? [Rec] {
                part.question = questions.compactMap { $0["question"] as? String }.first
            }
            row(part)
        }
    }

    func reasoningLevel(_ id: String, entries: Bool) throws -> String? {
        if entries, let level = try entryLevel(id) { return level }
        return try promptLevel(id)
    }

    private func entryLevel(_ id: String) throws -> String? {
        let statement = try Statement(db, """
            SELECT json_extract(data, '$.modelSelection.options.reasoningLevel') FROM session_entry
            WHERE session_id = ?1 AND type = 'runtime/model_selection' ORDER BY time_created DESC, rowid DESC LIMIT 1
            """)
        statement.bind(1, id)
        return try statement.step() ? statement.text(0) : nil
    }

    /// Every prompt row carries the model choice of its run.
    private func promptLevel(_ id: String) throws -> String? {
        let statement = try Statement(db, """
            SELECT json_extract(data, '$.modelSelection.options.reasoningLevel') FROM message
            WHERE session_id = ?1 AND json_extract(data, '$.semantics.kind') = 'user_prompt' ORDER BY time_created DESC LIMIT 1
            """)
        statement.bind(1, id)
        return try statement.step() ? statement.text(0) : nil
    }

    /// A parent outside the window, read without parts: it only has to stand above its working subagent.
    func cold(_ id: String, entries: Bool) throws -> SessionLog {
        let statement = try Statement(db, """
            SELECT title, directory, time_created, time_updated, last_outcome FROM session
            WHERE id = ?1 AND time_deleted IS NULL AND time_archived IS NULL
            """)
        statement.bind(1, id)
        guard try statement.step() else { throw POSIXError(.ENOENT) }
        var log = SessionLog(id: id, vendor: .glm)
        log.customTitle = statement.text(0).flatMap { LogText.clip($0) }
        log.cwd = statement.text(1)
        log.model = try lastAssistant(id)?.model
        log.effort = try reasoningLevel(id, entries: entries).flatMap { Effort($0) }
        let outcome = statement.text(4)
        log.turnEnded = outcome != nil
        log.interrupted = log.turnEnded && !(outcome ?? "").isEmpty && outcome != "completed"
        log.startedAt = seconds(statement.int(2) ?? 0)
        log.touch(seconds(statement.int(3) ?? 0))
        return log
    }

    private func seconds(_ ms: Int64) -> Double { Double(ms) / 1000 }
}

private final class Statement {
    private let handle: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(_ db: OpaquePointer, _ sql: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &handle, nil) == SQLITE_OK, let handle else {
            throw POSIXError(.EIO, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
        self.handle = handle
    }

    deinit { sqlite3_finalize(handle) }

    func bind(_ index: Int32, _ text: String) {
        _ = text.withCString { sqlite3_bind_text(handle, index, $0, -1, Self.transient) }
    }

    func bind(_ index: Int32, _ value: Int64) { sqlite3_bind_int64(handle, index, value) }

    /// True while a row is left. A locked or broken read fails the whole scan rather than ending it early.
    func step() throws -> Bool {
        switch sqlite3_step(handle) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        case let code: throw POSIXError(.EIO, userInfo: [NSLocalizedDescriptionKey: "sqlite \(code): \(String(cString: sqlite3_errmsg(sqlite3_db_handle(handle))))"])
        }
    }

    func text(_ index: Int32) -> String? {
        sqlite3_column_type(handle, index) == SQLITE_NULL ? nil : sqlite3_column_text(handle, index).map { String(cString: $0) }
    }

    func int(_ index: Int32) -> Int64? {
        sqlite3_column_type(handle, index) == SQLITE_NULL ? nil : sqlite3_column_int64(handle, index)
    }
}
