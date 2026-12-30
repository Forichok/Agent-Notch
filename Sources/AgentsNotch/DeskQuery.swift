import Foundation
import NotchCore

/// Chips and typed prefixes share a single source of truth, including aliases in either language.
struct DeskQuery {
    enum Filter: Equatable {
        case waiting, errors, working, today, done

        static let shortcuts: [Self] = [.waiting, .errors, .working, .today]

        var label: String {
            switch self {
            case .waiting: Loc.t("Waiting for me", "Ждут меня")
            case .errors: Loc.t("Errors", "Ошибки")
            case .working: Loc.t("Working", "В работе")
            case .today: Loc.t("Done today", "Готово сегодня")
            case .done: Loc.t("Done", "Готово")
            }
        }

        var state: AgentState {
            switch self {
            case .waiting: .waiting
            case .errors: .error
            case .working: .working
            case .today, .done: .done
            }
        }
    }

    private static let prefixes: [(String, Filter)] = [
        ("готово сегодня", .today), ("done today", .today), ("finished today", .today),
        ("ждут меня", .waiting), ("waiting for me", .waiting), ("ждут", .waiting), ("waiting", .waiting),
        ("ошибки", .errors), ("errors", .errors), ("в работе", .working), ("working", .working),
        ("готово", .done), ("done", .done)
    ]
    let filter: Filter?
    let terms: String
    let words: [String]

    init(_ raw: String) {
        let tokens = raw.split(whereSeparator: \.isWhitespace)
        let normalized = tokens.joined(separator: " ").lowercased()
        let prefix = Self.prefixes.first { normalized == $0.0 || normalized.hasPrefix($0.0 + " ") }
        filter = prefix?.1
        let remaining = tokens.dropFirst(prefix?.0.split(separator: " ").count ?? 0)
        terms = remaining.joined(separator: " ")
        words = remaining.map { $0.lowercased() }
    }

    func toggling(_ target: Filter) -> String {
        if filter == target { return terms }
        return terms.isEmpty ? target.label : target.label + " " + terms
    }
}
