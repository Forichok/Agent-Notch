import Foundation

public enum PlanStatus: String, Equatable, Sendable {
    case done, active, todo
    init(logValue: String?) {
        switch logValue {
        case "completed", "done": self = .done
        case "in_progress", "active": self = .active
        default: self = .todo
        }
    }
}

public struct PlanItem: Equatable, Sendable {
    public var text: String
    public var status: PlanStatus
    public init(text: String, status: PlanStatus) { self.text = text; self.status = status }
}

public struct FileChange: Equatable, Sendable {
    public var path: String
    public var added: Int
    public var removed: Int
    /// Latest file-event timestamp, used to count files for a finished run.
    public var at: Double?
    /// Time of the last confirmed write, if there is no later unconfirmed attempt.
    public var confirmedAt: Double?
    public init(path: String, added: Int, removed: Int, at: Double? = nil, confirmedAt: Double? = nil) {
        self.path = path; self.added = added; self.removed = removed; self.at = at
        self.confirmedAt = confirmedAt
    }
}

public struct CommandRun: Equatable, Sendable {
    public var command: String
    /// Hash printed by this command, never inferred from repository HEAD.
    public var commit: String?
    public var ok: Bool?
    public var at: Double?
    /// Time of the recorded final result.
    public var finishedAt: Double?
    /// Working directory attached to the full command, when the log identifies both.
    public internal(set) var executionDirectory: String?
    var hasConfirmedStart: Bool
    /// Shell predicates and filenames containing "test" say nothing about a test suite.
    public var isTest: Bool {
        let run = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !run.contains(where: { "|;\n".contains($0) }) else { return false }
        let components = run.components(separatedBy: "&&")
        guard components.dropLast().allSatisfy({ $0.trimmingCharacters(in: .whitespaces).hasPrefix("cd ") }),
              let last = components.last else { return false }
        var words = last.split(whereSeparator: \.isWhitespace).map(String.init)
        while let first = words.first, first.contains("=") { words.removeFirst() }
        guard !words.isEmpty else { return false }
        let name = (words.removeFirst() as NSString).lastPathComponent
        let dryRun: Set<String> = ["--help", "-h", "--version", "-V", "--collect-only", "--collectonly", "--co",
                                   "--no-run", "--list-tests", "--listTests", "--list", "--dry-run", "--showConfig",
                                   "--show-only", "--showconfig", "--fixtures", "--markers", "--setup-only", "--setup-plan"]
        guard !words.contains(where: { dryRun.contains(String($0.prefix(while: { $0 != "=" }))) }) else { return false }
        if name == "swift", words.prefix(2) == ["test", "list"] { return false }
        if name == "make", words.contains("-n") { return false }
        if name == "ctest", words.contains("-N") { return false }
        if ["pytest", "py.test", "jest", "vitest", "ctest", "xctest"].contains(name) { return true }
        if ["python", "python3"].contains(name) { return words.prefix(2) == ["-m", "pytest"] || words.prefix(2) == ["-m", "unittest"] }
        if ["sh", "bash", "zsh"].contains(name) {
            guard let script = words.first else { return false }
            return Self.testScript(script)
        }
        if Self.testScript(name) { return true }
        if ["npx", "yarn", "pnpm", "bun", "npm"].contains(name) {
            let action = words.first == "run" ? words.dropFirst().first : words.first
            return ["test", "vitest", "jest"].contains(action ?? "")
        }
        return ["swift", "cargo", "go", "make", "gradle", "gradlew", "dotnet", "mvn", "xcodebuild"].contains(name)
            && words.first == "test"
    }
    private static func testScript(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return name == "test.sh" || (name.hasPrefix("test-") && name.hasSuffix(".sh"))
    }
    public init(command: String, ok: Bool? = nil, at: Double? = nil, commit: String? = nil, finishedAt: Double? = nil,
                executionDirectory: String? = nil, hasConfirmedStart: Bool = true) {
        self.command = command; self.ok = ok; self.at = at; self.commit = commit
        self.finishedAt = finishedAt
        self.executionDirectory = executionDirectory
        self.hasConfirmedStart = hasConfirmedStart
    }
}

public struct DetailError: Equatable, Sendable {
    public var text: String
    public var count: Int
    public init(text: String, count: Int) { self.text = text; self.count = count }
}

/// Something the owner typed to the agent, not a harness insert or a tool result.
public struct UserPrompt: Equatable, Sendable {
    public var text: String
    public var at: Double?
    public init(text: String, at: Double? = nil) { self.text = text; self.at = at }
}

public struct DetailMeta: Equatable, Sendable {
    public var model: String?
    public var effort: Effort?
    public var startedAt: Double?
    public var lastAt: Double?
    public var cwd: String?
    public var branch: String?
    public var worktree: String?
    public init(model: String? = nil, effort: Effort? = nil, startedAt: Double? = nil,
                lastAt: Double? = nil, cwd: String? = nil, branch: String? = nil, worktree: String? = nil) {
        self.model = model; self.effort = effort; self.startedAt = startedAt; self.lastAt = lastAt
        self.cwd = cwd; self.branch = branch; self.worktree = worktree
    }
}

public struct AgentDetail: Equatable, Sendable {
    public var plan: [PlanItem]
    public var files: [FileChange]
    public var commands: [CommandRun]
    /// A desktop process may have a session ID before its actual command is known.
    var pendingCommandAt: Double?

    /// Results can arrive out of order. An earlier success cannot vouch for a later retry.
    public func latestTest(since: Double? = nil) -> CommandRun? {
        var latest: CommandRun?
        for command in commands.reversed() {
            if let since, let at = command.at, at < since { continue }
            if let current = latest, (current.at ?? .infinity) >= (command.at ?? -.infinity) { continue }
            if command.isTest { latest = command }
        }
        if let pendingCommandAt, latest?.ok == true, pendingCommandAt >= (latest?.at ?? -.infinity) { return nil }
        return latest
    }
    public var lastMessage: String?
    public var errors: [DetailError]
    public var meta: DetailMeta
    /// Log order, newest last; capped, so the first one may be gone in a long session.
    public var prompts: [UserPrompt]
    public var promptsLimited = false
    /// A later message can repeat the initial text, including when both have no timestamp.
    var promptsExcludeStart = false
    /// What the session began with, kept even when the log is read from its tail.
    public var startPrompt: UserPrompt?
    public init(plan: [PlanItem] = [], files: [FileChange] = [], commands: [CommandRun] = [],
                lastMessage: String? = nil, errors: [DetailError] = [], meta: DetailMeta = DetailMeta(),
                prompts: [UserPrompt] = [], startPrompt: UserPrompt? = nil) {
        self.plan = plan; self.files = files; self.commands = commands
        self.lastMessage = lastMessage; self.errors = errors; self.meta = meta
        self.prompts = prompts; self.startPrompt = startPrompt
    }
}
