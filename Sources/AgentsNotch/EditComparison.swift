import SwiftUI
import NotchCore

struct RelatedEdit {
    let match: EditOverlap
    let agent: Agent
    let request: PendingAsk?
}

/// A comparison belongs to the exact requests which were on screen together.
struct EditComparisonKey: Equatable {
    let owner: DeskRequestID
    let peers: [DeskRequestID]
}

struct EditReviewPlan {
    var rows: [RelatedEdit] = []
    var key: EditComparisonKey?
    var unavailable = false

    func permits(_ viewed: EditComparisonKey?) -> Bool { !unavailable && key == viewed }
}

extension Store {
    func relatedEdit(for ask: PendingAsk) -> RelatedEdit? { editReviewPlan(for: ask).rows.first }

    func editReviewPlan(for ask: PendingAsk) -> EditReviewPlan {
        guard ask.event.proposedChange != nil else { return EditReviewPlan() }
        let now = Date().timeIntervalSince1970
        guard settings.answerFromNotch, !settings.presentationMode, ask.delivery == .waiting,
              (0..<Double(HookInstaller.wait)).contains(now - ask.at),
              DeskRequestID(ask).resolve(in: hooks.pending) == ask else { return EditReviewPlan(unavailable: true) }
        let live = shown
        let people = PanelActivity.visible(settings.projects(from: settings.listFilter.apply(live)),
                                           hideChildren: settings.rows.subagentTree == .hidden)
        let visible = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard visible[ask.event.agentKey]?.vendor == ask.event.vendor else { return EditReviewPlan(unavailable: true) }
        let canShow = settings.workAlerts && settings.cardBlockShown(.files)
        guard let matches = EditOverlap.review(for: ask, pending: hooks.pending, agents: live,
                                              writes: canShow ? desk.confirmedEdits : [:], now: now,
                                              targets: editTargets, identities: editIdentities) else {
            return EditReviewPlan(unavailable: true)
        }
        var rows: [RelatedEdit] = []
        var peers: [DeskRequestID] = []
        for match in matches {
            switch match.source {
            case .request(let ticket):
                guard canShow, let agent = visible[match.agentID],
                      let peer = hooks.pending.first(where: { $0.ticket == ticket }),
                      peer.event.vendor == agent.vendor, peer.event.canAllowFromNotch else {
                    return EditReviewPlan(unavailable: true)
                }
                peers.append(DeskRequestID(peer))
                rows.append(RelatedEdit(match: match, agent: agent, request: peer))
            case .edit:
                if let agent = visible[match.agentID] { rows.append(RelatedEdit(match: match, agent: agent, request: nil)) }
            }
        }
        let key = peers.isEmpty ? nil : EditComparisonKey(owner: DeskRequestID(ask), peers: peers)
        return EditReviewPlan(rows: rows, key: key)
    }
}

/// Keep each proposal visible and only one set of controls for the selected ticket.
struct EditComparison: View {
    let plan: EditReviewPlan
    let owner: Agent
    @Binding var comparing: EditComparisonKey?
    @EnvironmentObject private var settings: AppSettings

    private func name(_ agent: Agent) -> String {
        let title = settings.deskTitle(agent)
        return title.isEmpty || title == agent.vendor.title ? agent.vendor.title : agent.vendor.title + " · " + title
    }

    var body: some View {
        let open = plan.key != nil && comparing == plan.key
        VStack(alignment: .leading, spacing: 5) {
            if plan.unavailable {
                Label(Loc.t("Review this change in the agent window.", "Проверьте правку в окне агента."),
                      systemImage: "macwindow").foregroundStyle(Ink.waiting)
            } else if let other = plan.rows.first {
                let peer = other.agent.vendor.title
                let heading = other.request == nil
                    ? Loc.t("Recently edited by \(peer)", "Файл недавно изменил \(peer)")
                    : plan.rows.count == 1
                        ? Loc.t("\(peer) also wants to edit this file", "\(peer) тоже просит изменить файл")
                        : Loc.t("Other proposals for these files · \(plan.rows.count)", "Другие правки этих файлов · \(plan.rows.count)")
                Label(heading, systemImage: "doc.on.doc").fontWeight(.semibold)
                    .foregroundStyle(Ink.waiting).lineLimit(2).truncationMode(.middle).help(heading)
                HStack(spacing: 8) {
                    if plan.rows.count == 1 { context(other) }
                    Spacer(minLength: 0)
                    if let key = plan.key {
                        Button { comparing = open ? nil : key } label: {
                            Label(open ? Loc.t("Hide", "Свернуть") : Loc.t("Compare", "Сравнить"),
                                  systemImage: open ? "chevron.up" : "chevron.down")
                                .fontWeight(.semibold).fixedSize().frame(minHeight: 23).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).foregroundStyle(Ink.strong)
                        .accessibilityValue(open ? Loc.t("Expanded", "Раскрыто") : Loc.t("Collapsed", "Свёрнуто"))
                    }
                }
                if open {
                    ForEach(plan.rows, id: \.request?.ticket) { row in
                        if let request = row.request, let change = request.event.proposedChange {
                            if plan.rows.count > 1 { context(row) }
                            ProposedChangeView(change: change, previewSmallEdits: true, comparing: true)
                                .id(request.ticket)
                        }
                    }
                    Divider()
                    Text(Loc.t("Answering \(name(owner))", "Ваш ответ получит \(name(owner))"))
                        .lineLimit(2).truncationMode(.middle).fontWeight(.semibold).foregroundStyle(Ink.strong)
                } else if plan.key != nil {
                    Text(Loc.t("Compare the changes to enable Allow.", "Сравните правки, чтобы разрешить изменение."))
                        .foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.system(size: 11.5))
        .padding(.leading, 9)
        .overlay(alignment: .leading) { Rectangle().fill(Ink.waiting).frame(width: 2) }
        .padding(.top, 9)
    }

    private func context(_ row: RelatedEdit) -> some View {
        let file = (row.match.file as NSString).lastPathComponent
        let title = plan.rows.count > 1 ? name(row.agent) : settings.deskTitle(row.agent)
        let context = title == row.agent.vendor.title || title.isEmpty ? file : title + " · " + file
        return Text(verbatim: context).font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Ink.secondary).lineLimit(1).truncationMode(.middle).help(row.match.file)
    }
}
