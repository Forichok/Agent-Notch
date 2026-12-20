import Foundation

public enum CardTab: String, CaseIterable, Sendable {
    case done, remaining, files, log, prompts
}

public enum CardContent {
    public static func tabs(blocks: [CardBlock]) -> [CardTab] {
        var seen = Set<CardTab>()
        return blocks.compactMap { CardTab(rawValue: $0.rawValue) }.filter { seen.insert($0).inserted }
    }

    /// Destinations for a session without completed work, respecting the saved tab order and visibility.
    public static func relatedTabs(_ detail: AgentDetail, blocks: [CardBlock]) -> [(tab: CardTab, count: Int)] {
        tabs(blocks: blocks).compactMap { tab in
            let count: Int
            switch tab {
            case .done: return nil
            case .remaining: count = plan(detail, tab: .remaining).count
            case .files: count = detail.files.count
            case .log:
                count = (blocks.contains(.commands) ? detail.commands.count : 0)
                    + (blocks.contains(.errors) ? detail.errors.count : 0)
            case .prompts:
                let history = prompts(detail)
                count = history.later.count + (history.start == nil ? 0 : 1)
            }
            return count > 0 ? (tab, count) : nil
        }
    }

    public static func plan(_ detail: AgentDetail, tab: CardTab) -> [PlanItem] {
        switch tab {
        case .done: detail.plan.filter { $0.status == .done }
        case .remaining: detail.plan.filter { $0.status == .active } + detail.plan.filter { $0.status == .todo }
        case .files, .log, .prompts: []
        }
    }

    /// Readers return log order; reverse it even when timestamps are absent.
    public static func commands(_ detail: AgentDetail, limit: Int = 30) -> [CommandRun] {
        Array(detail.commands.reversed().prefix(max(0, limit)))
    }

    /// The start stays apart; later prompts come newest first, without the start repeated.
    public static func prompts(_ detail: AgentDetail) -> (start: UserPrompt?, later: [UserPrompt]) {
        var later = detail.prompts
        if !detail.promptsExcludeStart, let start = detail.startPrompt, later.first == start { later.removeFirst() }
        return (detail.startPrompt, later.reversed())
    }

    public static func result(_ command: CommandRun) -> String {
        switch command.ok { case true: "✓"; case false: "✗"; case nil: "…" }
    }
}
