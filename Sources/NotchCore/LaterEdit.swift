import Foundation

extension CommandRun {
    var passedInterval: ClosedRange<Double>? {
        guard ok == true, let at, let finishedAt, at.isFinite, finishedAt.isFinite, at <= finishedAt else { return nil }
        return at...finishedAt
    }

    public func hasLaterEdit(in files: [FileChange]) -> Bool {
        guard let interval = passedInterval else { return false }
        return files.contains { ($0.confirmedInterval?.lowerBound ?? -.infinity) > interval.upperBound }
    }

    var commandDigest: Int {
        var digest = Hasher()
        for byte in command.utf8 { digest.combine(byte) }
        return digest.finalize()
    }

    var testIdentity: TestCommandIdentity? {
        guard isTest, let executionDirectory, executionDirectory.hasPrefix("/"),
              !command.contains(where: { "&|;\n\r`$<>".contains($0) }) else { return nil }
        return TestCommandIdentity(digest: commandDigest, directory: executionDirectory)
    }
}

struct TestCommandIdentity: Hashable, Sendable {
    let digest: Int
    let directory: String
}

struct TestRunReference: Hashable, Sendable {
    let interval: ClosedRange<Double>
    let digest: Int

    init?(_ command: CommandRun) {
        guard let interval = command.passedInterval else { return nil }
        self.interval = interval
        digest = command.commandDigest
    }

    func command(in detail: AgentDetail) -> CommandRun? {
        let matches = detail.commands.filter { $0.passedInterval == interval && $0.commandDigest == digest && $0.isTest }
        return matches.count == 1 ? matches.first : nil
    }
}

struct TestAttempt: Sendable {
    let identity: TestCommandIdentity
    let at: Double
    let finishedAt: Double?
    let result: Bool?
    let passed: TestRunReference?
}

/// A confirmed write after a passing test in the same file's history.
public struct LaterEdit: Hashable, Sendable, Identifiable {
    public struct Rerun: Hashable, Sendable {
        public let agentID: Agent.ID
        fileprivate let run: TestRunReference
        fileprivate let identity: TestCommandIdentity
        public var finishedAt: Double { run.interval.upperBound }

        public func command(in detail: AgentDetail) -> CommandRun? {
            guard let command = run.command(in: detail), command.testIdentity == identity,
                  command.hasConfirmedStart else { return nil }
            return command
        }
    }

    public let agentID: Agent.ID
    public let editorID: Agent.ID
    public let file: String
    public let editedAt: Double
    private let test: TestRunReference
    public let rerun: Rerun?
    public var finishedAt: Double { test.interval.upperBound }
    public var id: String { "\(agentID.utf8.count):\(agentID)\(file)" }

    /// Resolve the original command from the open card. No command bodies are retained by the desk.
    public func command(in detail: AgentDetail) -> CommandRun? {
        test.command(in: detail)
    }

    public func matchesOriginal(_ other: Self) -> Bool {
        agentID == other.agentID && file == other.file && test == other.test
    }

    /// Only a plain, relative filename goes into a draft. The original command may include
    /// private arguments and stays in the log with its own separate copy button.
    private func draftPath(cwd: String?) -> String? {
        let path = CardFormat.path(file, cwd: cwd, home: "")
        guard !path.hasPrefix("/"), !path.isEmpty, path != ".", path.utf8.count <= 180,
              path.split(separator: "/").allSatisfy({ $0 != ".." }),
              path.allSatisfy({ $0.isLetter || $0.isNumber || "-_./".contains($0) }) else { return nil }
        return path
    }

    public func isRerunSuperseded(in detail: AgentDetail, cwd: String?) -> Bool {
        guard let rerun else { return false }
        let run = rerun.run.interval
        if let pending = detail.pendingCommandAt, pending >= run.lowerBound { return true }
        if detail.commands.contains(where: { command in
            guard command.ok != true, command.executionDirectory == rerun.identity.directory else { return false }
            let startedLater = command.at.map { $0.isFinite && $0 >= run.lowerBound } ?? false
            let failedLater = command.ok == false
                && (command.finishedAt.map { $0.isFinite && $0 >= run.upperBound } ?? false)
            return (startedLater || failedLater) && command.testIdentity == rerun.identity
        }) { return true }
        let folder = detail.meta.cwd ?? cwd
        return detail.files.contains { change in
            guard let confirmed = change.confirmedInterval, confirmed.upperBound >= run.lowerBound else { return false }
            return WorkReading.absolutePath(change.path, cwd: folder) == file
        }
    }

    public func coveragePrompt(in detail: AgentDetail, cwd: String?) -> String? {
        guard rerun?.command(in: detail) != nil, !isRerunSuperseded(in: detail, cwd: cwd),
              let path = draftPath(cwd: cwd) else { return nil }
        return Loc.t("The same command passed after the change to `\(path)`. Which test exercises the changed behavior? If none does, check it separately and report the result.",
                     "После правки `\(path)` та же команда прошла. Какой тест проверяет изменённое поведение? Если такого теста нет, проверь его отдельно и покажи результат.")
    }

    public func recheckPrompt(in detail: AgentDetail, cwd: String?) -> String? {
        guard rerun == nil, command(in: detail) != nil, let path = draftPath(cwd: cwd) else { return nil }
        return Loc.t("The file `\(path)` changed after the test passed. Check the current version and rerun the relevant test. Tell me which command you ran and how it ended.",
                     "После успешного теста изменился файл `\(path)`. Проверь текущую версию и повтори подходящий тест. Покажи команду и результат.")
    }

    public static func evaluate(readings: [Agent.ID: WorkReading], now: Double) -> [Self] {
        var writes: [String: [(start: Double, end: Double, agent: Agent.ID)]] = [:]
        var attempts: [TestCommandIdentity: [(agent: Agent.ID, attempt: TestAttempt)]] = [:]
        for (id, reading) in readings {
            for (file, edit) in reading.edits where edit.upperBound <= now {
                writes[file, default: []].append((edit.lowerBound, edit.upperBound, id))
            }
            for attempt in reading.testAttempts where attempt.at <= now {
                attempts[attempt.identity, default: []].append((id, attempt))
            }
        }

        var result: [Self] = []
        for (id, reading) in readings {
            guard let test = reading.passedTest, test.interval.upperBound <= now else { continue }
            for (file, own) in reading.edits where own.upperBound <= now {
                guard let history = writes[file], let edit = history.filter({ $0.start > test.interval.upperBound })
                    .max(by: { ($0.end, $0.start, $0.agent) < ($1.end, $1.start, $1.agent) }) else { continue }
                let lastConfirmation = history.map(\.end).max() ?? edit.end
                let rerun = reading.testIdentity.flatMap { identity in
                    matchingRerun(attempts[identity] ?? [], readings: readings, subject: id, after: lastConfirmation, now: now)
                }
                result.append(Self(agentID: id, editorID: edit.agent, file: file, editedAt: edit.end, test: test, rerun: rerun))
            }
        }
        return result.sorted { ($0.editedAt, $0.agentID, $0.file) > ($1.editedAt, $1.agentID, $1.file) }
    }

    private static func matchingRerun(_ attempts: [(agent: Agent.ID, attempt: TestAttempt)],
                                      readings: [Agent.ID: WorkReading], subject: Agent.ID, after confirmation: Double,
                                      now: Double) -> Rerun? {
        let later = attempts.filter { $0.agent != subject && $0.attempt.at > confirmation }
        guard let newest = later.max(by: { $0.attempt.at < $1.attempt.at }),
              later.filter({ $0.attempt.at == newest.attempt.at }).count == 1,
              let passed = newest.attempt.passed, passed.interval.upperBound <= now,
              (readings[newest.agent]?.pendingTestAt ?? -.infinity) < newest.attempt.at,
              !later.contains(where: { item in
                  guard item.attempt.result == false, let failed = item.attempt.finishedAt else { return false }
                  return failed >= passed.interval.upperBound && failed <= now
              }) else { return nil }
        return Rerun(agentID: newest.agent, run: passed, identity: newest.attempt.identity)
    }
}
