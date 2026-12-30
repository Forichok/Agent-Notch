import Foundation

/// Words of the finish toast, in one place.
private enum FinishText {
    static var done: String { Loc.t("done", "готово") }
    static var testsOk: String { Loc.t("tests ✓", "тесты ✓") }
    static var testsFailed: String { Loc.t("tests ✗", "тесты ✗") }
    static var commit: String { Loc.t("commit", "коммит") }
    static func files(_ n: Int) -> String {
        if !Loc.isRussian { return n == 1 ? "1 file" : "\(n) files" }
        let last = n % 10, tens = n % 100
        let word = tens >= 11 && tens <= 14 ? "файлов" : last == 1 ? "файл" : (2...4).contains(last) ? "файла" : "файлов"
        return "\(n) \(word)"
    }
}

/// The one line of the toast and the preview under it, built from what DetailReader read.
public enum FinishSummary {
    /// A `git commit` command, also behind `git -C dir` or `cd x && git commit`.
    static func isCommit(_ c: CommandRun) -> Bool {
        guard c.command.contains("commit"), c.command.contains("git"),
              let invocation = c.command.components(separatedBy: "&&").last else { return false }
        let git = #"^\s*(?:[^\s;&|]+/)?git(?:\s+(?:-c|-C)\s+(?:'[^']+'|"[^"]+"|\S+))*\s+commit(?:\s|\z)"#
        return invocation.range(of: git, options: .regularExpression) != nil
            && invocation.range(of: #"\s(?:--dry-run|--help|-h)(?:\s|\z)"#, options: .regularExpression) == nil
    }

    private static func committed(_ c: CommandRun) -> Bool {
        guard c.ok != false, isCommit(c) else { return false }
        if c.commit != nil { return true }
        // A compound shell command can return 0 after a failed commit.
        let git = c.command.components(separatedBy: "&&")
        guard git.count == 1 || (git.count == 2 && git[0].trimmingCharacters(in: .whitespaces).hasPrefix("cd ")) else { return false }
        return c.ok == true && git.last?.contains(where: { "|;\n&".contains($0) }) == false
    }

    /// The commands of this run: those stamped before `since` belong to earlier work. Unstamped ones stay.
    static func recent(_ detail: AgentDetail, since: Double?) -> [CommandRun] {
        detail.commands.filter { c in since.map { s in c.at.map { $0 >= s } ?? true } ?? true }
    }

    /// Files changed in this run; unstamped ones stay, like commands.
    static func recentFiles(_ detail: AgentDetail, since: Double?) -> [FileChange] {
        detail.files.filter { f in since.map { s in f.at.map { $0 >= s } ?? true } ?? true }
    }

    /// Require a successful command or its actual hash. Seeing an invocation is insufficient.
    public static func madeCommit(_ detail: AgentDetail, since: Double?) -> Bool {
        recent(detail, since: since).contains(where: committed)
    }

    /// "done · 3 files · tests ✓ · commit abc123". Parts with nothing to say are left out.
    public static func line(_ detail: AgentDetail, since: Double? = nil) -> String {
        let commands = recent(detail, since: since)
        var parts = [FinishText.done]
        let files = recentFiles(detail, since: since)
        if !files.isEmpty { parts.append(FinishText.files(files.count)) }
        if let test = detail.latestTest(since: since), let ok = test.ok {
            if ok && test.hasLaterEdit(in: files) {
                parts.append(Loc.t("edited after tests", "правки после тестов"))
            } else {
                parts.append(ok ? FinishText.testsOk : FinishText.testsFailed)
            }
        }
        let left = detail.plan.filter { $0.status != .done }.count
        if left > 0 { parts.append(Loc.t("\(left) of \(detail.plan.count) left", "осталось \(left) из \(detail.plan.count)")) }
        if let run = commands.last(where: committed) {
            parts.append([FinishText.commit, run.commit].compactMap { $0 }.joined(separator: " "))
        }
        return parts.joined(separator: " · ")
    }

    /// The first non-empty line of the agent's last message.
    public static func preview(_ detail: AgentDetail, limit: Int = 140) -> String? {
        let first = detail.lastMessage?.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        return first.flatMap { LogText.clip($0, limit) }
    }
}

/// An agent that went from working to done.
public struct Finished: Equatable, Sendable {
    public let snapshot: Workday.Finish
    public var agent: Agent { snapshot.agent }
    /// When it was first seen working in this run; commands older than this are not part of it.
    public var workedSince: Double { snapshot.completion.since.timeIntervalSince1970 }
}

/// Spots root sessions that finish. Subagents never count: the parent reports for them.
public struct FinishWatcher: Sendable {
    private var working: [String: Double] = [:]

    public init() {}

    /// Feed every poll. The first poll only learns who is working, so starting the app announces nothing.
    public mutating func update(_ agents: [Agent], now: Double) -> [Finished] {
        var out: [Finished] = []
        var next: [String: Double] = [:]
        for a in Tree.withHelpers(agents) where a.parentId == nil {
            // A pause to ask for permission or an error does not end the run: its start time is kept.
            if a.state != .done { if a.state == .working || working[a.id] != nil { next[a.id] = working[a.id] ?? now } }
            else if !a.interrupted, let since = working[a.id] {
                let completion = Workday.Completion(agentID: a.id, project: a.project,
                    since: Date(timeIntervalSince1970: since), at: Date(timeIntervalSince1970: now))
                out.append(Finished(snapshot: Workday.Finish(agent: a, completion: completion)))
            }
        }
        working = next
        return out
    }
}
