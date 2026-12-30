import SwiftUI
import UniformTypeIdentifiers

struct AgentCard: View {
    let route: MobileRoute
    @Environment(Roster.self) private var model
    @State private var prior: Impression?
    @State private var compared = false
    @State private var failed = false
    @State private var copied = false
    @State private var opened: String?

    var body: some View {
        let board = model.fullBoard
        Group {
            if let row = board.row(route) {
                let visitKey = Visits.key(for: row, in: model.feed)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        heading(row)
                        if model.feed.offline || row.health == .offline {
                            Notice(text: tr("Last saved status. This computer is offline.",
                                            "Сохранённый статус. Сейчас машина недоступна."))
                        } else if row.health == .partial {
                            Notice(text: tr("This computer returned an incomplete list.",
                                            "Машина вернула неполный список агентов."))
                        }
                        if !model.feed.redacted {
                            if row.agent.temporary {
                                Notice(text: tr("No ID yet. This is a snapshot of a terminal. You can’t jump to another session from here.",
                                                "Без ID. Это снимок терминала. Когда Orca присвоит сессии ID, появится новая карточка."))
                            } else if !model.feed.offline && row.health != .offline {
                                changes(row)
                            }
                        }
                        facts(row)
                        relations(board, row)
                        if model.feed.mode == .demo, row.agent.id == HarborSample.id(1) {
                            Button(tr("Simulate an update", "Показать смену статуса")) {
                                Task { await model.demo(next: true) }
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("card.advance")
                        }
                    }
                    .frame(maxWidth: 650, alignment: .leading)
                    .padding(18)
                    .frame(maxWidth: .infinity)
                }
                .refreshable { await model.update() }
                .task(id: visitKey) {
                    guard let visitKey, visitKey != opened else { return }
                    compared = false
                    failed = false
                    do {
                        let before = try await model.visit(row)
                        guard !Task.isCancelled else { return }
                        prior = before
                        opened = visitKey
                    }
                    catch { prior = nil; failed = true }
                    compared = true
                }
            } else {
                ContentUnavailableView {
                    Label(tr("Session unavailable", "Сессия недоступна"), systemImage: "rectangle.dashed")
                } description: {
                    Text(tr("This agent isn’t in the current snapshot. The list may have changed since the widget refreshed.",
                            "В текущей сводке этого агента нет. Список мог измениться после обновления виджета."))
                } actions: {
                    Button(tr("All agents", "Все агенты")) { model.open(.overview) }
                }
                .accessibilityIdentifier("card.unavailable")
            }
        }
        .background(Harbor.base.ignoresSafeArea())
        .navigationTitle(tr("Agent", "Агент")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.feed.paired {
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await model.update() } } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(model.updating)
                        .accessibilityLabel(tr("Refresh", "Обновить"))
                }
            }
        }
    }

    private func heading(_ row: AgentRow) -> some View {
        let agent = row.agent
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AgentPixel(agent: agent, size: 35)
                VStack(alignment: .leading, spacing: 2) {
                    Text(agent.vendor).font(.headline)
                    if !row.machine.isEmpty { Text(row.machine).font(.subheadline).foregroundStyle(Harbor.mist) }
                }
                Spacer(minLength: 0)
                Text(agent.sourceLabel)
                    .font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Harbor.night.opacity(0.65), in: Capsule())
            }
            if !agent.project.isEmpty {
                Text(agent.project).font(.subheadline.bold()).foregroundStyle(Harbor.lilac)
            }
            if !agent.task.isEmpty {
                Text(agent.title)
                    .font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("card.task")
            }
            HStack(spacing: 8) {
                Image(systemName: agent.state.symbol)
                Text(agent.status).fontWeight(.bold).accessibilityIdentifier("card.status")
                Spacer(minLength: 0)
            }
            .foregroundStyle(agent.state.glow)
        }
        .foregroundStyle(Harbor.text)
        .padding(20)
        .background {
            ZStack(alignment: .top) {
                Harbor.ink
                HarborImage(alignment: .trailing).frame(height: 110)
                    .overlay {
                        LinearGradient(colors: [Harbor.ink.opacity(0.85), Harbor.ink.opacity(0.30)],
                                       startPoint: .leading, endPoint: .trailing)
                    }
                    .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder private func changes(_ row: AgentRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(tr("Since your last look", "С прошлого просмотра"), systemImage: "clock.arrow.circlepath")
                .font(.headline).foregroundStyle(Harbor.accent)
            if !compared {
                ProgressView()
            } else if failed {
                Text(tr("Visit history is unavailable.", "История просмотров недоступна."))
            } else if let prior {
                let updates = prior.changes(in: row.agent)
                if updates.isEmpty {
                    Text(tr("Nothing has changed.", "Статус и задача не менялись."))
                }
                ForEach(updates.indices, id: \.self) { i in
                    switch updates[i] {
                    case .state:
                        transition(prior.state == .working && prior.action != .unknown ? prior.action.label : prior.state.label,
                                   row.agent.status)
                    case .action:
                        transition(prior.action.label, row.agent.status)
                    case .title:
                        Text(tr("Task or project renamed.", "Изменилось название задачи или проекта."))
                    case .activity:
                        Text(tr("New activity, same status.", "Есть новая активность. Статус прежний."))
                    }
                }
                Text(tr("Previously opened ", "Открывали ") + Moment.time(prior.at))
                    .font(.caption).foregroundStyle(Harbor.secondary)
            } else {
                Text(tr("First visit. Next time you’ll see what changed here.",
                        "Вы открыли карточку впервые. При следующем просмотре здесь появятся изменения."))
                    .accessibilityIdentifier("card.firstVisit")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .panel()
    }

    private func transition(_ from: String, _ to: String) -> some View {
        Text(from + "  →  " + to).font(.body.weight(.medium)).accessibilityIdentifier("card.delta")
    }

    private func facts(_ row: AgentRow) -> some View {
        let agent = row.agent
        return VStack(alignment: .leading, spacing: 14) {
            if let t = agent.relevantTime {
                fact(agent.waitingSince == nil ? tr("Last activity", "Активность") : tr("Waiting since", "Ждёт с"),
                     Moment.date(t).formatted(date: .abbreviated, time: .shortened))
            }
            if let t = row.checkedAt {
                fact(tr("Computer checked", "Проверка машины"), Moment.date(t).formatted(date: .abbreviated, time: .shortened))
            }
            if let t = model.feed.snapshot?.generatedAt {
                let caption = model.feed.mode == .demo ? tr("Example", "Пример") :
                    model.feed.mode == .saved ? tr("Saved snapshot", "Разовый снимок") : tr("Snapshot", "Сводка")
                fact(caption, Moment.date(t).formatted(date: .abbreviated, time: .shortened))
            }
            if let raw = agent.orcaID, !agent.temporary && !model.feed.redacted {
                Divider()
                Button {
                    UIPasteboard.general.setItems([[UTType.plainText.identifier: raw]],
                                                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    copied = true
                } label: {
                    Label(copied ? tr("ID copied", "ID скопирован") : tr("Copy Orca ID", "Скопировать ID Orca"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("card.copy")
                .task(id: copied) {
                    if copied { try? await Task.sleep(for: .seconds(2)); copied = false }
                }
            }
        }
        .panel()
    }

    private func fact(_ label: String, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value).monospacedDigit().foregroundStyle(Harbor.secondary)
        }
        .font(.subheadline)
    }

    @ViewBuilder private func relations(_ board: Board, _ row: AgentRow) -> some View {
        let helpers = board.children(of: row.id)
        if let parent = row.parent, let owner = board.row(parent), board.children(of: parent).contains(row) {
            Text(tr("Parent task", "Основная задача")).font(.headline)
            AgentButton(row: owner).background(Harbor.card, in: RoundedRectangle(cornerRadius: 15))
        }
        if !helpers.isEmpty {
            Text(tr("Helpers", "Помощники") + " · \(helpers.count)").font(.headline)
            LazyVStack(spacing: 0) {
                ForEach(helpers) { helper in
                    if helper.id != helpers.first?.id { Divider().padding(.leading, 50) }
                    AgentButton(row: helper)
                }
            }
            .background(Harbor.card, in: RoundedRectangle(cornerRadius: 18))
        }
    }
}

extension View {
    func panel() -> some View {
        self.frame(maxWidth: .infinity, alignment: .leading).padding(17)
            .background(Harbor.card, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
    }
}
