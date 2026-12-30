import SwiftUI

@main
struct AgentNotchApp: App {
    @State private var roster = Roster()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            MobileRoot()
                .environment(roster)
                .tint(Harbor.accent)
                .fontDesign(.rounded)
                .onOpenURL { url in
                    if let route = MobileRoute(url: url) { roster.open(route) }
                }
                .task(id: phase) {
                    guard phase == .active else { return }
                    await roster.active()
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(30)) } catch { return }
                        if roster.feed.paired { await roster.update() }
                    }
                }
        }
    }
}

struct MobileRoot: View {
    @Environment(Roster.self) private var roster
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        @Bindable var model = roster
        Group {
            if !roster.ready {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Harbor.base)
            } else if roster.feed.snapshot == nil && roster.path.isEmpty {
                Welcome()
            } else if sizeClass == .regular {
                NavigationSplitView {
                    AgentList()
                        .navigationSplitViewColumnWidth(min: 335, ideal: 402, max: 470)
                } detail: {
                    NavigationStack(path: $model.path) {
                        Fleet()
                            .navigationDestination(for: MobileRoute.self) { target in AgentCard(route: target) }
                    }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack(path: $model.path) {
                    AgentList()
                        .navigationDestination(for: MobileRoute.self) { target in AgentCard(route: target) }
                }
            }
        }
        .background(Harbor.base)
        .modifier(SwitcherCover())
        .sheet(isPresented: $model.settings) {
            Connections().modifier(SwitcherCover())
        }
        .alert(tr("Agent Notch", "Agent Notch"), isPresented: Binding(
            get: { roster.issue != nil && !roster.settings },
            set: { if !$0 { roster.issue = nil } }
        )) {
            Button(tr("Close", "Закрыть")) { roster.issue = nil }
        } message: { Text(roster.issue ?? "") }
    }
}

private struct SwitcherCover: ViewModifier {
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(phase != .active)
            .overlay {
                if phase != .active {
                    Harbor.night.ignoresSafeArea()
                        .overlay { Text("Agent Notch").font(.title.bold()).foregroundStyle(.white) }
                }
            }
    }
}

struct Welcome: View {
    @Environment(Roster.self) private var model
    @State private var scanning = false
    @State private var invitation: MobileInvitation?
    @State private var confirming = false
    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HarborImage()
                        .aspectRatio(2.56, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Agent Notch").font(.largeTitle.bold())
                        if model.feed.mode == .revoked {
                            Text(tr("This Mac has removed access. Scan a new code to reconnect.",
                                    "Этот Mac отозвал доступ. Отсканируйте новый код для подключения."))
                        } else if model.feed.paired {
                            Text(tr("The Mac hasn’t sent its first update. Check your connection and keep Agent Notch open on your Mac.",
                                    "Ждём первую сводку. Проверьте соединение и оставьте Agent Notch на Mac открытым."))
                        } else {
                            Text(tr("See what each agent is doing. Open a card from your Home Screen to catch up.",
                                    "Смотрите, кто занят и кто ждёт ответа. Откройте карточку из виджета, чтобы узнать, что изменилось."))
                        }
                    }
                    .font(.title3).fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 11) {
                        if !model.feed.paired {
                            Label(tr("On your Mac, open Agent Notch → Settings → Connection → iPhone & iPad.",
                                     "На Mac откройте Agent Notch → Настройки → Подключение → iPhone и iPad."),
                                  systemImage: "macbook")
                                .font(.callout).foregroundStyle(Harbor.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if model.feed.paired {
                            WideButton(tr("Try again", "Проверить связь"), icon: "arrow.clockwise",
                                       busy: model.updating) { Task { await model.update() } }
                            Button(tr("Connection settings", "Настройки подключения")) { model.settings = true }
                                .buttonStyle(.bordered).frame(maxWidth: .infinity)
                        } else {
                            WideButton(tr("Scan Mac code", "Сканировать QR-код"), icon: "qrcode.viewfinder",
                                       busy: model.pairing) { scanning = true }
                            Button(tr("Explore an example", "Посмотреть пример")) { Task { await model.demo() } }
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                                .accessibilityIdentifier("welcome.example")
                        }
                    }
                }
                .frame(maxWidth: 545)
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
        .background(Harbor.base.ignoresSafeArea())
        .pairingScanner(show: $scanning, invitation: $invitation, confirming: $confirming)
    }
}

struct WideButton: View {
    let title: String
    let icon: String
    var busy: Bool
    var action: () -> Void
    init(_ title: String, icon: String, busy: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.busy = busy
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if busy { ProgressView() }
                else { Label(title, systemImage: icon) }
            }
            .font(.headline)
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, minHeight: 40)
        }
        .tint(Color(hex: 0x5744BC))
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 16))
        .disabled(busy)
    }
}
