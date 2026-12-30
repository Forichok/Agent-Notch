import SwiftUI
import NotchCore

/// Hold the identity only. An expired request must never pick up the next command in the session.
struct DeskRequestID: Hashable {
    let ticket: Int
    let toolUseID: String?
    let agentID: String
    let vendor: Vendor

    init(_ ask: PendingAsk) {
        ticket = ask.ticket
        toolUseID = ask.toolUseID
        agentID = ask.event.agentKey
        vendor = ask.event.vendor
    }

    func resolve(in pending: [PendingAsk]) -> PendingAsk? {
        pending.first { DeskRequestID($0) == self }
    }
}

enum DeskInspection: Hashable {
    case request(DeskRequestID)
    case session(Agent.ID, focus: CardFocus? = nil)
}

struct DeskReceipt {
    enum Result { case delivered, handedBack }
    let id: DeskRequestID
    let result: Result
}

struct DeskInspector: View {
    @ObservedObject var store: Store
    let model: DeskState
    let target: DeskInspection
    let close: () -> Void
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme

    var body: some View {
        let agents = PanelActivity.visible(store.deskProjects, hideChildren: settings.rows.subagentTree == .hidden)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { model.back() } label: {
                    Label(model.page.title, systemImage: "chevron.left").fontWeight(.medium)
                        .padding(.trailing, 3).frame(minHeight: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Loc.t("Back", "Назад") + "  Esc")
                Spacer(minLength: 4)
                Text("Esc").font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .padding(.vertical, 2).padding(.horizontal, 5)
                    .background(Ink.option, in: RoundedRectangle(cornerRadius: min(theme.pillRadius, 4)))
                    .accessibilityHidden(true)
            }
            .font(.system(size: 12)).foregroundStyle(Ink.secondary)
            .padding(.horizontal, 16).frame(height: 42)
            Rectangle().fill(Ink.rule).frame(height: 1)
            switch target {
            case .request(let id):
                if settings.answerFromNotch, let ask = id.resolve(in: store.hooks.pending),
                   let agent = agents.first(where: { $0.id == id.agentID && $0.vendor == id.vendor }) {
                    let parent = agents.first { $0.id == agent.parentId }.map(settings.deskTitle)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ArmedRow(key: "\(ask.ticket).\(model.explaining)", dragging: false) {
                                AttentionRow(item: AttentionItem(agent: agent, project: agent.project, parent: parent),
                                             multi: true, store: store, ask: ask, select: { selected in
                                                 close()
                                                 store.open(selected)
                                             }, reviewing: true, explaining: model.explaining)
                            }
                            .environment(\.theme, DeskInk.theme(theme.id, on: ask.event.isRisky || ask.delivery == .notDelivered
                                                               ? .riskyRequest : .request))
                            if let folder = ask.event.cwd ?? agent.cwd, !folder.isEmpty {
                                Label((folder as NSString).abbreviatingWithTildeInPath, systemImage: "folder")
                                    .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.secondary)
                                    .lineLimit(2).truncationMode(.middle).help(folder).textSelection(.enabled)
                                    .padding(.horizontal, 17)
                            }
                            if settings.cardBlockShown(.prompts) || settings.cardBlockShown(.remaining) {
                                RequestContext(agent: agent).padding(.horizontal, 17)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                    }
                    .font(.system(size: 12, design: theme.design))
                    .onAppear { store.showRequestInInspector(id) }
                    .onDisappear { store.hideRequestInInspector(id) }
                    if ask.delivery == .waiting && ask.event.supportsDenialNote {
                        if model.explaining {
                            DenialEditor(store: store, model: model, ask: ask, recipient: settings.deskTitle(agent))
                        } else {
                            Button { model.explaining = true } label: {
                                Label(Loc.t("Deny with a note…", "Отклонить с пояснением…"), systemImage: "bubble.left")
                                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.strong)
                                    .frame(maxWidth: .infinity).frame(height: 35)
                                    .background(Ink.inset).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    } else if ask.delivery == .waiting {
                        Label(Loc.t("Use the buttons here to answer", "Ответьте кнопками в этом окне"),
                              systemImage: "hand.tap")
                            .font(.system(size: 11.5)).foregroundStyle(Ink.secondary)
                            .frame(maxWidth: .infinity).frame(height: 35)
                            .background(Ink.inset)
                    }
                } else {
                    let recipient = agents.first { $0.id == id.agentID && $0.vendor == id.vendor }
                    closedRequest(model.receipt.flatMap { $0.id == id ? $0.result : nil }, recipient: recipient)
                }
            case .session(let id, let focus):
                if let agent = agents.first(where: { $0.id == id }) ?? store.desk.archivedResult(id, settings: settings) {
                    DeskSession(store: store, agent: agent, children: agents.filter { $0.parentId == id && $0.id != id },
                                focus: focus,
                                theme: DeskInk.theme(theme.id, on: .inspector)) {
                        close()
                        store.open(agent)
                    }
                } else {
                    DeskEmpty(icon: "eye.slash", title: Loc.t("Session unavailable", "Сессия недоступна"),
                              hint: Loc.t("Choose another session from the list.", "Выберите другую сессию из списка."))
                }
            }
        }
        .environment(\.theme, DeskInk.theme(theme.id, on: .inspector))
    }

    private func closedRequest(_ result: DeskReceipt.Result?, recipient: Agent?) -> some View {
        let title: String = switch result {
        case .delivered: Loc.t("Answer delivered", "Ответ доставлен")
        case .handedBack: Loc.t("Answer in the agent window", "Ответьте в окне агента")
        case nil: Loc.t("Request closed", "Запрос закрыт")
        }
        return VStack(spacing: 12) {
            Spacer()
            Image(systemName: result == .delivered ? "checkmark.circle" : result == .handedBack ? "macwindow" : "clock")
                .font(.system(size: 32, weight: .light)).foregroundStyle(result == .delivered ? Ink.working : Ink.secondary)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.strong)
            if result != nil, let recipient {
                let name = settings.deskTitle(recipient)
                Text(verbatim: name == recipient.vendor.title || name.isEmpty
                     ? recipient.vendor.title : recipient.vendor.title + " · " + name)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.secondary)
                    .multilineTextAlignment(.center).lineLimit(3).truncationMode(.middle)
            }
            Button(Loc.t("Back to \(model.page.title)", "Вернуться · \(model.page.title)")) { model.back() }
                .buttonStyle(Pill(primary: false))
            Spacer()
        }
        .padding(18)
    }
}

/// Read just the selected agent's log. Closing or changing the selection releases the reader.
private struct RequestContext: View {
    let agent: Agent
    @StateObject private var reader = CardDetailModel()
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let detail = reader.detail {
                if settings.cardBlockShown(.prompts), let prompt = detail.prompts.last ?? detail.startPrompt {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(Loc.t("Latest prompt", "Последний запрос"), systemImage: "text.bubble")
                            .fontWeight(.semibold).foregroundStyle(Ink.secondary)
                        CardExcerpt(value: prompt.text, lines: 4).foregroundStyle(Ink.text)
                    }
                }
                if settings.cardBlockShown(.remaining), let step = detail.plan.first(where: { $0.status == .active }) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(Loc.t("In progress", "В работе"), systemImage: "list.bullet")
                            .fontWeight(.semibold).foregroundStyle(Ink.secondary)
                        CardExcerpt(value: step.text, lines: 2)
                    }
                }
            }
        }
        .task(id: agent.logPath) {
            reader.close()
            guard agent.logPath != nil else { return }
            // Skip the intermediate logs when the user holds an arrow key.
            do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
            reader.show(agent)
        }
        .onChange(of: agent) { _, agent in reader.update(agent, children: []) }
        .onDisappear { reader.close() }
    }
}

private struct DeskSession: View {
    let store: Store
    let agent: Agent
    let children: [Agent]
    let focus: CardFocus?
    let theme: Theme
    let open: () -> Void
    @StateObject private var reader = CardDetailModel()
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        // LiveCardView is empty until show(). Its container owns the reader's lifetime.
        VStack(spacing: 0) {
            LiveCardView(model: reader, store: store, settings: settings, embedded: true, focus: focus,
                         style: theme, onOpen: { _ in open() })
        }
        .onAppear {
            reader.readsUsage = { [weak settings] in settings?.cardBlockShown(.contextCost) == true }
            reader.show(agent, children: children)
        }
        .onChange(of: agent) { _, agent in reader.update(agent, children: children) }
        .onChange(of: children) { _, children in reader.update(agent, children: children) }
        .onDisappear { reader.close() }
    }
}
