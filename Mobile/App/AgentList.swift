import SwiftUI

struct AgentList: View {
    @Environment(Roster.self) private var model
    @State private var searching = false
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        @Bindable var roster = model
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 15) {
                    Overview()
                        .id("top")
                    if model.machine != nil && model.chosenMachine == nil {
                        ContentUnavailableView {
                            Label(tr("Computer unavailable", "Машина недоступна"), systemImage: "desktopcomputer")
                        } description: {
                            Text(tr("This computer isn’t in the current snapshot.", "В этой сводке нет выбранной машины."))
                        } actions: {
                            Button(tr("All computers", "Все машины")) { model.choose(nil) }
                        }
                    } else {
                        if let notice { Notice(text: notice) }
                        if searching {
                            HStack {
                                Image(systemName: "magnifyingglass").foregroundStyle(Harbor.secondary)
                                TextField(tr("Project, agent, or computer", "Проект, агент или машина"), text: $roster.search)
                                    .focused($focused)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .accessibilityIdentifier("agents.query")
                                Button { clearSearch() } label: { Image(systemName: "xmark.circle.fill") }
                                    .accessibilityLabel(tr("Close search", "Закрыть поиск"))
                            }
                            .padding(12)
                            .background(Harbor.card, in: RoundedRectangle(cornerRadius: 15))
                        }
                        if typeSize.isAccessibilitySize {
                            Picker(tr("Show", "Показывать"), selection: $roster.scope) {
                                ForEach(Scope.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.menu)
                        } else {
                            Picker(tr("Show", "Показывать"), selection: $roster.scope) {
                                ForEach(Scope.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("agents.scope")
                        }
                        if model.rows.isEmpty {
                            ContentUnavailableView {
                                Label(model.search.isEmpty ? tr("Nothing here", "Здесь пока пусто") :
                                      tr("No results", "Ничего не найдено"),
                                      systemImage: model.search.isEmpty ? "tray" : "magnifyingglass")
                            } description: {
                                Text(emptyHelp)
                            } actions: {
                                if model.scope != .everything || !model.search.isEmpty || model.machine != nil {
                                    Button(tr("Show all", "Показать всех")) { clearSearch(); model.open(.overview) }
                                }
                            }
                        } else {
                            sections
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24).padding(.top, 6)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Harbor.base.ignoresSafeArea())
            .refreshable { await model.update() }
            .onChange(of: model.scope) { _, _ in reader.scrollTo("top", anchor: .top) }
            .onChange(of: model.machine) { _, _ in reader.scrollTo("top", anchor: .top) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.feed.snapshot?.generatedAt) { await model.confirmImport() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { computerMenu }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    if searching { clearSearch() }
                    else { searching = true; focused = true }
                } label: { Image(systemName: searching ? "xmark" : "magnifyingglass") }
                    .accessibilityIdentifier("agents.search")
                    .accessibilityLabel(tr("Search", "Поиск"))
                if model.feed.paired {
                    Button { Task { await model.update() } } label: {
                        if model.updating { ProgressView() }
                        else { Image(systemName: "arrow.clockwise") }
                    }
                    .accessibilityLabel(tr("Refresh", "Обновить"))
                    .disabled(model.updating)
                }
                Button { model.settings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityIdentifier("agents.settings")
                    .accessibilityLabel(tr("Settings", "Настройки"))
            }
        }
    }

    private func clearSearch() {
        searching = false
        model.search = ""
        focused = false
    }

    private var notice: String? {
        if model.feed.redacted {
            return tr("Details hidden by the Mac’s privacy setting.", "Защита экрана на Mac скрыла подробности.")
        }
        if model.feed.offline {
            return tr("Mac unreachable. Showing the last saved snapshot.", "Mac недоступен. Показан последний снимок.")
        }
        if model.board.groups.contains(where: { $0.host.health != .online }) {
            return tr("Some data is missing. Check computers in Settings.",
                      "Данные неполные. Откройте настройки, чтобы проверить машины.")
        }
        return nil
    }

    private var emptyHelp: String {
        if !model.search.isEmpty {
            return tr("Try a project name or a task title.", "Попробуйте название проекта или задачи.")
        }
        switch model.scope {
        case .working: return tr("No agents are working.", "Сейчас никто не работает.")
        case .finished: return tr("Nothing finished in the last day.", "За сутки не было завершённых задач.")
        case .attention: return tr("No requests or errors in this snapshot.", "В этой сводке нет запросов и ошибок.")
        case .everything: return tr("No tasks in the last day.", "За сутки нет задач.")
        }
    }

    private var computerMenu: some View {
        Menu {
            Button {
                model.choose(nil)
            } label: {
                Label(tr("All computers", "Все машины"), systemImage: model.machine == nil ? "checkmark" : "square.grid.2x2")
            }
            if !model.feed.redacted {
                ForEach(model.allMachines.filter(\.selectable), id: \.id) { host in
                    Button { model.choose(host.id) } label: {
                        Label(host.label, systemImage: model.machine == host.id ? "checkmark" : "desktopcomputer")
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(model.chosenMachine?.label ?? tr("All computers", "Все машины"))
                    .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
        }
        .accessibilityIdentifier("agents.computers")
    }

    private var sections: some View {
        let rows = model.rows
        let queries = !model.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let folded = !queries && model.scope == .everything
        let included = folded ? model.board.rows : rows
        let totals = [included.filter { $0.agent.state.needsAttention }.count,
                      included.filter { $0.agent.state == .working }.count,
                      included.filter { $0.agent.state == .unknown }.count,
                      included.filter { $0.agent.state == .done }.count]
        let buckets = [
            (tr("Needs attention", "Нужно внимание"), rows.filter { $0.agent.state.needsAttention }),
            (tr("Working", "В работе"), rows.filter { $0.agent.state == .working }),
            (tr("Unknown status", "Статус неизвестен"), rows.filter { $0.agent.state == .unknown }),
            (tr("Finished in 24h", "Завершены за сутки"), rows.filter { $0.agent.state == .done })
        ]
        return ForEach(buckets.indices, id: \.self) { index in
            let bucket = buckets[index]
            if !bucket.1.isEmpty {
                Section {
                    LazyVStack(spacing: 0) {
                        ForEach(bucket.1) { row in
                            if row.id != bucket.1.first?.id {
                                Rectangle().fill(Harbor.rule).frame(height: 1).padding(.leading, 50)
                            }
                            AgentButton(row: row, replacing: true, showParent: queries || row.agent.parentID != nil)
                        }
                    }
                    .background(Harbor.card)
                    .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                } header: {
                    HStack(spacing: 7) {
                        Text(bucket.0).font(.headline)
                        Text("\(totals[index])").font(.subheadline.weight(.semibold))
                            .monospacedDigit().foregroundStyle(Harbor.secondary)
                        if let count = folded ? totals[index] - bucket.1.count : nil, count > 0 {
                            Label(tr("\(count) nested", "Внутри задач · \(count)"), systemImage: "arrow.turn.down.right")
                                .font(.caption).foregroundStyle(Harbor.secondary)
                        }
                    }.padding(.leading, 3)
                }
            }
        }
    }
}

struct Overview: View {
    @Environment(Roster.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let board = model.board
        let feed = model.feed
        let done = board.rows.filter { $0.agent.state == .done }.count
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 6) {
                Text("Agent Notch").font(.subheadline.bold())
                Spacer(minLength: 0)
                if let time = board.capturedAt {
                    let prefix = feed.mode == .demo ? tr("Demo", "Пример") :
                        feed.offline || model.chosenMachine?.health == .offline ? tr("Offline", "Нет связи") :
                        feed.mode == .saved ? tr("Saved", "Снимок") : tr("Updated", "Обновлено")
                    Text(prefix + " · " + Moment.time(time))
                        .font(.caption.weight(.medium)).monospacedDigit()
                        .padding(.vertical, 4).padding(.horizontal, 8)
                        .background(Harbor.night.opacity(0.76), in: Capsule())
                        .accessibilityIdentifier("agents.timestamp")
                }
            }
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading) {
                    count(board.attention, .attention, Harbor.warm)
                    count(board.working, .working, Harbor.surf)
                    count(done, .finished, Harbor.mint)
                }
            } else {
                HStack(spacing: 8) {
                    count(board.attention, .attention, Harbor.warm)
                    count(board.working, .working, Harbor.surf)
                    count(done, .finished, Harbor.mint)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .foregroundStyle(Harbor.text)
        .background {
            ZStack {
                HarborImage()
                LinearGradient(colors: [Harbor.night.opacity(0.76), Harbor.night.opacity(0.42), Harbor.night.opacity(0.10)],
                               startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.clear, Harbor.night.opacity(0.82)], startPoint: .center, endPoint: .bottom)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func count(_ n: Int, _ scope: Scope, _ color: Color) -> some View {
        Button {
            model.scope = model.scope == scope ? .everything : scope
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(n)").font(.title.bold()).foregroundStyle(color).monospacedDigit()
                    .contentTransition(.numericText())
                Text(scope.label).font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("overview." + scope.rawValue)
    }
}

struct AgentButton: View {
    let row: AgentRow
    var replacing = false
    var showParent = false
    var showComputer = true
    @Environment(Roster.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 24

    var body: some View {
        let item = row.agent
        Button {
            if replacing { model.path = [row.id] }
            else if let i = model.path.firstIndex(of: row.id) { model.path = Array(model.path.prefix(through: i)) }
            else { model.path.append(row.id) }
        } label: {
            HStack(alignment: .top, spacing: 11) {
                if !typeSize.isAccessibilitySize { AgentPixel(agent: item, size: min(size, 35)).padding(.top, 2) }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if showParent && item.parentID != nil { Image(systemName: "arrow.turn.down.right").font(.caption) }
                        Text(item.subject).font(.subheadline.bold()).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        if !typeSize.isAccessibilitySize {
                            Spacer(minLength: 4)
                            StatusText(agent: item).font(.caption).lineLimit(1).layoutPriority(1)
                        }
                    }
                    if typeSize.isAccessibilitySize { StatusText(agent: item).font(.caption) }
                    if !item.task.isEmpty && item.title != item.subject {
                        Text(item.title).font(.body).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    meta(item)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(model.path.last == row.id ? Harbor.accent.opacity(0.12) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("agent." + row.hostID + "." + item.id)
    }

    private func meta(_ item: MobileAgent) -> some View {
        let count = model.board.children(of: row.id).count
        let values: [String?] = [item.temporary ? tr("No ID", "Без ID") : nil,
                      item.vendor == item.subject || item.genericTitle ? nil : item.vendor,
                      item.sourceLabel,
                      row.machine.isEmpty || !showComputer ? nil : row.machine,
                      count > 0 ? "+\(count)" : nil,
                      row.health == .online ? nil : row.health.label + (row.checkedAt.map { " " + Moment.time($0) } ?? "")]
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(values.compactMap { $0 }.joined(separator: " · ")).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            Spacer(minLength: 0)
            if let t = item.relevantTime {
                Text(Moment.time(t)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .font(.caption.weight(.medium)).foregroundStyle(Harbor.secondary)
    }
}

struct Notice: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "info.circle.fill")
            .font(.callout).foregroundStyle(Harbor.caution)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Harbor.caution.opacity(0.10), in: RoundedRectangle(cornerRadius: 15))
    }
}
