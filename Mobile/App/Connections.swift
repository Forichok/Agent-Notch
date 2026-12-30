import SwiftUI

struct Fleet: View {
    @Environment(Roster.self) private var model

    var body: some View {
        let groups = model.board.groups(for: model.scope, query: model.search)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if model.feed.offline {
                    Notice(text: tr("Showing the last snapshot. The Mac is offline.",
                                    "Mac недоступен. Показан последний снимок."))
                }
                if groups.isEmpty {
                    ContentUnavailableView(tr("No matches", "Ничего не найдено"), systemImage: "magnifyingglass")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 255), spacing: 16)], alignment: .leading, spacing: 16) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 0) {
                            ComputerLine(host: group.host, offline: model.feed.offline, saved: model.feed.mode != .paired)
                                .padding(16)
                            Divider()
                            ForEach(group.rows) { row in
                                AgentButton(row: row, replacing: true, showComputer: false)
                                if row.id != group.rows.last?.id { Divider().padding(.leading, 50) }
                            }
                            if group.rows.isEmpty {
                                Text(tr("No agents in this snapshot.", "В сводке нет агентов с этой машины."))
                                    .font(.subheadline).foregroundStyle(Harbor.secondary).padding(16)
                            }
                        }
                        .background(Harbor.card)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .frame(maxHeight: .infinity, alignment: .top)
                    }
                }
            }
            .padding(20)
        }
        .background(Harbor.base.ignoresSafeArea())
        .navigationTitle(tr("Computers", "Машины"))
        .refreshable { await model.update() }
    }
}

struct ComputerLine: View {
    let host: MobileHost
    let offline: Bool
    let saved: Bool
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "desktopcomputer")
                .font(.title3).foregroundStyle(Harbor.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(host.label).font(.headline)
                let health = offline ? MobileHealth.offline : host.health
                let status = saved && health == .online ? tr("Snapshot", "Снимок") : health.label
                Text(status + (host.checkedAt.map { " · " + Moment.time($0) } ?? ""))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(health == .online ? Harbor.secondary : Harbor.caution)
                if host.omitted > 0 {
                    Text(tr("Omitted records", "Пропущено записей") + " · \(host.omitted)")
                        .font(.caption).foregroundStyle(Harbor.caution)
                }
            }
            Spacer(minLength: 0)
            Text("\(host.agents.count)").font(.headline.monospacedDigit()).foregroundStyle(Harbor.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct Connections: View {
    @Environment(Roster.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var scanning = false
    @State private var invitation: MobileInvitation?
    @State private var confirming = false
    @State private var clear = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        WidgetHelp()
                    } label: {
                        Label(tr("Add a widget", "Как добавить виджет"), systemImage: "square.grid.2x2")
                    }
                    .accessibilityIdentifier("settings.widgets")
                }
                Section {
                    if model.feed.mode == .demo {
                        Label(tr("Fictional tasks", "Вымышленные задачи"), systemImage: "sparkles")
                        Button(tr("Simulate new activity", "Показать смену статуса")) {
                            Task { await model.demo(next: true) }
                        }.accessibilityIdentifier("settings.advance")
                    }
                    ForEach(model.fullBoard.groups) { group in
                        ComputerLine(host: group.host, offline: model.feed.offline, saved: !model.feed.paired)
                    }
                } header: {
                    Text(tr("Computers", "Машины"))
                } footer: {
                    if model.feed.mode == .saved {
                        Text(tr("This is a one-time snapshot. Connect the Mac for updates.",
                                "Это разовый снимок. Для обновлений подключите Mac."))
                    } else if model.feed.paired {
                        Text(tr("Only computers selected on the Mac are included. Local and Orca tasks are listed separately.",
                                "Список машин меняется на Mac. Задачи Agent Notch и Orca показаны отдельно."))
                    }
                }
                Section {
                    Button { scanning = true } label: {
                        if model.pairing { ProgressView() }
                        else {
                            Label(model.feed.paired ? tr("Pair again", "Подключить заново") : tr("Connect Mac", "Подключить Mac"),
                                  systemImage: "qrcode.viewfinder")
                        }
                    }
                    .disabled(model.pairing)
                    .accessibilityIdentifier("settings.scan")
                } header: {
                    Text(tr("Read-only access", "Только просмотр"))
                } footer: {
                    Text(tr("On your Mac, open Agent Notch → Settings → Connection → iPhone & iPad. Use the same Wi-Fi or private network. Screen privacy on the Mac doesn’t hide details on this device.",
                            "На Mac откройте Agent Notch → Настройки → Подключение → iPhone и iPad. Нужна общая сеть Wi-Fi или частная сеть. Защита экрана Mac не скрывает задачи на этом устройстве."))
                }
                Section {
                    Button(role: .destructive) { clear = true } label: {
                        Text(clearTitle)
                    }
                    .disabled(model.pairing)
                    .accessibilityIdentifier("settings.clear")
                } footer: {
                    Text(tr("Removes the snapshot and visit history from this device. Revoke a device on your Mac to block future access.",
                            "Снимок и история просмотров удалятся с устройства. Чтобы отозвать доступ, удалите устройство в настройках Mac."))
                }
            }
            .navigationTitle(tr("Settings", "Настройки"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Done", "Готово")) { dismiss() }.disabled(model.pairing)
                }
            }
            .confirmationDialog(clearTitle, isPresented: $clear) {
                Button(clearTitle, role: .destructive) { Task { await model.clear() } }
                Button(tr("Cancel", "Отмена"), role: .cancel) {}
            }
            .alert("Agent Notch", isPresented: Binding(
                get: { model.issue != nil }, set: { if !$0 { model.issue = nil } }
            )) {
                Button(tr("Close", "Закрыть")) { model.issue = nil }
            } message: { Text(model.issue ?? "") }
        }
        .interactiveDismissDisabled(model.pairing)
        .pairingScanner(show: $scanning, invitation: $invitation, confirming: $confirming)
    }

    private var clearTitle: String {
        switch model.feed.mode {
        case .demo: tr("Exit example", "Выйти из примера")
        case .paired: tr("Disconnect and erase data", "Отключить и удалить данные")
        default: tr("Remove snapshot", "Удалить снимок")
        }
    }
}

private struct PairingScanner: ViewModifier {
    @Binding var show: Bool
    @Binding var invitation: MobileInvitation?
    @Binding var confirming: Bool
    @Environment(Roster.self) private var model

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $show, onDismiss: { confirming = invitation != nil }) {
                InvitationScanner { invitation = $0 }
            }
            .alert(tr("Connect to this Mac?", "Подключить этот Mac?"), isPresented: $confirming,
                   presenting: invitation) { code in
                Button(tr("Connect", "Подключить")) {
                    invitation = nil
                    Task { await model.connect(code) }
                }
                Button(tr("Cancel", "Отмена"), role: .cancel) { invitation = nil }
            } message: { code in
                Text(tr("Only connect if you just displayed this code on your Mac. This replaces the current snapshot and connection.\n",
                        "Подключайтесь, только если сами открыли этот код на Mac. Текущий снимок и подключение будут заменены.\n")
                     + code.endpoint.host)
            }
    }
}

extension View {
    func pairingScanner(show: Binding<Bool>, invitation: Binding<MobileInvitation?>, confirming: Binding<Bool>) -> some View {
        modifier(PairingScanner(show: show, invitation: invitation, confirming: confirming))
    }
}
