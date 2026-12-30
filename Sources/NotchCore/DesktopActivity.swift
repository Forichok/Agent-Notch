import Foundation
import CoreFoundation

/// A desktop execution can finish after the tool that started it has returned.
/// The argv and exit status come from the process, never from evaluating tool code.
struct DesktopCommand {
    let text: String
    let ok: Bool?
    let hasExactText: Bool

    init?(_ item: Rec) {
        guard item["type"] as? String == "CommandExecution",
              let argv = item["command"] as? [String], let program = argv.first, !program.isEmpty else { return nil }
        if argv.count == 3, ["sh", "bash", "zsh", "fish", "dash", "ksh"].contains((program as NSString).lastPathComponent),
           ["-lc", "-c"].contains(argv[1]) {
            text = argv[2]
            hasExactText = true
        } else {
            let quoted = argv.map(Self.quote)
            text = quoted.joined(separator: " ")
            hasExactText = argv == quoted
        }
        guard !text.isEmpty else { return nil }
        if ["failed", "declined"].contains(item["status"] as? String) {
            ok = false
        } else if let code = item["exit_code"] as? NSNumber, CFGetTypeID(code) != CFBooleanGetTypeID() {
            ok = (code as? Int).map { $0 == 0 }
        } else {
            ok = nil
        }
    }

    private static func quote(_ argument: String) -> String {
        if !argument.isEmpty, argument.allSatisfy({ $0.isLetter || $0.isNumber || "-_./=:,+@%".contains($0) }) {
            return argument
        }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Older logs have only tool calls. Keep those literal estimates until the
/// corresponding desktop item supplies the actual operation and its outcome.
struct DesktopActivity {
    struct Call {
        let id: String
        let wrapper: Bool
        let at: Double?
        let commands: Range<Int>
        let files: Range<Int>
        var observed = false
    }
    struct Unresolved {
        let index: Int
        let closedAt: Double?
    }
    var pending: [Call] = []
    var unnamed: [String: Double] = [:]
    var finishedProcesses: Set<String> = []
    var unresolved: [String: [Unresolved]] = [:]
    var items: Set<String> = []
    var confirmed: Set<Int> = []
    var discarded: Set<Int> = []
    var replaced: Set<Int> = []

    mutating func record(_ id: String?, wrapper: Bool, at: Double?, commands: Range<Int>, files: Range<Int>) {
        guard let id, wrapper || !commands.isEmpty || !files.isEmpty else { return }
        pending.append(Call(id: id, wrapper: wrapper, at: at, commands: commands, files: files))
    }

    mutating func close(_ id: String?, at end: Double?, commands: [CommandRun], processes: Set<String>) -> Bool {
        guard let id, let index = pending.lastIndex(where: { $0.id == id }) else { return false }
        let call = pending.remove(at: index)
        if call.wrapper && call.observed {
            // A cell may contain unused functions or a branch it never took. Once native
            // events are present, keep only the operations the desktop actually ran.
            replaced.formUnion(call.files)
            for i in call.commands where !confirmed.contains(i) { discarded.insert(i) }
        }
        // A cell can finish a test, start another and return only the second
        // process ID. Its last known running time is the output, not the cell start.
        if call.wrapper, !processes.isEmpty, call.observed || call.commands.count != 1 || processes.count > 1 {
            let last = call.commands.compactMap { commands[$0].finishedAt }.max()
            let reported = end ?? last ?? call.at
            for session in processes where !finishedProcesses.contains(session) {
                if let reported, unnamed[session] == nil { unnamed[session] = reported }
            }
        }
        if call.wrapper && !call.observed && processes.isEmpty {
            for i in call.commands where !confirmed.contains(i) {
                unresolved[commands[i].command, default: []].append(Unresolved(index: i, closedAt: end))
            }
        }
        return call.observed
    }

    /// A cell can keep its process ID private. If another identical call is in flight,
    /// only a process ID or an unambiguous launch time distinguishes their results.
    func candidates(_ text: String, started: Double?, in commands: [CommandRun]) -> [Int] {
        var matches: [Int] = []
        func eligible(_ i: Int) -> Bool {
            if confirmed.contains(i) || commands[i].command != text { return false }
            if let started, let at = commands[i].at, started < at { return false }
            return true
        }
        for earlier in unresolved[text] ?? [] where commands[earlier.index].ok == nil {
            if let started, let closed = earlier.closedAt, started > closed { continue }
            if eligible(earlier.index) { matches.append(earlier.index) }
        }
        for call in pending {
            for i in call.commands where eligible(i) { matches.append(i) }
        }
        return matches
    }
}

extension DetailState {
    mutating func completedDesktopItem(_ item: Rec, event: Rec, at timestamp: Any?) {
        guard let id = (item["id"] as? String)?.nilIfEmpty else { return }
        let logged = LogText.time(timestamp)
        let timing: ClosedRange<Double>? = {
            guard let start = Self.integer(event["started_at_ms"]), let end = Self.integer(event["completed_at_ms"]),
                  start >= 0, start <= end, let logged, Double(end) / 1000 <= logged else { return nil }
            return (Double(start) / 1000)...(Double(end) / 1000)
        }()
        let completed = timing?.upperBound ?? logged
        let cell = desktop.pending.lastIndex { call in
            call.wrapper && (call.at ?? -.infinity) <= (timing?.lowerBound ?? .infinity)
        }
        if let run = DesktopCommand(item) {
            guard desktop.items.insert(id).inserted else { return }
            let process = Self.sessionKey(item["process_id"])
            let unnamed = process.flatMap { desktop.unnamed.removeValue(forKey: $0) }
            let identified = commandIds[id] ?? process.flatMap { sessions[$0] }.flatMap { index in
                !desktop.confirmed.contains(index) && detail.commands[index].command == run.text ? index : nil
            }
            let matches = identified.map { [$0] } ?? (unnamed != nil ? []
                : desktop.candidates(run.text, started: timing?.lowerBound, in: detail.commands))
            guard matches.count < 2 else { return }
            let index = matches.first ?? detail.commands.count
            let inserted = index == detail.commands.count
            if inserted {
                command(id, run.text, timestamp)
            } else {
                commandIds[id] = index
                detail.commands[index].command = run.text
                desktop.discarded.remove(index)
            }
            if let start = timing?.lowerBound ?? unnamed { detail.commands[index].at = start }
            let cwd = Self.executionDirectory(item) ?? Self.executionDirectory(event)
            // A matched launch can carry what a native completion omits. A literal text match
            // alone does not establish that the earlier call used the same directory.
            let launchDirectory = identified == nil ? nil : detail.commands[index].executionDirectory
            detail.commands[index].executionDirectory = run.hasExactText ? cwd ?? launchDirectory : nil
            detail.commands[index].hasConfirmedStart = timing != nil
            if let call = desktop.pending.lastIndex(where: { $0.commands.contains(index) }) {
                desktop.pending[call].observed = true
            } else if inserted, unnamed == nil, let call = cell {
                // A completion matched by process ID belongs to an earlier cell. It must not
                // suppress the result of the unrelated cell that happens to be open now.
                desktop.pending[call].observed = true
            }
            let status = item["status"] as? String
            let ended = status == nil || ["completed", "failed", "declined"].contains(status)
            if ended, let process { desktop.finishedProcesses.insert(process) }
            result(id, ok: ended ? run.ok : nil, text: item["aggregated_output"] as? String ?? Self.eventError(item),
                   at: timestamp, native: true, completedAt: completed)
            desktop.confirmed.insert(index)
        } else if item["type"] as? String == "FileChange", let changes = item["changes"] as? Rec,
                  desktop.items.insert(id).inserted {
            var matches: [String: (origin: Int, ambiguous: Bool)] = [:]
            for (rawPath, rawChange) in changes {
                let path = resolvedFilePath(rawPath)
                let exact = desktopFileCalls[path]?.contains(id) == true
                let ambiguous = !exact && (desktopFileCalls[path]?.count ?? 0) > 1
                if let call = desktop.pending.lastIndex(where: { c in
                    (!exact || c.id == id) &&
                        c.files.contains { !desktop.replaced.contains($0) && fileEvents[$0].1.path == path }
                }), let i = desktop.pending[call].files.first(where: {
                    !desktop.replaced.contains($0) && fileEvents[$0].1.path == path
                }) {
                    desktop.replaced.insert(i)
                    desktop.pending[call].observed = true
                    let callId = desktop.pending[call].id
                    desktopFileCalls[path]?.remove(callId)
                    desktopFilePaths[callId]?.remove(path)
                    let destination = (rawChange as? Rec)?["move_path"] as? String ?? rawPath
                    matches[resolvedFilePath(destination)] = (i, ambiguous)
                }
            }
            fileCallId = nil
            if matches.isEmpty, let cell { desktop.pending[cell].observed = true }
            for change in DesktopFileChanges.read(item, at: completed) {
                let match = matches[resolvedFilePath(change.path)]
                let start = timing?.lowerBound ?? match.flatMap { fileEvents[$0.origin].1.at }
                    ?? cell.flatMap { desktop.pending[$0].at }
                let confirmedAt = completed.flatMap { end in
                    match?.ambiguous == true || start.map { end < $0 } == true ? nil : end
                }
                fileAt = confirmedAt == nil ? completed : start ?? completed
                file(change.path, added: change.added, removed: change.removed, confirmedAt: confirmedAt, origin: match?.origin)
            }
        }
    }
}
