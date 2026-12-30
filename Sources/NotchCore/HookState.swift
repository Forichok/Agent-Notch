import Foundation

public enum AnswerDelivery: String, Sendable, Equatable {
    case waiting, sent, delivered, notDelivered
}

/// A permission request, retained until receipt or dismissal.
public struct PendingAsk: Identifiable, Equatable, Sendable {
    public let ticket: Int
    public let event: HookEvent
    public let at: Double
    public var delivery: AnswerDelivery = .waiting
    public var id: Int { ticket }
    public var toolUseID: String? { event.toolUseID }

    /// Only the last 30 seconds of the existing 100-second hook wait are shown.
    public func secondsRemaining(now: Double) -> Int? {
        let left = at + Double(HookInstaller.wait) - now
        guard delivery == .waiting, left > 0, left <= 30 else { return nil }
        return Int(ceil(left))
    }
}

/// What the hooks have said on top of the logs: open permission requests and prompts on screen in the agent's own window.
public struct HookState: Sendable, Equatable {
    public private(set) var pending: [PendingAsk] = []
    /// Agent key → what its own window asks right now, and since when.
    private(set) var shown: [String: Shown] = [:]

    struct Shown: Sendable, Equatable {
        var text: String
        var at: Double
    }

    private struct Turn: Sendable, Equatable {
        var at: Double
        var ended: Bool
        var interrupted: Bool
        /// Without a transcript match, only a prompt after receipt can supersede a Stop.
        var receiptOrdered: Bool
    }
    private var turns: [String: Turn] = [:]
    /// Tool hooks clear the overlay, but cannot erase evidence of a newer prompt.
    private var prompts: [String: Double] = [:]

    public init() {}

    /// Takes one event. Returns the tickets that went stale: the agent moved on without our answer, so they get `.pass`.
    public mutating func receive(_ e: HookEvent, ticket: Int?, now: Double) -> [Int] {
        // Some SubagentStop payloads name only the parent session. They say nothing about its turn.
        if e.name == "SubagentStop", e.agentId == nil { return [] }
        if ["Stop", "SubagentStop", "SessionEnd", "UserPromptSubmit"].contains(e.name) {
            let at = e.occurredAt ?? now
            if let prompt = prompts[e.agentKey], at < prompt { return [] }
            if let previous = turns[e.agentKey], at < previous.at { return [] }
            if e.name == "Stop" {
                let newerAsk = pending.contains { $0.event.agentKey == e.agentKey && $0.at > at }
                if newerAsk || (shown[e.agentKey].map { $0.at > at } ?? false) { return [] }
            }
            if e.name == "UserPromptSubmit" { prompts[e.agentKey] = at }
            let interrupted = e.name == "SessionEnd"
                && (turns[e.agentKey]?.ended != true || turns[e.agentKey]?.interrupted == true)
            turns[e.agentKey] = Turn(at: at, ended: e.name != "UserPromptSubmit", interrupted: interrupted,
                                    receiptOrdered: e.vendor == .claude && e.name == "Stop" && e.occurredAt == nil)
        } else if ["PreToolUse", "PostToolUse"].contains(e.name) {
            turns[e.agentKey] = nil
        }
        if let ticket {
            let stale = pending.filter { $0.event.agentKey == e.agentKey && $0.delivery == .notDelivered }
            pending.removeAll { p in stale.contains { $0.ticket == p.ticket } }
            pending.append(PendingAsk(ticket: ticket, event: e, at: now))
            return stale.map(\.ticket)
        }
        if e.isPromptShown {
            shown[e.agentKey] = Shown(text: LogText.clip(e.message, 60) ?? Loc.t("approval", "подтверждение"), at: now)
            return []
        }
        shown[e.agentKey] = nil
        let ended = ["Stop", "UserPromptSubmit", "SessionEnd", "SubagentStop"].contains(e.name)
        let finished = e.name == "PostToolUse" ? finishedTicket(for: e) : nil
        let stale = pending.filter { p in
            guard p.event.vendor == e.vendor else { return false }
            if e.name == "SessionEnd", p.event.sessionId == e.sessionId { return true }
            guard p.event.agentKey == e.agentKey else { return false }
            let nextTool = p.delivery == .notDelivered && e.name == "PreToolUse"
                && (e.toolUseID == nil || e.toolUseID != p.toolUseID)
            return ended || nextTool || p.ticket == finished
        }
        if e.name == "SessionEnd" { shown = shown.filter { !$0.key.hasPrefix(e.sessionId) } }
        pending.removeAll { p in stale.contains { $0.ticket == p.ticket } }
        return stale.map(\.ticket)
    }

    /// A file path never identifies an edit. A previous edit's PostToolUse can arrive after
    /// its receipt, leaving an unrelated request as the only pending edit to that file.
    /// For edits without IDs the helper connection closes its own ticket.
    private func finishedTicket(for event: HookEvent) -> Int? {
        let matches = pending.filter { ask in
            guard ask.event.vendor == event.vendor, ask.event.agentKey == event.agentKey else { return false }
            if let id = event.toolUseID { return ask.toolUseID == id }
            guard ask.toolUseID == nil, ask.event.proposedChange == nil,
                  let tool = event.tool, ask.event.tool == tool,
                  let full = event.full, !full.isEmpty, full.count < 4000 else { return false }
            return ask.event.full == full
        }
        return matches.count == 1 ? matches.first?.ticket : nil
    }

    /// Rejects a stale UI value or a duplicate click before it can reach the socket.
    @discardableResult
    public mutating func send(_ ask: PendingAsk) -> Bool {
        guard let i = pending.firstIndex(where: { $0.ticket == ask.ticket && $0.toolUseID == ask.toolUseID }),
              pending[i].delivery == .waiting else { return false }
        pending[i].delivery = .sent
        return true
    }

    public mutating func delivery(_ ticket: Int, _ status: AnswerDelivery) {
        guard let i = pending.firstIndex(where: { $0.ticket == ticket }) else { return }
        if status == .delivered {
            guard pending[i].delivery == .sent else { return }
            pending.remove(at: i)
        } else if status == .notDelivered {
            if pending[i].delivery == .waiting { pending.remove(at: i) }
            else { pending[i].delivery = status }
        } else if status == .sent && pending[i].delivery == .waiting {
            pending[i].delivery = status
        }
    }

    public mutating func resolve(_ ticket: Int) {
        pending.removeAll { $0.ticket == ticket }
    }

    private func expired(_ ask: PendingAsk, agents: Set<String>, now: Double) -> Bool {
        ask.delivery == .notDelivered && (!agents.contains(ask.event.agentKey) || now >= ask.at + 600)
    }

    /// Called after a scan, including scans whose agent list has not changed.
    @discardableResult
    public mutating func expire(agents: [Agent], now: Double) -> [Int] {
        guard pending.contains(where: { $0.delivery == .notDelivered }) else { return [] }
        let known = Set(agents.map(\.id))
        let stale = pending.filter { expired($0, agents: known, now: now) }.map(\.ticket)
        pending.removeAll { stale.contains($0.ticket) }
        return stale
    }

    /// The agents with hook knowledge laid over: open requests and shown prompts make them wait.
    /// A request from a session the logs do not show yet becomes its own row.
    public func apply(to agents: [Agent], now: Double, finishedRetention: Double = SessionLog.keepDone, project: (String?) -> String) -> [Agent] {
        output(for: agents, now: now, finishedRetention: finishedRetention, project: project).agents
    }

    /// Resolve deadlines alongside their visible rows. Replaying all rows at each possible
    /// timestamp costs a full tree traversal per session and misses inherited retention.
    public func output(for agents: [Agent], now: Double, finishedRetention: Double, project: (String?) -> String)
        -> (agents: [Agent], nextExpiry: Double?) {
        var nextExpiry: Double?
        func due(_ date: Double) {
            if date > now && date < (nextExpiry ?? .infinity) { nextExpiry = date }
        }
        let ids = Set(agents.map(\.id))
        let live = pending.filter { !expired($0, agents: ids, now: now) }
        let byAgent = Dictionary(live.map { ($0.event.agentKey, $0) }, uniquingKeysWith: { first, _ in first })
        var out = agents.map { a -> Agent in
            var a = a
            if let turn = turns[a.id], isCurrent(turn, for: a) {
                a.interrupted = turn.ended && ((a.interrupted && !a.interruptionInferred) || (turn.interrupted && !a.turnEnded))
                a.interruptionInferred = false
                a.turnEnded = turn.ended && !a.interrupted
                if turn.ended { a.retentionAt = max(a.retentionAt, turn.at) }
                a.state = turn.ended ? .done : .working
                a.inferredFromSilence = !turn.ended && now - turn.at >= SessionLog.longTool && a.inferredFromSilence
                a.requestedAt = nil
                a.ask = nil
                a.hasPendingAsk = false
                a.activity = a.interrupted ? SessionText.interrupted : nil
            }
            if let p = byAgent[a.id] {
                if p.delivery == .notDelivered { due(p.at + 600) }
                a.state = p.delivery == .notDelivered ? .error : .waiting
                a.requestedAt = p.at
                a.ask = p.event.askLine
                a.hasPendingAsk = true
            } else if let s = shown[a.id], now < s.at + 3600 {
                due(s.at + 3600)
                a.state = .waiting
                a.requestedAt = s.at
                a.ask = s.text
                a.hasPendingAsk = true
            }
            return a
        }
        var known = ids
        for p in live where !known.contains(p.event.agentKey) {
            let e = p.event
            known.insert(e.agentKey)
            out.append(Agent(id: e.agentKey, vendor: e.vendor, title: Loc.t("new session", "новая сессия"),
                             state: p.delivery == .notDelivered ? .error : .waiting,
                             project: project(e.cwd), parentId: e.agentId == nil ? nil : e.sessionId,
                             ask: e.askLine, startedAt: p.at, cwd: e.cwd, chatId: e.sessionId))
        }
        let rows = Tree.withHelpers(out).filter { a in
            guard a.state == .done, let turn = turns[a.id], turn.ended, isCurrent(turn, for: a) else { return true }
            let expiry = max(turn.at, a.retainedAt) + finishedRetention
            due(expiry)
            return now < expiry
        }
        return (rows, nextExpiry)
    }

    private func isCurrent(_ turn: Turn, for agent: Agent) -> Bool {
        let activity = turn.receiptOrdered ? agent.promptAt ?? 0 : agent.turnActivityAt ?? agent.lastAt
        return activity <= turn.at
    }
}
