import Foundation

struct LogBoundary: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let end: UInt64
    let isExec: Bool
    let execFingerprint: Int?
    let codexTurnId: String?
}

/// Finds recently written Claude Code and Codex session logs under a home folder and tails them, and reads ZCode's
/// GLM session store beside them. Read-only. Overlapping polls share one pending scan; only its owner returns a snapshot.
public final class LogScanner: @unchecked Sendable {
    private struct Tracked {
        var log: SessionLog
        let initial: SessionLog
        var offset: UInt64
        var isSubagent: Bool
        /// A `codex exec --json` event stream rather than a session file.
        var isExec = false
        var execTurn = ExecTurn()
        var device: dev_t?
        var inode: ino_t?
        var modified: Double = 0
        let physicalPath: String

        init(log: SessionLog, offset: UInt64, isSubagent: Bool, isExec: Bool = false, initial: SessionLog? = nil) {
            self.log = log
            physicalPath = log.path.map { ConfigRoots.physical(URL(fileURLWithPath: $0)).path } ?? ""
            self.initial = initial ?? log
            self.offset = offset
            self.isSubagent = isSubagent
            self.isExec = isExec
        }
    }

    // Observers report actual I/O without replacing filesystem operations.
    var didRead: ((Int) -> Void)?
    var didOpenTail: ((String) -> Void)?
    var didStat: ((String) -> Void)?
    var didList: ((String) -> Void)?

    private var claudeRoot: URL
    private var claudeSessions: URL
    private var codexRoot: URL
    private let config: ConfigRoots
    private let names = ProjectNames()
    private let fm = FileManager.default
    private var files: [String: Tracked] = [:]
    private var activeIDs: Set<Agent.ID> = []
    private let scanLock = NSLock()
    private var scanning = false
    private var pending: (Date, Double, FileChanges?)?
    private var liveFiles: [String: (String, ClaudeLive)] = [:]
    private var runs: [ExecRun] = []
    private struct DirectoryStamp: Equatable {
        let modified: Date
        let inode: UInt64
        let device: UInt64
    }
    private var codexDirectories: [String: (DirectoryStamp, [URL])] = [:]
    private var codexDays: [String: (newest: Double, checked: Double)] = [:]
    private var lastDiscovery: Double = 0
    public private(set) var nextRetentionExpiry: Date?
    private var lastRetention: Double?
    private let execRuns: () -> [ExecRun]
    private let rolloutParents: () -> [String: [String]]
    /// ZCode keeps no logs to tail: its sessions are read whole whenever its database changes.
    private let glm: GLMSessions
    private var glmDirectory = ""
    /// Keep ancestry after the process exits and across log resets.
    private var threadParents: [String: [String]] = [:]
    /// Exec logs whose process was running at the last discovery.
    private var execAlive: Set<String> = []

    /// A file not written for this long is neither picked up nor kept.
    public static let window: Double = SessionLog.keepDone
    /// First read of a long log starts this far from its end.
    static let tailBytes: UInt64 = 2 << 20

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, execRuns: @escaping () -> [ExecRun] = ExecRun.running,
                rolloutParents: (() -> [String: [String]])? = nil) {
        self.execRuns = execRuns
        config = ConfigRoots(home: home)
        claudeRoot = ConfigRoots.physical(ConfigRoots(home: home).logs(.claude))
        claudeSessions = ConfigRoots.physical(ConfigRoots(home: home).root(.claude).appendingPathComponent("sessions"))
        codexRoot = ConfigRoots.physical(ConfigRoots(home: home).logs(.codex))
        let root = ConfigRoots(home: home).logs(.codex)
        self.rolloutParents = rolloutParents ?? { Proc.rolloutParents(in: ConfigRoots.physical(root)) }
        glm = GLMSessions(home: home)
        glmDirectory = ConfigRoots.physical(glm.directory).path
    }

    /// Roots include configured locations even when they do not exist yet. ZCode's is watched only once it is there.
    public var watchRootPaths: [String] {
        [config.root(.claude).path, config.root(.codex).path] + (glm.installed ? [glm.root.path] : [])
    }

    public var watchDatabasePath: String { config.glmDatabase().path }

    public var watchPaths: [String] {
        // Keep both names so a link to a sibling cannot look like an ordinary direct child.
        let roots = [config.root(.claude).path, config.root(.codex).path,
                     config.logs(.claude).path, config.logs(.codex).path,
                     config.root(.claude).appendingPathComponent("sessions").path,
                     claudeRoot.path, claudeSessions.path, codexRoot.path]
        return Set(roots + (glm.exists ? [glmDirectory] : []) + runs.map(\.log)).sorted()
    }

    public func poll(now: Date = Date(), finishedRetention: Double = SessionLog.keepDone,
                     changes: FileChanges? = nil) -> [Agent]? {
        scanLock.lock()
        if scanning {
            let merged: FileChanges?
            if let old = pending { merged = (old.2 ?? .full).merging(changes ?? .full) }
            else { merged = changes }
            pending = (now, finishedRetention, merged)
            scanLock.unlock()
            return nil
        }
        scanning = true
        scanLock.unlock()
        var request = (now, finishedRetention, changes)
        while true {
            let result = scan(now: request.0, finishedRetention: request.1, changes: request.2)
            scanLock.lock()
            if let next = pending {
                pending = nil
                scanLock.unlock()
                request = next
            } else {
                scanning = false
                scanLock.unlock()
                return result
            }
        }
    }

    private func scan(now: Date, finishedRetention: Double, changes: FileChanges?) -> [Agent] {
        let t = now.timeIntervalSince1970
        let window = max(finishedRetention, SessionLog.longTool, 3_600)
        var changed = changes?.changedPaths.map { Set($0.map { ConfigRoots.physical(URL(fileURLWithPath: $0)).path }) }
        var full = changes == .full
        if full || changed?.isEmpty == false {
            let claude = ConfigRoots.physical(config.logs(.claude))
            let codex = ConfigRoots.physical(config.logs(.codex))
            let sessions = ConfigRoots.physical(config.root(.claude).appendingPathComponent("sessions"))
            if claude.path != claudeRoot.path || codex.path != codexRoot.path || sessions.path != claudeSessions.path {
                claudeRoot = claude
                codexRoot = codex
                claudeSessions = sessions
                files = files.filter { $0.value.isExec }
                full = true
            }
        }
        if full { changed = nil }
        if full {
            // A safety/drop scan must not trust directory stamps or cold-day caches.
            codexDirectories.removeAll()
            codexDays.removeAll()
        }
        if full || (changes == nil && (t - lastDiscovery >= 5 || lastRetention != finishedRetention)) {
            lastDiscovery = t
            lastRetention = finishedRetention
            discover(now: t, window: window)
        } else if let changed {
            discoverChanged(changed, now: t, window: window)
        }
        if changes?.refreshProcesses == true, !full {
            let previous = Set(runs.map(\.log))
            discoverProcesses()
            // Process exit may beat the delayed FSEvents delivery. Drain stdout before unwatching it.
            changed?.formUnion(previous.union(runs.map(\.log)).map { ConfigRoots.physical(URL(fileURLWithPath: $0)).path })
        }
        if changed == nil || changed?.contains(where: { contains($0, claudeSessions.path) }) == true {
            liveFiles.removeAll()
            for file in children(claudeSessions) where file.pathExtension == "json" { refreshLive(file) }
        } else if let changed {
            for path in changed where contains(claudeSessions.path, path) {
                let url = URL(fileURLWithPath: path)
                if url.pathExtension == "json" { refreshLive(url) }
                else {
                    liveFiles = liveFiles.filter { !contains(path, $0.key) }
                    for file in children(url) where file.pathExtension == "json" { refreshLive(file) }
                }
            }
        }
        // No directory listing or JSON parsing on liveness-only ticks.
        for path in Array(liveFiles.keys) {
            if let pid = liveFiles[path]?.1.pid { liveFiles[path]?.1.alive = pid > 0 && ClaudeLive.isRunning(pid) }
        }
        let live = Dictionary(liveFiles.values.map { ($0.0, $0.1) }, uniquingKeysWith: { a, b in a.alive ? a : b })
        execAlive = Set(runs.filter { ClaudeLive.isRunning($0.pid) }.map(\.log))
        let checkActiveEOF = changes?.refreshActiveLogs == true && changed?.isEmpty == true
        for path in Array(files.keys) {
            let follow = changes?.refreshActiveLogs == true && files[path].map { activeIDs.contains($0.log.id) } == true
            if follow || changed == nil || changed!.contains(where: { contains($0, path) || contains($0, files[path]?.physicalPath ?? path) }) || files[path]?.inode == nil {
                read(path, now: t, checkEOF: checkActiveEOF)
            }
            if let f = files[path], f.log.vendor == .codex, !f.isExec {
                files[path]?.log.parentCandidates = threadParents[f.log.id] ?? []
            }
            if let f = files[path], f.log.vendor == .claude {
                let l = live[f.log.parentId ?? f.log.id]
                files[path]?.log.live = l
                if f.log.parentId == nil, let pid = l?.pid, pid > 0, l?.alive == true { files[path]?.log.parentCandidates = parents(of: pid) }
            }
            if let f = files[path], f.isExec {
                // Legacy callers inject process snapshots; event callers check the cached pids.
                let alive = changes == nil ? runs.contains { $0.log == path } : execAlive.contains(path)
                files[path]?.log.live = ClaudeLive(status: f.log.turnEnded ? "idle" : "busy", waitingFor: nil, name: nil, alive: alive)
            }
        }
        readCodexParents(now: t)
        let threads = Set(files.values.filter { $0.log.vendor == .codex }.map { $0.log.id })
        threadParents = threadParents.filter { threads.contains($0.key) }
        // A retained exec thread has both a rollout and a stdout stream. Keep the rollout for
        // prompts, approvals and resuming; the stream still supplies its process ancestry.
        var logs = Dictionary(grouping: files.values, by: { "\($0.log.vendor.rawValue):\($0.log.id)" }).values.map { sources in
            let ordered = sources.sorted { a, b in
                if a.isExec != b.isExec { return !a.isExec }
                if a.log.live?.alive != b.log.live?.alive { return a.log.live?.alive == true }
                if a.log.lastAt != b.log.lastAt { return a.log.lastAt > b.log.lastAt }
                return (a.log.path ?? "") < (b.log.path ?? "")
            }
            var log = ordered[0].log
            if !ordered[0].isExec, let exec = ordered.first(where: { $0.isExec }) {
                let busy = exec.log.live?.alive == true && !exec.log.turnEnded
                let laterTurn = log.turnStartedAt.map { $0 > exec.modified } ?? false
                if busy || !laterTurn {
                    log.live = exec.log.live
                    log.turnEnded = exec.log.turnEnded
                    log.interrupted = exec.log.interrupted
                    log.lastAt = max(log.lastAt, exec.log.lastAt)
                    if log.ask != nil, busy { log.live?.status = "waiting" }
                }
            }
            for source in ordered {
                log.model = log.model ?? source.log.model
                log.effort = log.effort ?? source.log.effort
                for parent in source.log.parentCandidates where !log.parentCandidates.contains(parent) {
                    log.parentCandidates.append(parent)
                }
            }
            return log
        }
        // Read again on a full scan or an event under ZCode's database folder; a liveness tick keeps the last logs.
        logs += glm.poll(now: t, window: window, changed: changed == nil || changed!.contains { contains(glmDirectory, $0) })
        var agents = logs.compactMap { $0.agent(now: t, finishedRetention: finishedRetention, project: names.name(for:)) }
        // Retention cannot remove an ancestor while one of its descendants still works.
        let byId = Dictionary(logs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var known = Set(agents.map(\.id))
        var pending = agents.flatMap { a in [a.parentId].compactMap { $0 } + (byId[a.id]?.parentCandidates ?? []) }
        while let id = pending.popLast() {
            guard known.insert(id).inserted, let log = byId[id],
                  let parent = log.agent(now: t, finishedRetention: .infinity, project: names.name(for:)) else { continue }
            agents.append(parent)
            pending += [parent.parentId].compactMap { $0 } + log.parentCandidates
        }
        let candidates = Dictionary(logs.filter { !$0.parentCandidates.isEmpty }.map { ($0.id, $0.parentCandidates) },
                                    uniquingKeysWith: { a, _ in a })
        let picked = Lineage.resolve(candidates, known: Set(agents.map(\.id)))
        for i in agents.indices where agents[i].parentId == nil { agents[i].parentId = picked[agents[i].id] }
        agents = Tree.withHelpers(agents).filter { $0.state.isLive || t - $0.retainedAt < finishedRetention }
        for i in agents.indices where agents[i].state == .done {
            guard let path = agents[i].logPath, let source = files[path],
                  let device = source.device, let inode = source.inode else { continue }
            agents[i].logBoundary = LogBoundary(device: device, inode: inode, end: source.offset,
                isExec: source.isExec, execFingerprint: source.execTurn.fingerprint, codexTurnId: source.log.codexTurnId)
        }
        activeIDs = Set(agents.lazy.filter { $0.state.isLive }.map(\.id))
        nextRetentionExpiry = agents.filter { !$0.state.isLive }
            .map { Date(timeIntervalSince1970: $0.retainedAt + finishedRetention) }.min()
        let retained = Set(agents.map(\.id))
        files = files.filter { _, f in retained.contains(f.log.id) || f.modified > t - window }
        return agents
    }

    /// A fresh Codex helper names its parent even when the parent's rollout is cold.
    private func readCodexParents(now: Double) {
        var searched: Set<String> = []
        while true {
            let known = Set(files.values.map { $0.log.id })
            let missing = Set(files.values.compactMap { $0.log.vendor == .codex ? $0.log.parentId : nil })
                .subtracting(known).subtracting(searched)
            if missing.isEmpty { return }
            searched.formUnion(missing)
            for file in codexDirectories.values.flatMap({ $0.1 }) where file.pathExtension == "jsonl" && files[file.path] == nil {
                guard missing.contains(where: { file.lastPathComponent.hasSuffix("-\($0).jsonl") }) else { continue }
                track(codex: file)
                read(file.path, now: now)
            }
        }
    }

    // MARK: discovery

    private func discover(now: Double, window: Double) {
        let fresh = now - window
        discoverProcesses()
        for project in children(claudeRoot) {
            let items = children(project)
            let dates = Dictionary(uniqueKeysWithValues: items.filter { $0.pathExtension == "jsonl" }.map {
                ($0.lastPathComponent, mtime($0))
            })
            for item in items {
                if item.pathExtension == "jsonl" {
                    if files[item.path] == nil, (dates[item.lastPathComponent] ?? 0) > fresh { track(claude: item, parent: nil) }
                } else if (dates[item.lastPathComponent + ".jsonl"] ?? 0) > now - 86_400 {
                    for sub in subagentLogs(in: item) where files[sub.path] == nil && mtime(sub) > fresh {
                        let parent = project.appendingPathComponent(item.lastPathComponent + ".jsonl")
                        if files[parent.path] == nil { track(claude: parent, parent: nil) }
                        track(claude: sub, parent: item.lastPathComponent)
                    }
                }
            }
        }
        var visited: Set<String> = []
        func directories(_ dir: URL, digits: Int) -> [URL] {
            visited.insert(dir.path)
            return codexChildren(dir, now: now).filter {
                $0.lastPathComponent.count == digits && $0.lastPathComponent.allSatisfy(\.isNumber)
            }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
        for year in directories(codexRoot, digits: 4) {
            for month in directories(year, digits: 2) {
                for day in directories(month, digits: 2) {
                    visited.insert(day.path)
                    let previous = codexDirectories[day.path]
                    let items = codexChildren(day, now: now)
                    let changed = previous?.0 != codexDirectories[day.path]?.0 || previous?.1 != items
                    let date = day.lastPathComponent
                    let monthPath = day.deletingLastPathComponent()
                    let key = monthPath.deletingLastPathComponent().lastPathComponent + "/" + monthPath.lastPathComponent + "/" + date
                    let calendar = Calendar.current
                    let current = Date(timeIntervalSince1970: now)
                    let recentDays = [current, calendar.date(byAdding: .day, value: -1, to: current)!].map {
                        let c = calendar.dateComponents([.year, .month, .day], from: $0)
                        return String(format: "%04d/%02d/%02d", c.year!, c.month!, c.day!)
                    }
                    // Appends leave directory mtimes unchanged. Revisit cold folders within 60s.
                    if let cached = codexDays[day.path], !changed, !recentDays.contains(key),
                       cached.newest <= fresh, now - cached.checked < 55 { continue }
                    var newest: Double = 0
                    for file in items where file.pathExtension == "jsonl" {
                        let modified = mtime(file.path)
                        newest = max(newest, modified)
                        if modified > fresh, files[file.path] == nil { track(codex: file) }
                    }
                    codexDays[day.path] = (newest, now)
                }
            }
        }
        codexDirectories = codexDirectories.filter { visited.contains($0.key) }
        codexDays = codexDays.filter { visited.contains($0.key) }
    }

    private func discoverProcesses() {
        for (id, parents) in rolloutParents() {
            for parent in parents where !threadParents[id, default: []].contains(parent) {
                threadParents[id, default: []].append(parent)
            }
        }
        runs = execRuns()
        execAlive = Set(runs.map(\.log))
        for run in runs where files[run.log] == nil { track(exec: run) }
    }

    private func contains(_ root: String, _ path: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    private func refreshLive(_ file: URL) {
        liveFiles[file.path] = ClaudeLive.readFile(file)
    }

    /// An event for a directory visits only that subtree; a file event never lists its siblings.
    private func discoverChanged(_ paths: Set<String>, now: Double, window: Double) {
        let claudePath = claudeRoot.path
        let codexPath = codexRoot.path
        var listedDirectories: Set<String> = []
        func visit(_ url: URL) {
            let path = url.path
            let isCodex = contains(codexPath, path)
            guard isCodex || contains(claudePath, path) else { return }
            if url.pathExtension == "jsonl" {
                guard files[path] == nil, mtime(path) > now - window else { return }
                if isCodex { track(codex: url) }
                else {
                    let parts = Array(url.pathComponents.dropFirst(claudeRoot.pathComponents.count))
                    if parts.count == 2 { track(claude: url, parent: nil) }
                    else if parts.count >= 4, parts[2] == "subagents", url.lastPathComponent.hasPrefix("agent-") {
                        track(claude: url, parent: parts[1])
                    }
                }
            } else {
                var directory: ObjCBool = false
                if !listedDirectories.contains(path), fm.fileExists(atPath: path, isDirectory: &directory), directory.boolValue {
                    listedDirectories.insert(path)
                    for child in children(url) { visit(child) }
                }
            }
        }
        for path in paths {
            if contains(path, claudePath) { visit(claudeRoot) }
            if contains(path, codexPath) { visit(codexRoot) }
            if path != claudePath, path != codexPath,
               contains(claudePath, path) || contains(codexPath, path) { visit(URL(fileURLWithPath: path)) }
        }
    }

    private func codexChildren(_ dir: URL, now: Double) -> [URL] {
        didStat?(dir.path)
        guard let attributes = try? fm.attributesOfItem(atPath: dir.path),
              let modified = attributes[.modificationDate] as? Date,
              let inode = attributes[.systemFileNumber] as? UInt64,
              let device = attributes[.systemNumber] as? UInt64 else {
            codexDirectories.removeValue(forKey: dir.path)
            return []
        }
        let stamp = DirectoryStamp(modified: modified, inode: inode, device: device)
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: now))
        let today = String(format: "/%04d/%02d/%02d", c.year!, c.month!, c.day!)
        if !dir.path.hasSuffix(today), modified.timeIntervalSince1970 < now - 2,
           let cached = codexDirectories[dir.path], cached.0 == stamp { return cached.1 }
        didList?(dir.path)
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            codexDirectories.removeValue(forKey: dir.path)
            return []
        }
        codexDirectories[dir.path] = (stamp, items)
        return items
    }

    private func subagentLogs(in session: URL) -> [URL] {
        let dir = session.appendingPathComponent("subagents")
        let direct = children(dir).filter { $0.lastPathComponent.hasPrefix("agent-") && $0.pathExtension == "jsonl" }
        let workflows = children(dir.appendingPathComponent("workflows")).flatMap { run in
            children(run).filter { $0.lastPathComponent.hasPrefix("agent-") && $0.pathExtension == "jsonl" }
        }
        return direct + workflows
    }

    private func track(claude file: URL, parent: String?) {
        let base = file.deletingPathExtension().lastPathComponent
        var log: SessionLog
        if let parent {
            let meta = try? Data(contentsOf: file.deletingPathExtension().appendingPathExtension("meta.json"))
            let agentId = String(base.dropFirst("agent-".count))
            log = SessionLog(id: "\(parent)/\(agentId)", vendor: .claude, parentId: parent,
                             subTitle: ClaudeLine.subagentTitle(meta: meta))
        } else {
            log = SessionLog(id: base, vendor: .claude)
        }
        log.path = file.path
        files[file.path] = Tracked(log: log, offset: startOffset(file.path), isSubagent: parent != nil)
    }

    private func track(codex file: URL) {
        var log = SessionLog(id: file.deletingPathExtension().lastPathComponent, vendor: .codex)
        log.path = file.path
        let initial = log
        // The thread's identity and parent live in the first line, which a tail read would skip.
        if let first = firstLine(file.path), let r = try? JSONSerialization.jsonObject(with: first) as? Rec {
            CodexLine.apply(r, to: &log)
        }
        files[file.path] = Tracked(log: log, offset: startOffset(file.path), isSubagent: false, initial: initial)
    }

    private func track(exec run: ExecRun) {
        // Under a parent from another project the row says which project it works in.
        let folder = run.cwd.map { ($0 as NSString).lastPathComponent }
        let project = names.name(for: run.cwd)
        let title = folder == nil || folder == project ? project : "\(project) · \(folder ?? "")"
        var log = SessionLog(id: "exec:" + (run.log as NSString).lastPathComponent, vendor: .codex, subTitle: title)
        log.parentCandidates = run.parents
        log.resumable = false
        log.cwd = run.cwd
        log.model = run.model
        log.effort = run.effort
        log.path = run.log
        // A bounded tail can skip thread.started; identity must survive long exec streams.
        if let first = firstLine(run.log), let r = try? JSONSerialization.jsonObject(with: first) as? Rec,
           r["type"] as? String == "thread.started", let id = r["thread_id"] as? String, !id.isEmpty {
            log.id = id
        }
        files[run.log] = Tracked(log: log, offset: startOffset(run.log), isSubagent: false, isExec: true)
        files[run.log]?.execTurn.thread = log.id
    }

    private func parents(of pid: Int32) -> [String] {
        Lineage.parents(env: Proc.argsAndEnv(pid).1)
    }

    // MARK: reading

    private func read(_ path: String, now: Double, checkEOF: Bool = false) {
        guard var f = files[path] else { return }
        var info = stat()
        if checkEOF, let inode = f.inode {
            // Active-log ticks still check the path, including writes through a descriptor held open.
            didStat?(path)
            if stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
               info.st_ino == inode, info.st_dev == f.device, UInt64(exactly: info.st_size) == f.offset,
               modifiedTime(info) == f.modified { return }
        }
        guard let h = FileHandle(forReadingAtPath: path) else { return }
        defer { try? h.close() }
        didOpenTail?(path)
        didStat?(path)
        guard fstat(h.fileDescriptor, &info) == 0 else { return }
        let size = UInt64(max(0, info.st_size))
        let reset = size < f.offset || (f.inode != nil && (f.inode != info.st_ino || f.device != info.st_dev))
        if reset {
            f.log = f.initial
            f.execTurn = ExecTurn()
            if f.log.vendor == .codex, let first = firstLine(h, chunkBytes: 1),
               let r = try? JSONSerialization.jsonObject(with: first) as? Rec {
                if f.isExec {
                    ExecLine.apply(r, to: &f.log, at: now)
                    f.execTurn.thread = f.log.id
                } else { CodexLine.apply(r, to: &f.log) }
            }
            f.offset = size > Self.tailBytes ? size - Self.tailBytes : 0
        }
        if (f.inode == nil || reset), f.offset > 0, f.log.needsDesktopTitle {
            f.log.desktopPrompt = desktopPrompt(in: h)
        }
        f.modified = modifiedTime(info)
        f.inode = info.st_ino
        f.device = info.st_dev
        files[path] = f
        guard (try? h.seek(toOffset: f.offset)) != nil, let data = try? h.read(upToCount: Int(size - f.offset)), !data.isEmpty else { return }
        didRead?(data.count)
        // A tail read may start mid-line: that fragment fails to parse and is skipped like any bad line.
        var consumed = 0
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            while consumed < raw.count, let newline = memchr(base.advanced(by: consumed), 0x0A, raw.count - consumed) {
                let end = base.distance(to: UnsafeRawPointer(newline))
                let line = data[(data.startIndex + consumed)..<(data.startIndex + end)]
                if let r = try? JSONSerialization.jsonObject(with: line) as? Rec {
                    switch f.log.vendor {
                    case .claude: ClaudeLine.apply(r, to: &f.log, isSubagent: f.isSubagent)
                    case .codex where f.isExec:
                        f.execTurn.observe(r, line: line)
                        ExecLine.apply(r, to: &f.log, at: now)
                    case .codex: CodexLine.apply(r, to: &f.log)
                    // No file is tailed for GLM; its sessions come from the database whole.
                    case .glm: break
                    }
                }
                consumed = end + 1
            }
        }
        f.offset += UInt64(consumed)
        files[path] = f
    }

    /// Recover the title without replaying the old turn state from the head of the log.
    private func desktopPrompt(in h: FileHandle) -> String? {
        guard (try? h.seek(toOffset: 0)) != nil, let data = try? h.read(upToCount: 256 << 10) else { return nil }
        didRead?(data.count)
        for line in data.split(separator: 10, omittingEmptySubsequences: false).dropLast() {
            if let r = try? JSONSerialization.jsonObject(with: line) as? Rec,
               let prompt = CodexLine.desktopPrompt(r) { return prompt }
        }
        return nil
    }

    private func startOffset(_ path: String) -> UInt64 {
        didStat?(path)
        let size = (try? fm.attributesOfItem(atPath: path)[.size] as? UInt64) ?? 0
        return size > Self.tailBytes ? size - Self.tailBytes : 0
    }

    private func firstLine(_ path: String) -> Data? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        return firstLine(h, chunkBytes: 64 << 10)
    }

    private func firstLine(_ h: FileHandle, chunkBytes: Int) -> Data? {
        guard (try? h.seek(toOffset: 0)) != nil else { return nil }
        var buf = Data()
        // Resets read exactly through the newline; discovery keeps its chunked reads.
        while buf.count < 1 << 20, let chunk = try? h.read(upToCount: chunkBytes), !chunk.isEmpty {
            didRead?(chunk.count)
            if let nl = chunk.firstIndex(of: 0x0A) { return buf + chunk[..<nl] }
            buf += chunk
        }
        return buf.isEmpty ? nil : buf
    }

    private func children(_ dir: URL) -> [URL] {
        (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
    }

    private func mtime(_ path: String) -> Double {
        didStat?(path)
        var info = stat()
        guard stat(path, &info) == 0 else { return 0 }
        return modifiedTime(info)
    }

    private func modifiedTime(_ info: stat) -> Double {
        Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000
    }

    private func mtime(_ url: URL) -> Double {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
    }
}
