import SwiftUI
import NotchCore

extension AppSettings {
    func deskTitle(_ agent: Agent) -> String {
        if rowPartShown(.title) {
            return rows.titleSource == .branch ? agent.branch ?? agent.title : agent.title
        }
        if rowPartShown(.branch), let branch = agent.branch { return branch }
        return agent.vendor.title
    }
}

struct DeskItem: Identifiable {
    enum Route {
        case project(String), session(Agent), page(DeskPage), list(PanelScope), limits(Vendor)
        case launch, settings, prompts
    }
    let id: String
    let icon: String
    let name: String
    let note: String
    let tokens: String
    let route: Route

    @MainActor static func results(_ query: String, projects: [ProjectNode], settings: AppSettings, desk: WorkDesk, limits: [VendorLimits] = []) -> [DeskItem] {
        let q = query.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var words = q.split(separator: " ").map(String.init)
        var scope: AgentState?
        var today = false
        let filters: [(String,AgentState)] = [
            ("готово сегодня", .done), ("done today", .done), ("finished today", .done),
            ("ждут меня", .waiting), ("waiting for me", .waiting), ("ждут", .waiting), ("waiting", .waiting),
            ("ошибки", .error), ("errors", .error), ("в работе", .working), ("working", .working),
            ("готово", .done), ("done", .done)
        ]
        for (prefix, state) in filters where q == prefix || q.hasPrefix(prefix + " ") {
            today = prefix.hasSuffix("today") || prefix.hasSuffix("сегодня")
            scope = state
            words = q.dropFirst(prefix.count).split(separator: " ").map(String.init)
            break
        }
        let visible = PanelActivity.visible(projects, hideChildren: settings.rows.subagentTree == .hidden)
        let todayIDs = Set(desk.day.finished.map(\.id))
        let archived = desk.day.finished.filter { $0.state == .done && !$0.interrupted }
        let people = today ? archived + visible.filter {
            $0.state == .done && !$0.interrupted && !todayIDs.contains($0.id)
                && Calendar.current.isDateInToday(Date(timeIntervalSince1970: $0.lastAt))
        } : visible.filter { scope == nil || $0.state == scope }
        var items: [DeskItem] = []
        func add(_ id: String, _ symbol: String, _ title: String, _ note: String, _ tokens: String, _ route: Route) {
            items.append(DeskItem(id: id, icon: symbol, name: title, note: note, tokens: tokens, route: route))
        }
        if scope == nil {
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
        for a in people.sorted(by: { ($0.state, -$0.lastAt, $0.id) < ($1.state, -$1.lastAt, $1.id) }) {
            let title = settings.deskTitle(a)
            add("s/" + a.id, "", title, [a.vendor.title, a.project].joined(separator: " · "),
                [a.model, settings.rowPartShown(.branch) ? a.branch : nil,
                 settings.rowPartShown(.activity) ? a.activity : nil, a.worktree].compactMap { $0 }.joined(separator: " "), .session(a))
        }
        if scope == nil {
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
        let ranked = items.enumerated().compactMap { offset, item -> (Int, Int, Int, DeskItem)? in
            let fields = [item.name, item.note, item.tokens]
            guard words.allSatisfy({ word in fields.contains { $0.localizedStandardContains(word) } }) else { return nil }
            let title = item.name.lowercased()
            let score = q.isEmpty ? 0 : title == q ? 0 : title.hasPrefix(q) ? 1 : title.contains(q) ? 2 : 3
            let preference = desk.favorites.contains(item.id) ? -1 : (desk.recents.firstIndex(of: item.id) ?? 99)
            return (score, preference, offset, item)
        }
        return ranked.sorted { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }.map(\.3)
    }
}

struct DeskSearch: View {
    @ObservedObject var store: Store
    @ObservedObject var usage: UsageModel
    let model: DeskState
    let choose: (DeskItem.Route) -> Void
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool
    @EnvironmentObject private var settings: AppSettings

    private var results: [DeskItem] {
        DeskItem.results(model.query, projects: store.deskProjects, settings: settings, desk: store.desk, limits: usage.limits)
    }
    private func move(_ step: Int) {
        let values = results
        guard !values.isEmpty else { return }
        let index = values.firstIndex { $0.id == model.cursor } ?? 0
        model.cursor = values[(index + step + values.count) % values.count].id
    }
    private func run(_ value: DeskItem) {
        store.desk.used(value.id)
        choose(value.route)
    }

    var body: some View {
        @Bindable var state = model
        let items = results
        let active = items.first { $0.id == model.cursor }?.id ?? items.first?.id
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.accent)
                TextField(Loc.t("Project, agent or command", "Проект, агент или команда"), text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .medium, design: theme.design))
                    .foregroundStyle(Ink.strong).tint(theme.color(.accent)).focused($focused)
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onSubmit {
                        let current = results
                        if let value = current.first(where: { $0.id == model.cursor }) ?? current.first { run(value) }
                    }
                    .onChange(of: model.query) { _, _ in model.cursor = nil }
                    .onAppear { DispatchQueue.main.async { focused = true } }
                if !model.query.isEmpty {
                    PanelTool(icon: "xmark.circle.fill", title: Loc.t("Clear", "Очистить")) {
                        model.query = ""
                        focused = true
                    }
                }
            }
            .padding(.horizontal, 22).frame(height: 52)
            HStack(spacing: 6) {
                ForEach([Loc.t("Waiting for me", "Ждут меня"), Loc.t("Errors", "Ошибки"), Loc.t("Done today", "Готово сегодня")], id: \.self) { phrase in
                    Button(phrase) {
                        model.query = model.query == phrase ? "" : phrase
                        focused = true
                    }.buttonStyle(Pill(primary: model.query == phrase))
                }
                Spacer()
                Text(String(items.count)).foregroundStyle(Ink.dim).monospacedDigit()
            }
            .padding(.horizontal, 20).padding(.bottom, 14)
            Rectangle().fill(Ink.rule).frame(height: 1)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(items) { item in
                            DeskSearchLine(item: item, selected: item.id == active,
                                           pinned: store.desk.favorites.contains(item.id),
                                           recent: store.desk.recents.contains(item.id)) {
                                run(item)
                            } pin: {
                                store.desk.save(item.id)
                                model.cursor = item.id
                                focused = true
                            }.id(item.id)
                        }
                        if items.isEmpty {
                            DeskEmpty(icon: "magnifyingglass", title: Loc.t("Nothing found", "Ничего не найдено"),
                                      hint: Loc.t("Try a project, branch or agent name.", "Попробуйте название проекта, ветки или агента."))
                        }
                    }.padding(10)
                }
                .onChange(of: active) { _, id in if let id { reader.scrollTo(id) } }
                .onChange(of: model.query) { _, _ in if let first = items.first { reader.scrollTo(first.id, anchor: .top) } }
            }
            HStack {
                Text(Loc.t("↑↓  Choose     ↩  Open", "↑↓  Выбрать     ↩  Открыть"))
                Spacer()
                Text(Loc.t("★  Favorites first", "★  Избранное вверху"))
            }
            .foregroundStyle(Ink.secondary).font(.system(size: 11, weight: .medium)).padding(.horizontal, 22).frame(height: 35)
            .background(Ink.inset)
        }
    }
}

private struct DeskSearchLine: View {
    let item: DeskItem
    let selected, pinned, recent: Bool
    let run: () -> Void
    let pin: () -> Void
    @State private var hover = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Button(action: run) {
                HStack(spacing: 10) {
                    Group {
                        if case let .session(a) = item.route {
                            ResolvedVendorMark(vendor: a.vendor, state: a.state, isLight: a.isLight, size: 15)
                        } else {
                            Image(systemName: item.icon).foregroundStyle(selected ? Ink.accent : Ink.secondary)
                        }
                    }.frame(width: 24)
                    Text(item.name).foregroundStyle(Ink.strong).fontWeight(.medium)
                        .lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    if recent {
                        Image(systemName: "clock").font(.system(size: 10)).foregroundStyle(Ink.dim)
                            .accessibilityLabel(Loc.t("Recent", "Недавние"))
                    }
                    Spacer(minLength: 4)
                    Text(item.note).lineLimit(1).truncationMode(.middle).foregroundStyle(Ink.secondary)
                        .font(.system(size: 11.5)).frame(maxWidth: 222, alignment: .trailing)
                }.frame(minHeight: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            PanelTool(icon: pinned ? "star.fill" : "star", title: pinned ? Loc.t("Unpin", "Открепить") : Loc.t("Pin", "Закрепить"), action: pin)
                .opacity(pinned || selected || hover ? 1 : 0.45)
        }
        .padding(.horizontal, 9)
        .background(selected ? theme.color(.optionOn) : hover ? theme.color(.hover) : .clear,
                    in: RoundedRectangle(cornerRadius: min(theme.radius, 8)))
        .onHover { hover = $0 }
    }
}
