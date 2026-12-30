import SwiftUI
import NotchCore

extension EnvironmentValues {
    @Entry var snapshotComparison = false
}

/// The list and the desktop widget use the same request controls.
struct AttentionRow: View {
    let item: AttentionItem
    let multi: Bool
    @ObservedObject var store: Store
    let ask: PendingAsk?
    var first = false
    var shortcutVisible = false
    var select: ((Agent) -> Void)?
    var reviewing = false
    var explaining = false
    @Environment(\.theme) private var theme

    @EnvironmentObject private var settings: AppSettings
    @State private var expanded = false
    @State private var comparing: EditComparisonKey?
    @Environment(\.snapshotComparison) private var snapshotComparison

    private var agent: Agent {
        var agent = item.agent
        if let ask { agent.state = ask.delivery == .notDelivered ? .error : .waiting }
        return agent
    }
    private var risky: Bool { ask?.event.isRisky == true }
    private var warning: Bool { risky || agent.state == .error }
    private var color: Ink { warning ? .error : .waiting }

    var body: some View {
        let a = agent
        let title = reviewing ? settings.deskTitle(a) : settings.rows.titleSource == .branch ? (a.branch ?? a.title) : a.title
        let shape = RoundedRectangle(cornerRadius: theme.id == .pixel ? 0 : max(6, min(theme.rowRadius, 12)),
                                     style: theme.cornerStyle)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                AgentStatusMark(agent: a)
                Button {
                    if !reviewing && RowClick.isDouble { store.open(a) }
                    else { (select ?? store.select)(a) }
                } label: {
                    HStack(spacing: 5) {
                        Text(title).font(.system(size: 12, weight: .semibold, design: theme.design))
                            .foregroundStyle(Ink.strong).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                        if reviewing { Image(systemName: "arrow.up.right").accessibilityHidden(true) }
                        if ask == nil, let parent = item.parent {
                            Text("↳ " + parent).lineLimit(1).truncationMode(.middle)
                        }
                        if ask == nil && (multi || select == nil) {
                            Text(item.project).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Ink.secondary).font(.system(size: 11))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(reviewing ? Loc.t("Open in the agent window", "Открыть в окне агента") :
                      [a.vendor.title, item.project, item.parent, a.title, a.branch, a.worktree, ask?.event.cwd ?? a.cwd]
                    .compactMap { $0 }.joined(separator: "  ·  "))
                AgentProcessColumn(agent: a)
                if ask == nil {
                    Button(a.state == .waiting ? Loc.t("Answer", "Ответить") : Loc.t("Open", "Открыть")) { store.open(a) }
                        .buttonStyle(Pill(primary: false))
                } else {
                    Label(status, systemImage: warning ? "exclamationmark.triangle.fill" : "bell.fill")
                        .labelStyle(.titleAndIcon).font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(color).fixedSize()
                }
            }
            if let ask {
                HStack(spacing: 5) {
                    Text(a.vendor.title).fixedSize()
                    Text("·")
                    Text(item.project).truncationMode(.middle)
                    if let parent = item.parent {
                        Text("↳ " + parent).truncationMode(.middle)
                    }
                    if let branch = a.branch, !branch.isEmpty, branch != title, settings.rowPartShown(.branch) {
                        Label(branch, systemImage: "arrow.triangle.branch").truncationMode(.middle)
                    }
                }
                .font(.system(size: 11)).lineLimit(1).foregroundStyle(Ink.secondary).padding(.top, 4)
                DeliveryStatus(ask: ask, agent: a, store: store)
                if ask.delivery != .waiting {
                    Request(event: ask.event, expanded: $expanded)
                } else if ask.event.isQuestion {
                    QuestionChoices(ask: ask, store: store).id(ask.ticket)
                } else if ask.event.isPlan {
                    PlanChoices(ask: ask, store: store).id(ask.ticket)
                } else {
                    Request(event: ask.event, expanded: $expanded)
                    if let change = ask.event.proposedChange {
                        let plan = store.editReviewPlan(for: ask)
                        let viewed = plan.key == comparing ? comparing : nil
                        ProposedChangeView(change: change, previewSmallEdits: reviewing && settings.cardBlockShown(.files),
                                           comparing: viewed != nil)
                            .id(ask.ticket)
                            .onAppear { if snapshotComparison { comparing = plan.key } }
                            .onChange(of: plan.key) { _, _ in comparing = nil }
                        if !plan.rows.isEmpty || plan.unavailable {
                            EditComparison(plan: plan, owner: a, comparing: $comparing)
                        }
                        // The controls can move if a peer arrives or disappears under the pointer.
                        if !explaining {
                            ArmedRow(key: ReviewKey(ticket: ask.ticket, overlaps: plan.rows.map(\.match), comparing: viewed,
                                                    unavailable: plan.unavailable), dragging: false) {
                                Choices(ask: ask, store: store, first: first, hint: first && shortcutVisible,
                                        canAllow: plan.permits(viewed), comparison: viewed)
                            }
                        }
                    } else if !explaining {
                        Choices(ask: ask, store: store, first: first, hint: first && shortcutVisible).id(ask.ticket)
                    }
                }
            } else {
                HStack(spacing: 5) {
                    Image(systemName: warning ? "exclamationmark.triangle.fill" : "bell.fill")
                    Text(warning ? Loc.t("Repeated error", "Ошибка повторяется") :
                            a.ask ?? Loc.t("Waiting for approval", "Нужно подтверждение"))
                        .lineLimit(2).truncationMode(.middle)
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(color)
                .padding(.top, 1)
            }
            WidgetProcessLine(agent: item.agent, select: select)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, ask == nil ? 7 : 10)
        .background(shape.fill(warning ? Ink.errorBg : Ink.waitingBg))
        .overlay {
            shape.strokeBorder(theme.hardShadow ? .black : theme.color(color.role).opacity(theme.id == .pixel ? 0.6 : 0.26),
                               lineWidth: theme.hardShadow ? 2 : theme.id == .pixel ? 1 : 0.75)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, select == nil ? 9 : 7).padding(.vertical, 3)
        .onHover { inside in
            guard inside else { return }
            if let ask { store.markRequestSeen(DeskRequestID(ask)) }
            else { store.markWaitingSessionSeen(agent.id) }
        }
    }

    private var status: String {
        if ask?.delivery == .notDelivered { return Loc.t("Delivery", "Доставка") }
        if risky { return Loc.t("High risk", "Опасно") }
        if ask?.event.isPlan == true { return Loc.t("Plan", "План") }
        if ask?.event.isQuestion == true { return Loc.t("Question", "Вопрос") }
        return Loc.t("Permission", "Разрешение")
    }
}

private struct Request: View {
    let event: HookEvent
    @Binding var expanded: Bool
    @Environment(\.theme) private var theme

    private var command: String {
        if let paths = event.proposedChange?.filePaths, !paths.isEmpty { return paths.joined(separator: "\n") }
        if let value = event.full ?? event.plan { return value }
        if !event.questions.isEmpty { return event.questions.map(\.question).joined(separator: "\n") }
        return Loc.t("No details supplied", "Нет подробностей")
    }

    var body: some View {
        let command = command
        let canExpand = command.count > 240 || command.split(separator: "\n", omittingEmptySubsequences: false).count > 8
        VStack(alignment: .leading, spacing: 5) {
            if let tool = event.tool, tool.hasPrefix("mcp__") || tool.count > 10 {
                Text(verbatim: tool).font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let tool = event.tool, !tool.hasPrefix("mcp__"), tool.count <= 10 {
                    Text(tool).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(Ink.dim)
                }
                Text(verbatim: command).font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(event.isRisky ? Ink.error : Ink.code)
                    .lineLimit(canExpand && !expanded ? 12 : nil).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if canExpand {
                Button(expanded ? Loc.t("Collapse", "Свернуть") : Loc.t("Show details", "Развернуть")) { expanded.toggle() }
                    .font(.system(size: 11, weight: .medium)).buttonStyle(.plain).foregroundStyle(Ink.accent)
            }
            if event.proposedChange == nil && event.full?.count == 4000 {
                Text(Loc.t("Only the first 4,000 characters are shown. Check the original in the agent window.",
                           "Видны первые 4000 символов. Сверьте полный текст в окне агента."))
                    .font(.system(size: 11)).foregroundStyle(Ink.waiting).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(Ink.inset, in: RoundedRectangle(cornerRadius: min(6, theme.pillRadius), style: theme.cornerStyle))
        .padding(.top, 7)
    }
}

private struct Choices: View {
    let ask: PendingAsk
    let store: Store
    let first: Bool
    let hint: Bool
    var canAllow = true
    var comparison: EditComparisonKey?
    @EnvironmentObject private var settings: AppSettings
    @State private var confirming = false

    private var rule: AlwaysRule.Suggestion? {
        ask.event.needsClick ? nil : AlwaysRule.suggest(for: ask.event)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            DecisionButtons {
                decisions
                pass
            }
            if confirming, let rule {
                Text(rule.label).font(.system(size: 11, design: .monospaced)).foregroundStyle(Ink.strong)
                    .fixedSize(horizontal: false, vertical: true)
                DecisionButtons {
                    Button(Loc.t("Allow always", "Разрешать всегда")) { store.decideAlways(ask) }
                        .buttonStyle(Pill(primary: true))
                    Button(Loc.t("Cancel", "Отмена")) { confirming = false }.buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder private var decisions: some View {
        // A hint must never change row height while the viewport is deciding if the row fits.
        if ask.event.canAllowFromNotch && canAllow {
            Button { store.decide(ask, .allow, compared: comparison) } label: {
                ZStack {
                    Text(SettingsListText.allow(hint: first && !ask.event.needsClick, shortcut: settings.shortcuts.allow)).hidden()
                    Text(SettingsListText.allow(hint: hint && !ask.event.needsClick, shortcut: settings.shortcuts.allow))
                }
            }
            .buttonStyle(Pill(primary: !ask.event.isRisky))
        }
        Button { store.decide(ask, .deny) } label: {
            ZStack {
                Text(SettingsListText.deny(hint: first, shortcut: settings.shortcuts.deny)).hidden()
                Text(SettingsListText.deny(hint: hint, shortcut: settings.shortcuts.deny))
            }
        }
        .buttonStyle(Pill(primary: false))
        if let rule {
            Button(Loc.t("Always…", "Всегда…")) { confirming.toggle() }
                .buttonStyle(Pill(primary: false)).help(rule.label)
        }
    }

    private var pass: some View {
        Button(Loc.t("In agent window", "В окне агента")) { store.decide(ask, .pass) }
            .buttonStyle(.plain).foregroundStyle(Ink.secondary).font(.system(size: 11)).fixedSize()
    }
}

private struct ReviewKey: Equatable {
    let ticket: Int
    let overlaps: [EditOverlap]
    let comparing: EditComparisonKey?
    let unavailable: Bool
}

/// Allow time to read a request before a click can reach freshly presented buttons.
struct ArmedRow<Key: Equatable, Content: View>: View {
    let key: Key
    let dragging: Bool
    @ViewBuilder var content: () -> Content
    @State private var armed = false

    var body: some View {
        content()
            .allowsHitTesting(armed && !dragging)
            // Keyboard activation too, while the panel holds focus for a text field.
            .disabled(!armed || dragging)
            .onChange(of: key) { _, _ in armed = false }
            .task(id: key) {
                armed = false
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                armed = true
            }
    }
}
