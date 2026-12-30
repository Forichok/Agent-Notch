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

struct DeskSearch: View {
    @ObservedObject var store: Store
    @ObservedObject var usage: UsageModel
    let model: DeskState
    let choose: (DeskItem.Route) -> Void
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool
    @Environment(\.themeSnapshot) private var snapshot
    @EnvironmentObject private var settings: AppSettings

    private func matches(_ query: DeskQuery) -> DeskItem.Matches {
        DeskItem.results(query, projects: store.deskProjects, settings: settings, desk: store.desk,
                         limits: usage.limits, pending: store.hooks.pending)
    }

    private func selection(in items: [DeskItem]) -> DeskItem? {
        guard let cursor = model.cursor else { return items.first }
        return items.first { $0.id == cursor }
    }

    private func run(_ value: DeskItem) {
        model.cursor = value.id
        store.desk.used(value.id)
        choose(value.route)
    }

    var body: some View {
        @Bindable var state = model
        let searchTheme = DeskInk.theme(theme.id, on: .search)
        let searchPrompt = Loc.t("Project, agent or command", "Проект, агент или команда")
        let query = DeskQuery(model.query)
        let matches = matches(query)
        let items = matches.items
        let highRisk = matches.highRisk
        let active = selection(in: items)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(DeskInk.searchIcon(theme.id))
                TextField(searchPrompt, text: $state.query,
                          prompt: Text(searchPrompt).foregroundStyle(searchTheme.color(.secondary)))
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .medium, design: theme.design))
                    .foregroundStyle(Ink.strong).tint(searchTheme.color(.accent)).focused($focused)
                    .onKeyPress(.upArrow) { model.move(-1, in: store); return .handled }
                    .onKeyPress(.downArrow) { model.move(1, in: store); return .handled }
                    .onChange(of: focused) { _, value in model.editingSearch = value }
                    .onChange(of: model.explaining) { _, value in focused = !value }
                    .onDisappear { model.editingSearch = false }
                    .onSubmit {
                        // The field editor can submit before SwiftUI refreshes its previous closure.
                        let current = self.matches(DeskQuery(model.query)).items
                        if let value = selection(in: current) { run(value) }
                    }
                    .onChange(of: model.inspection) { _, target in
                        if target == nil { DispatchQueue.main.async { focused = true } }
                    }
                    .onAppear { if !snapshot { DispatchQueue.main.async { focused = true } } }
                if !model.query.isEmpty {
                    PanelTool(icon: "xmark.circle.fill", title: Loc.t("Clear", "Очистить")) {
                        model.query = ""
                        focused = true
                    }
                }
                if let first = highRisk.first {
                    let title = Loc.t("Open oldest high-risk request", "Открыть самый ранний опасный запрос")
                    Button { run(first) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text(Loc.t("High risk", "Опасно"))
                            Text(String(highRisk.count)).monospacedDigit()
                        }
                        .font(.system(size: 12, weight: .semibold, design: theme.design))
                        .foregroundStyle(Ink.error).fixedSize()
                        .padding(.horizontal, 8).frame(minHeight: 28)
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Ink.error.opacity(0.5)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(model.explaining)
                    .accessibilityLabel(title).accessibilityValue(String(highRisk.count)).help(title)
                }
            }
            .padding(.horizontal, 22).frame(height: 52)
            HStack(spacing: 6) {
                ForEach(DeskQuery.Filter.shortcuts, id: \.state) { filter in
                    let count = matches.counts[filter.state, default: 0]
                    let on = query.filter == filter
                    Button {
                        model.query = DeskQuery(model.query).toggling(filter)
                        focused = true
                    } label: {
                        HStack(spacing: 5) {
                            Text(filter.label)
                            Text(String(count)).monospacedDigit()
                        }
                    }
                    .buttonStyle(Pill(primary: on))
                    .accessibilityLabel(filter.label).accessibilityValue(String(count))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer()
                if query.filter == nil {
                    Text(Loc.t("Found \(items.count)", "Найдено \(items.count)"))
                        .font(.system(size: 11)).foregroundStyle(Ink.dim).monospacedDigit()
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 14)
            Rectangle().fill(Ink.rule).frame(height: 1)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(items) { item in
                            DeskSearchLine(item: item, selected: item.id == active?.id,
                                           pinned: store.desk.favorites.contains(item.id),
                                           recent: store.desk.recents.contains(item.id)) {
                                run(item)
                            } pin: {
                                store.desk.save(item.id)
                                if model.inspection == nil { model.cursor = item.id }
                                focused = true
                            }.id(item.id)
                        }
                        if items.isEmpty {
                            if query.filter == .waiting && query.terms.isEmpty {
                                DeskEmpty(icon: "checkmark.circle", title: Loc.t("No pending requests", "Все запросы разобраны"),
                                          hint: Loc.t("New questions and approvals will appear here.",
                                                      "Здесь появятся новые вопросы и запросы на разрешение."))
                            } else {
                                DeskEmpty(icon: "magnifyingglass", title: Loc.t("Nothing found", "Ничего не найдено"),
                                          hint: Loc.t("Try another filter, project, branch or command.",
                                                      "Смените фильтр или уточните проект, ветку или команду."))
                            }
                        }
                    }.padding(10)
                }
                .onChange(of: active?.id) { _, id in if let id { reader.scrollTo(id) } }
                .onChange(of: items.map(\.id), initial: true) { _, ids in
                    if model.cursor == nil { model.cursor = ids.first }
                }
                .onChange(of: model.query) { _, _ in
                    if model.cursor == nil { model.cursor = items.first?.id }
                    if let first = items.first { reader.scrollTo(first.id, anchor: .top) }
                }
            }
            HStack {
                if model.explaining {
                    Spacer()
                    Text(Loc.t("Esc  Discard note", "Esc  Отменить ввод"))
                } else {
                    Text(Loc.t("↑↓  Choose     ↩  Open", "↑↓  Выбрать     ↩  Открыть"))
                    Spacer()
                    if model.inspection != nil {
                        Text(Loc.t("Esc  Back to results", "Esc  К результатам"))
                    } else {
                        Text(Loc.t("★  Pin to top", "★  Закрепить"))
                    }
                }
            }
            .foregroundStyle(Ink.secondary).font(.system(size: 11, weight: .medium)).padding(.horizontal, 22).frame(height: 35)
            .background(Ink.inset)
        }
        .environment(\.theme, searchTheme)
    }
}

struct DeskSearchLine: View {
    let item: DeskItem
    var selected = false
    var pinned = false
    var recent = false
    let run: () -> Void
    var pin: (() -> Void)? = nil
    @State private var hover = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Button(action: run) {
                if case let .request(ask, agent) = item.route {
                    DeskRequestLine(item: item, ask: ask, agent: agent)
                } else {
                    standardLine
                }
            }
            .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            if item.canPin, let pin {
                PanelTool(icon: pinned ? "star.fill" : "star", title: pinned ? Loc.t("Unpin", "Открепить") : Loc.t("Pin", "Закрепить"), action: pin)
            }
        }
        .padding(.horizontal, 9)
        .background(selected ? theme.color(.optionOn) : hover ? theme.color(.hover) : .clear,
                    in: RoundedRectangle(cornerRadius: min(theme.radius, 8)))
        .onHover { hover = $0 }
    }

    private var note: some View {
        Text(verbatim: item.note).lineLimit(1).truncationMode(.middle)
            .font(.system(size: 11.5)).foregroundStyle(Ink.secondary)
    }

    private var standardLine: some View {
        let session = item.agent
        return HStack(spacing: 10) {
            Group {
                if let session {
                    ResolvedVendorMark(vendor: session.vendor, state: session.state, isLight: session.isLight, size: 15)
                } else {
                    Image(systemName: item.icon).foregroundStyle(selected ? Ink.accent : Ink.secondary)
                }
            }.frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.name).foregroundStyle(Ink.strong).fontWeight(.medium)
                    .lineLimit(1).truncationMode(.middle)
                if session != nil { note }
            }
            .layoutPriority(1)
            if recent {
                Image(systemName: "clock").font(.system(size: 10)).foregroundStyle(Ink.dim)
                    .accessibilityLabel(Loc.t("Recent", "Недавние"))
            }
            Spacer(minLength: 4)
            if let session {
                Text(session.state == .waiting ? Loc.t("In agent window", "В окне агента") : CardState.label(session))
                    .foregroundStyle(CardState.ink(session)).font(.system(size: 11, weight: .medium)).fixedSize()
            } else {
                note.frame(maxWidth: 200, alignment: .trailing)
            }
        }.frame(minHeight: session == nil ? 40 : 44).contentShape(Rectangle())
    }
}

private struct DeskRequestLine: View {
    let item: DeskItem
    let ask: PendingAsk
    let agent: Agent
    @Environment(\.theme) private var theme

    private var kind: String {
        if ask.delivery == .notDelivered { return Loc.t("Unconfirmed", "Нет подтверждения") }
        if ask.delivery == .sent { return DeliveryText.sent }
        if ask.event.isRisky { return Loc.t("High risk", "Опасно") }
        if ask.event.isQuestion { return Loc.t("Question", "Вопрос") }
        if ask.event.isPlan { return Loc.t("Plan", "План") }
        if let tool = ask.event.tool, tool.count <= 12 { return tool }
        return Loc.t("Permission", "Разрешение")
    }

    var body: some View {
        let warning = ask.event.isRisky || ask.delivery == .notDelivered
        HStack(spacing: 10) {
            ResolvedVendorMark(vendor: agent.vendor, state: agent.state, isLight: agent.isLight, size: 17)
                .frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: item.name)
                    .font(.system(size: 13, weight: .medium, design: ask.event.isQuestion || ask.event.isPlan ? theme.design : .monospaced))
                    .foregroundStyle(Ink.strong)
                Text(agent.vendor.title + " · " + item.note)
                    .font(.system(size: 11.5)).foregroundStyle(Ink.secondary)
            }
            .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 5) {
                SurfaceTimeline(every: 1) { date in
                    if let seconds = ask.secondsRemaining(now: date.timeIntervalSince1970) {
                        Label(Loc.t("\(seconds)s", "\(seconds) с"), systemImage: "timer")
                            .monospacedDigit().accessibilityLabel(DeliveryText.countdown(seconds))
                    }
                }
                if warning { Image(systemName: "exclamationmark.triangle.fill") }
                Text(kind)
            }
            .foregroundStyle(warning ? Ink.error : Ink.waiting)
            .font(.system(size: 11, weight: .semibold)).fixedSize()
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium))
                .foregroundStyle(Ink.secondary).frame(width: 24).accessibilityHidden(true)
        }
        .frame(minHeight: 55).contentShape(Rectangle())
    }
}
