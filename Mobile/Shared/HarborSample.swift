import Foundation

/// Fictional tasks for WidgetKit's gallery and the opt-in tour.
enum HarborSample {
    static func feed(at date: Date = .now, advanced: Bool = false) -> Feed {
        let now = date.timeIntervalSince1970
        func row(_ n: Int, _ project: String, _ task: String, _ vendor: String,
                 _ action: MobileAction, _ age: Double, _ parent: Int? = nil, orca: Bool = false) -> MobileAgent {
            let state: MobileState = switch action {
            case .waiting: .waiting
            case .done: .done
            case .blocked: .blocked
            case .error: .error
            default: .working
            }
            return MobileAgent(id: id(n), source: orca ? .orca : .notch, provider: vendor,
                               state: state, project: project, task: task, action: action,
                               updatedAt: now - age, waitingSince: state.needsAttention ? now - age : nil,
                               parentID: parent.map(id), orcaID: orca ? "demo-orca-\(n)" : nil)
        }
        let laptop = MobileHost(id: id(90), name: "MacBook Pro", checkedAt: now, health: .online, agents: [
            row(1, "Atlas", tr("Review the map export", "Проверить экспорт карты"), "claude",
                advanced ? .testing : .waiting, advanced ? 15 : 14 * 60, orca: true),
            row(2, "North", tr("Cache offline routes", "Сохранить маршруты офлайн"), "codex", .editing, 38),
            row(3, "North", tr("Test deep links", "Проверить ссылки"), "codex", .testing, 81, 2),
            row(4, "Atlas", tr("Simplify trails", "Упростить линии троп"), "claude", .reviewing, 210),
            row(5, "Tide", tr("Chart labels", "Подписи на графике"), "codex", .done, 80 * 60)
        ])
        let studio = MobileHost(id: id(91), name: "Studio PC", checkedAt: now - 7, health: .online, agents: [
            row(6, "Beacon", tr("Choose a sound", "Выбрать звук сигнала"), "codex", .waiting, 4 * 60, orca: true),
            row(7, "Dawn", tr("Build the iPad layout", "Собрать версию для iPad"), "claude", .building, 130, orca: true),
            row(8, "Sail", tr("Check image sizes", "Проверить размеры фото"), "codex", .reading, 310, orca: true),
            row(9, "Beacon", tr("Audio presets", "Наборы звуков"), "claude", .done, 68 * 60, orca: true)
        ])
        return Feed(id: UUID(), mode: .demo,
                    snapshot: MobileSnapshot(generatedAt: now, hosts: [laptop, studio]), offline: false)
    }

    static func id(_ value: Int) -> String { MobileID.make("example", String(value)) }
}
