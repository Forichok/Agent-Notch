import Foundation
import NotchCore

struct DeskItem: Identifiable {
    enum Route {
        case project(String), session(Agent, focus: CardFocus? = nil), page(DeskPage), list(PanelScope), limits(Vendor)
        case request(PendingAsk, Agent)
        case launch, settings, prompts
    }
    let id: String
    let icon: String
    let name: String
    let note: String
    let tokens: String
    let route: Route

    var canPin: Bool {
        if case .request = route { return false }
        return true
    }

    var agent: Agent? {
        switch route {
        case .request(_, let agent), .session(let agent, _): agent
        default: nil
        }
    }

    /// One row per live ticket even when the log only describes the first one.
    @MainActor static func requests(_ pending: [PendingAsk], visible: [Agent], settings: AppSettings) -> [DeskItem] {
        let byID = Dictionary(visible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let requests = settings.answerFromNotch ? pending.filter {
            $0.delivery != .delivered && !$0.event.answeredElsewhere
        }.sorted { ($0.at, $0.ticket) < ($1.at, $1.ticket) } : []
        var items: [DeskItem] = []
        var tickets = Set<Int>()
        for ask in requests {
            let event = ask.event
            guard var agent = byID[event.agentKey], agent.vendor == event.vendor,
                  tickets.insert(ask.ticket).inserted else { continue }
            agent.state = ask.delivery == .notDelivered ? .error : .waiting
            let title = requestTitle(event)
            let owner = settings.deskTitle(agent)
            let note = owner == agent.vendor.title || owner == agent.project || owner.isEmpty
                ? agent.project : [agent.project, owner].filter { !$0.isEmpty }.joined(separator: " · ")
            let fields = [event.tool, event.detail, event.full, event.plan, event.message, agent.vendor.title,
                          settings.rowPartShown(.title) ? agent.title : nil, agent.model,
                          settings.rowPartShown(.branch) ? agent.branch : nil, agent.worktree]
                + event.questions.map { Optional($0.question) }
                + (event.proposedChange?.filePaths ?? []).map(Optional.some)
            agent.ask = event.askLine
            agent.activity = nil
            agent.hasPendingAsk = true
            items.append(DeskItem(id: "r/\(ask.ticket)", icon: "", name: title, note: note,
                                  tokens: fields.compactMap { $0 }.joined(separator: " "), route: .request(ask, agent)))
        }
        return items
    }

    struct Matches {
        let items: [DeskItem]
        let counts: [AgentState: Int]

        var highRisk: [DeskItem] {
            items.filter {
                guard case let .request(ask, _) = $0.route else { return false }
                return ask.delivery == .waiting && ask.event.isRisky
            }
        }
    }

    @MainActor static func results(_ query: DeskQuery, projects: [ProjectNode], settings: AppSettings,
                                   desk: WorkDesk, limits: [VendorLimits] = [], pending: [PendingAsk] = []) -> Matches {
        let source = PanelActivity.visible(projects, hideChildren: settings.rows.subagentTree == .hidden)
        let visible = settings.listFilter.apply(source).filter { settings.rows.showFinished || $0.state.isLive }
        var items = requests(pending, visible: visible, settings: settings)
        let requestAgents = Set(items.compactMap { $0.agent?.id })
        func add(_ id: String, _ symbol: String, _ title: String, _ note: String, _ tokens: String, _ route: Route) {
            items.append(DeskItem(id: id, icon: symbol, name: title, note: note, tokens: tokens, route: route))
        }
        if query.filter == nil {
            add("new", "plus", Loc.t("New agent", "Новый агент"), Loc.t("Choose a project and a CLI", "Выберите проект и агента"),
                "run start launch new agent создать начать новый агент запуск", .launch)
            add("recap", "tray.full", Loc.t("While you were away", "Пока вас не было"),
                DeskPage.recap.title, "since last summary сводка изменения итоги", .page(.recap))
            add("signals", "waveform.path.ecg", Loc.t("Check activity", "Проверить активность"),
                DeskPage.signals.title, "errors files context alert лимиты контекст ошибки пауза файлы сигналы", .page(.signals))
            add("day", "sun.horizon", Loc.t("Today's report", "Итоги дня"), Loc.t("Replay and GIF", "Таймлапс и GIF"),
                "report replay time lapse today gif видео сегодня день таймлапс", .page(.day))
            for project in projects {
                add("p/" + project.id, "folder", project.name, Loc.t("Project", "Проект"),
                    "project проект " + project.sessions.compactMap(\.agent.cwd).joined(separator: " "), .project(project.id))
            }
        }
        let calendar = Calendar.current
        let now = Date()
        let currentDay = calendar.isDate(desk.day.started, inSameDayAs: now)
        let completions = currentDay ? Set(desk.day.completions.map(\.agentID)) : []
        let remembered = desk.favorites.union(desk.recents)
        let present = Set(source.map(\.id))
        let archived = currentDay ? desk.day.archive.keys.compactMap { id in
            present.contains(id) ? nil : desk.archivedResult(id, settings: settings)
        } : []
        var seen = requestAgents
        let people = (visible + archived).filter { seen.insert($0.id).inserted }
            .sorted { ($0.state, -$0.lastAt, $0.id) < ($1.state, -$1.lastAt, $1.id) }
        for a in people {
            let title = settings.deskTitle(a)
            add("s/" + a.id, "", title, [a.vendor.title, a.project].joined(separator: " · "),
                [a.model, settings.rowPartShown(.branch) ? a.branch : nil,
                 settings.rowPartShown(.activity) ? a.activity : nil, a.worktree,
                 a.state == .waiting ? a.ask : nil].compactMap { $0 }.joined(separator: " "), .session(a))
        }
        if query.filter == nil {
            add("list", "list.bullet", Loc.t("Agent list", "Список агентов"), settings.shortcuts.list.display,
                "list all agents sessions список все агенты сессии", .list(.all))
            add("attention", "bell", Loc.t("Needs you", "Нужно ответить"), Loc.t("Requests and errors", "Запросы и ошибки"),
                "attention alerts approve approval requests внимание запросы разрешения", .list(.attention))
            add("prompts", "text.bubble", PromptText.menu, settings.shortcuts.vault.display, "prompts skills промпты скиллы", .prompts)
            for value in limits where settings.listFilter.shows(value.vendor) && settings.displayedLimits(value) != nil {
                let vendor = value.vendor
                add("limits/" + vendor.rawValue, "gauge.with.dots.needle.67percent", vendor.title, Loc.t("Limits", "Лимиты"),
                    "limits usage spend лимиты затраты", .limits(vendor))
            }
            add("settings", "gearshape", SettingsText.title, "⌘,", "settings appearance настройки оформление тема", .settings)
        }
        var counts: [AgentState: Int] = [:]
        let phrase = query.words.joined(separator: " ")
        let ranked = items.enumerated().compactMap { offset, item -> (Int, Int, Int, DeskItem)? in
            let fields = [item.name, item.note, item.tokens]
            guard query.words.allSatisfy({ word in fields.contains { $0.localizedStandardContains(word) } }) else { return nil }
            if let agent = item.agent {
                let today = agent.state == .done && !agent.interrupted && (
                    completions.contains(agent.id) || calendar.isDate(Date(timeIntervalSince1970: agent.lastAt), inSameDayAs: now)
                )
                if agent.state != .done || today { counts[agent.state, default: 0] += 1 }
                if let filter = query.filter, filter.state != agent.state || (filter == .today && !today) { return nil }
                // Outside "Done today", only remembered results can outlive the main list.
                if query.filter != .today && !present.contains(agent.id) && !remembered.contains(item.id) { return nil }
            }
            let title = item.name.lowercased()
            let score = phrase.isEmpty ? 0 : title == phrase ? 0 : title.hasPrefix(phrase) ? 1 : title.contains(phrase) ? 2 : 3
            if case let .request(_, agent) = item.route {
                // Filtering narrows the queue without changing the order of its pending requests.
                return agent.state == .waiting ? (-1, -2, offset, item) : (score, 99, offset, item)
            }
            let preference = desk.favorites.contains(item.id) ? -1 : (desk.recents.firstIndex(of: item.id) ?? 99)
            return (score, preference, offset, item)
        }
        let ordered = ranked.sorted { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }.map(\.3)
        return Matches(items: ordered, counts: counts)
    }

    private static func requestTitle(_ event: HookEvent) -> String {
        if let paths = event.proposedChange?.filePaths, let first = paths.first {
            return paths.count == 1 ? first : first + "  +\(paths.count - 1)"
        }
        if event.isQuestion { return event.questions.first?.question ?? event.askLine }
        if event.isPlan, let heading = firstLine(event.plan) {
            let text = heading.drop(while: { $0 == "#" || $0 == " " })
            if !text.isEmpty { return String(text) }
        }
        if !event.isPlan, let command = firstLine(event.full) ?? firstLine(event.detail) { return command }
        return event.askLine
    }

    private static func firstLine(_ text: String?) -> String? {
        text?.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline).first.map(String.init)
    }
}
