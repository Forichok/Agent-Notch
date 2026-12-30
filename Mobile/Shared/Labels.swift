import Foundation

private let russian = Bundle.main.preferredLocalizations.first?.hasPrefix("ru") == true

func tr(_ en: String, _ ru: String) -> String { russian ? ru : en }

extension MobileState {
    var label: String {
        switch self {
        case .working: tr("Working", "В работе")
        case .waiting: tr("Waiting", "Ждёт ответа")
        case .blocked: tr("Blocked", "Заблокирован")
        case .done: tr("Finished", "Готово")
        case .error: tr("Error", "Ошибка")
        case .unknown: tr("Unknown", "Статус неизвестен")
        }
    }

    var symbol: String {
        switch self {
        case .working: "play.fill"
        case .waiting: "bubble.left.fill"
        case .blocked: "pause.fill"
        case .done: "checkmark"
        case .error: "exclamationmark.triangle.fill"
        case .unknown: "questionmark"
        }
    }
}

extension MobileAction {
    var label: String {
        switch self {
        case .working: tr("Working", "Работает")
        case .monitoring: tr("Monitoring", "Наблюдает")
        case .thinking: tr("Thinking", "Думает")
        case .reading: tr("Reading files", "Читает файлы")
        case .searching: tr("Searching", "Ищет")
        case .editing: tr("Editing", "Правит код")
        case .testing: tr("Running tests", "Тестирует")
        case .building: tr("Building", "Собирает")
        case .running: tr("Running a command", "Выполняет команду")
        case .reviewing: tr("Reviewing", "Проверяет")
        case .waiting: MobileState.waiting.label
        case .blocked: MobileState.blocked.label
        case .done: MobileState.done.label
        case .error: MobileState.error.label
        case .unknown: MobileState.unknown.label
        }
    }
}

extension MobileAgent {
    var vendor: String {
        switch provider.lowercased() {
        case "codex": "Codex"
        case "claude": "Claude"
        case "glm": "GLM"
        case "orca": "Orca"
        default: provider.isEmpty ? tr("Agent", "Агент") : provider
        }
    }
    var genericTitle: Bool { task.isEmpty || task.caseInsensitiveCompare(vendor) == .orderedSame }
    var title: String {
        if genericTitle, !provider.isEmpty { return vendor + " · " + id.prefix(5).uppercased() }
        return task.isEmpty ? vendor : task
    }
    var subject: String { project.isEmpty ? vendor : project }
    var status: String { state == .working && action != .unknown ? action.label : state.label }
    var sourceLabel: String { source == .orca ? "Orca" : "Agent Notch" }
    var relevantTime: TimeInterval? { waitingSince ?? updatedAt }
}

extension MobileHost {
    var label: String { name.isEmpty ? tr("Computer", "Компьютер") : name }
}

extension MobileHealth {
    var label: String {
        switch self {
        case .online: tr("Reached", "На связи")
        case .partial: tr("Incomplete", "Неполные данные")
        case .offline: tr("Offline", "Нет связи")
        }
    }
}

extension MobileRoute {
    var key: String { url.absoluteString }
}

extension Scope {
    var label: String {
        switch self {
        case .everything: tr("All", "Все")
        case .attention: tr("Attention", "Внимание")
        case .working: tr("Working", "В работе")
        case .finished: tr("Done", "Готово")
        }
    }
}

enum Moment {
    static func date(_ t: TimeInterval) -> Date { Date(timeIntervalSince1970: t) }
    static func time(_ t: TimeInterval, now: Date = .now) -> String {
        let then = date(t)
        if Calendar.current.isDate(then, inSameDayAs: now) { return then.formatted(date: .omitted, time: .shortened) }
        return then.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    static func duration(_ t: TimeInterval?, at date: Date) -> String {
        guard let t else { return "—" }
        let seconds = max(date.timeIntervalSince1970 - t, 0)
        if seconds < 60 { return tr("<1m", "<1 м") }
        if seconds < 3600 { return tr("\(Int(seconds / 60))m", "\(Int(seconds / 60)) м") }
        if seconds < 86400 { return tr("\(Int(seconds / 3600))h", "\(Int(seconds / 3600)) ч") }
        return tr("\(Int(seconds / 86400))d", "\(Int(seconds / 86400)) д")
    }
}
