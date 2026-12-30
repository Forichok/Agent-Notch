import SwiftUI
import NotchCore

let dim = Ink.dim
typealias AttentionItem = PanelListing.Attention

/// The toolbar stays put while requests and the session tree share one scroll position.
struct PanelView: View {
    static let width: CGFloat = 412
    @ObservedObject var store: Store
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.surfaceActive) private var active
    var scrolls = true
    var actions = PanelActions()
    var onHeight: (CGFloat) -> Void = { _ in }
    @State private var expanded: [String: Bool] = [:]
    @State private var folded: Set<String> = []
    @State private var scope: PanelScope = .all
    @State private var query = ""
    @State private var searching = false
    @State private var history = false
    @State private var project: String?
    @State private var cursor: Agent.ID?
    @State private var visibleTicket: Int?
    @EnvironmentObject private var usage: UsageModel
    private var theme: Theme { settings.currentTheme }
    private var filtering: Bool { searching || scope != .all || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        if settings.presentationMode {
            PrivateSummary(counts: PrivacyCounts(store), theme: theme)
                .frame(width: Self.width)
                .fixedSize(horizontal: false, vertical: true)
                .background(MeasureListHeight())
                .onPreferenceChange(HeightKey.self, perform: onHeight)
        } else {
            fullList
        }
    }

    @ViewBuilder private var fullList: some View {
        let projects = store.projects
        let hidden = settings.rows.subagentTree == .hidden
        let agents = PanelActivity.visible(projects, hideChildren: hidden)
        let pending = store.hooks.pending.sorted { $0.delivery == .waiting && $1.delivery != .waiting }
        let panorama = settings.showPanorama && pending.isEmpty
        let focused = pending.isEmpty ? projects.first { $0.id == project } : nil
        let counts = focused.map { PanelActivity.visible([$0], hideChildren: hidden) } ?? agents
        let listing = PanelListing(projects: settings.listSections(projects), scope: scope, query: query,
                                   pinned: pending.map(\.event.agentKey), hideChildren: hidden, focus: focused?.id)
        let target = searching ? listing.target(after: cursor, step: 0) : nil
        let list = VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 1).id("list-start")
            requests(listing, pending: pending, multi: projects.count > 1, target: target?.id)
            if !searching && pending.isEmpty && (history || (scope == .all && project == nil)) {
                DeskBanner(desk: store.desk, history: history, open: actions.openDesk)
            }
            if history {
                PanelHistory(history: store.activity.history, agents: agents, select: store.select)
            } else {
                sessions(listing, projects: projects, pending: pending, target: target?.id)
            }
            UsageInline(usage: usage, settings: settings).id("limits")
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
        .background(MeasureListHeight())
        VStack(spacing: 0) {
            PanelToolbar(agents: counts, actions: actions, scope: $scope, searching: $searching, query: $query,
                         projects: projects, showPanorama: panorama, project: $project,
                         history: $history, unread: store.activity.history.hasUnread,
                         matches: listing.matches.count, move: { step in
                cursor = searchTarget(step: step)?.id
            }, submit: {
                // The field editor can retain its original submit closure while the highlight moves.
                if let agent = searchTarget(step: 0) { store.select(agent) }
            })
            .fixedSize(horizontal: false, vertical: true)
            .background(MeasureListHeight())
            if scrolls {
                ScrollViewReader { proxy in
                    ScrollView { list }
                        .modifier(ObserveVisibleProcesses(model: store.listResources,
                                  enabled: active && settings.showProcessLoad))
                        .background(GeometryReader { geometry in
                            Color.clear.preference(key: RequestVisibilityKey.self,
                                value: RequestVisibility(viewport: geometry.frame(in: .global)))
                        })
                        .onPreferenceChange(RequestVisibilityKey.self) { visibility in
                            visibleTicket = visibility.visibleTicket
                            store.showingShortcut(for: visibility.visibleTicket)
                            if active { markSeen(visibility.visibleTicket) }
                        }
                        .onChange(of: usage.selectedVendor) { _, vendor in
                            if vendor != nil { proxy.scrollTo("limits", anchor: .top) }
                        }
                        .onChange(of: store.listJump) { _, _ in proxy.scrollTo("list-start", anchor: .top) }
                        .onChange(of: scope) { _, _ in proxy.scrollTo("list-start", anchor: .top) }
                        .onChange(of: query) { _, _ in proxy.scrollTo("list-start", anchor: .top) }
                        .onChange(of: focused?.id) { _, _ in proxy.scrollTo("list-start", anchor: .top) }
                        .onChange(of: history) { _, _ in proxy.scrollTo("list-start", anchor: .top) }
                        .onChange(of: searching) { _, _ in proxy.scrollTo("list-start", anchor: .top) }
                        .onChange(of: cursor) { _, id in
                            guard let id else { return }
                            if let request = pending.first(where: { $0.event.agentKey == id }) {
                                proxy.scrollTo("request-\(request.ticket)")
                            } else if listing.attention.contains(where: { $0.id == id }) {
                                proxy.scrollTo("alert-" + id)
                            } else {
                                proxy.scrollTo("agent-" + id)
                            }
                        }
                }
            } else { list }
            PanelFoot(usage: usage, agents: agents.filter { $0.state.isLive })
                .fixedSize(horizontal: false, vertical: true)
                .background(MeasureListHeight())
        }
        .environment(\.listMonitor, settings.showProcessLoad && !history ? store.listResources : nil)
        .onPreferenceChange(HeightKey.self, perform: onHeight)
        .onChange(of: settings.rows.subagentTree) { _, _ in expanded = [:] }
        .onChange(of: active) { _, visible in
            if visible { markSeen(visibleTicket) }
            if !visible {
                if searching { actions.focusSearch(false) }
                searching = false
                reset()
            }
        }
        .onChange(of: scope) { _, _ in showMatches() }
        .onChange(of: query) { _, _ in showMatches() }
        .onChange(of: searching) { _, _ in showMatches() }
        .onChange(of: focused?.id) { _, name in
            if name == nil { project = nil }
            showMatches()
        }
        .onChange(of: history) { _, visible in
            if visible { store.activity.markRead() }
        }
        .onChange(of: store.activity.history.hasUnread) { _, unread in
            if unread && history && active { store.activity.markRead() }
        }
        .onChange(of: store.listJump) { _, _ in history = false }
        .onChange(of: store.destination) { _, destination in
            guard let destination else { return }
            if searching { actions.focusSearch(false) }
            searching = false
            reset()
            scope = destination.scope
            project = destination.project
            usage.selectedVendor = destination.limits
            store.destination = nil
        }
        .onChange(of: pending.first?.ticket) { _, ticket in
            if ticket != nil { history = false }
        }
        .frame(width: Self.width)
        .modifier(Glow(color: theme.glow))
        .themeSurface(theme).themed(theme)
        .font(.system(size: 12, design: theme.design))
        .foregroundStyle(Ink.text)
    }

    private func markSeen(_ ticket: Int?) {
        guard let ticket, let ask = store.hooks.pending.first(where: { $0.ticket == ticket }) else { return }
        store.markRequestSeen(DeskRequestID(ask))
    }

    private func searchTarget(step: Int) -> Agent? {
        guard searching else { return nil }
        let pending = store.hooks.pending.sorted { $0.delivery == .waiting && $1.delivery != .waiting }
        let current = PanelListing(projects: settings.listSections(store.projects), scope: scope, query: query,
                                   pinned: pending.map(\.event.agentKey), hideChildren: settings.rows.subagentTree == .hidden)
        return current.target(after: cursor, step: step)
    }

    private func showMatches() {
        cursor = nil
        expanded.removeAll()
        folded.removeAll()
    }

    private func reset() {
        project = nil
        history = false
        scope = .all
        query = ""
    }

    @ViewBuilder private func requests(_ listing: PanelListing, pending: [PendingAsk], multi: Bool,
                                       target: Agent.ID?) -> some View {
        let first = pending.first { $0.delivery == .waiting }?.ticket
        let byAgent = Dictionary(listing.attention.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Keep the oldest actionable request next to the top edge, even with failed deliveries.
        ForEach(pending) { ask in
            if let item = byAgent[ask.event.agentKey] {
                AttentionRow(item: item, multi: multi, store: store, ask: ask, first: ask.ticket == first,
                             shortcutVisible: !scrolls || ask.ticket == visibleTicket)
                    .modifier(SearchMark(active: target == item.id && pending.first { $0.event.agentKey == item.id }?.ticket == ask.ticket))
                    .id("request-\(ask.ticket)")
                    .background {
                        if scrolls && ask.ticket == first {
                            GeometryReader { geometry in
                                Color.clear.preference(key: RequestVisibilityKey.self,
                                    value: RequestVisibility(ticket: ask.ticket, row: geometry.frame(in: .global)))
                            }
                        }
                    }
            }
        }
    }

    @ViewBuilder private func sessions(_ listing: PanelListing, projects: [ProjectNode], pending: [PendingAsk],
                                       target: Agent.ID?) -> some View {
        let multi = projects.count > 1
        ForEach(listing.attention.filter { item in !pending.contains { $0.event.agentKey == item.id } }) { item in
            AttentionRow(item: item, multi: multi, store: store, ask: nil)
                .modifier(SearchMark(active: target == item.id)).id("alert-" + item.id)
        }
        if projects.isEmpty {
            PanelEmpty(filtered: false) { actions.openSettings(.connection) }
        } else if listing.firstMatch == nil {
            PanelEmpty(filtered: true, action: reset)
        }
        let treeTarget = listing.treeSelection(target)
        ForEach(listing.projects) { project in
            let grouped = settings.rows.groupByProject
            let closed = grouped && folded.contains(project.id) && !project.all.contains { $0.id == treeTarget }
            if grouped {
                ProjectHeader(project: project, closed: closed) {
                    if closed { folded.remove(project.id) } else { folded.insert(project.id) }
                }
            }
            if !closed {
                ForEach(project.sessions) { session($0, target: treeTarget) }
            }
        }
    }

    @ViewBuilder private func session(_ session: SessionNode, target: Agent.ID?) -> some View {
        let mode = settings.rows.subagentTree
        let open = session.kids.contains { $0.id == target } || mode.showsChildren(override: expanded[session.id] ?? (filtering ? true : nil), kids: session.kids)
        let root = session.agent
        Row(selected: (searching ? target : store.selected) == root.id, action: { store.select(root) }, open: { store.open(root) }) {
            RowParts(agent: root, panel: true)
            if !session.kids.isEmpty && mode != .hidden {
                let count = session.kids.count
                Button { expanded[session.id] = !open } label: {
                    HStack(spacing: 4) {
                        if !open {
                            ForEach(session.kids.prefix(3)) { AgentStatusMark(agent: $0, small: true) }
                        }
                        Text("\(count)").monospacedDigit()
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.secondary)
                    .padding(.horizontal, 4).frame(minHeight: 23).contentShape(Rectangle())
                }
                .fixedSize().buttonStyle(.plain)
                .accessibilityLabel(Loc.t("Subagents", "Субагенты") + ", \(count)")
                .help(open ? Loc.t("Collapse subagents", "Свернуть субагентов") : Loc.t("Show subagents", "Показать субагентов"))
            }
            AgentProcessColumn(agent: root)
        }
        .modifier(SearchMark(active: target == root.id)).id("agent-" + root.id)
        if open {
            let done = session.doneKids
            let kids = filtering ? session.kids : session.liveKids
            let compactDone = !filtering && !done.isEmpty
            ForEach(Array(kids.enumerated()), id: \.element.id) { index, child in
                Row(indent: true, last: !compactDone && index == kids.count - 1, selected: (searching ? target : store.selected) == child.id,
                    action: { store.select(child) }, open: { store.open(child) }) {
                    RowParts(agent: child, small: true, panel: true)
                    AgentProcessColumn(agent: child)
                }
                .modifier(SearchMark(active: target == child.id)).id("agent-" + child.id)
            }
            if compactDone {
                Row(indent: true, last: true, selected: done.contains { $0.id == store.selected },
                    action: done.count == 1 ? { store.select(done[0]) } : nil,
                    open: done.count == 1 ? { store.open(done[0]) } : nil) {
                    HStack(spacing: 2) {
                        ForEach(done.prefix(7)) { agent in
                            Button { RowClick.isDouble ? store.open(agent) : store.select(agent) } label: {
                                AgentStatusMark(agent: agent, small: true).padding(3)
                            }.buttonStyle(.plain).help(agent.title).accessibilityLabel(agent.title)
                        }
                    }
                    if done.count > 7 {
                        Menu("+\(done.count - 7)") {
                            ForEach(done.dropFirst(7)) { agent in
                                Button(agent.title) { store.select(agent) }
                            }
                        }.fixedSize().menuStyle(.borderlessButton)
                    }
                    Text(done.count == 1 ? done[0].title + " · " + Loc.t("done", "готово")
                         : Loc.t("\(done.count) finished", "Завершено \(done.count)"))
                        .foregroundStyle(dim).lineLimit(1).font(.system(size: 11))
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

private struct SearchMark: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content.overlay(alignment: .leading) {
            if active {
                Capsule().fill(Ink.accent).frame(width: 3).padding(.leading, 5).padding(.vertical, 5)
                    .accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct MeasureListHeight: View {
    var body: some View {
        GeometryReader { g in Color.clear.preference(key: HeightKey.self, value: g.size.height) }
    }
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

private struct RequestVisibility: Equatable {
    var viewport: CGRect?
    var ticket: Int?
    var row: CGRect?
    var visibleTicket: Int? {
        guard let viewport, let row, row.height > 0, viewport.insetBy(dx: -1, dy: -1).contains(row) else { return nil }
        return ticket
    }
}

private struct RequestVisibilityKey: PreferenceKey {
    static let defaultValue = RequestVisibility()
    static func reduce(value: inout RequestVisibility, nextValue: () -> RequestVisibility) {
        let next = nextValue()
        if let viewport = next.viewport { value.viewport = viewport }
        if let ticket = next.ticket { value.row = next.row; value.ticket = ticket }
    }
}

private struct ProjectHeader: View {
    let project: ProjectNode
    let closed: Bool
    let toggle: () -> Void
    @Environment(\.theme) private var theme
    @State private var hover = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 7) {
                Image(systemName: closed ? "folder" : "folder.fill")
                    .foregroundStyle(hover ? Ink.accent : Ink.dim).font(.system(size: 11))
                    .frame(width: 16)
                Text(theme.headingPrefix + (theme.headingUppercase ? project.name.uppercased() : project.name))
                    .font(theme.headingFont).tracking(theme.headingUppercase ? 0.7 : 0)
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(Ink.strong)
                Text(String(project.all.count)).monospacedDigit().foregroundStyle(Ink.dim)
                Rectangle().fill(Ink.rule).frame(height: 0.5)
                Image(systemName: closed ? "chevron.right" : "chevron.down")
                    .foregroundStyle(hover ? Ink.text : Ink.dim).font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 11)).frame(minHeight: 25).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .padding(.horizontal, 16).padding(.top, 4)
        .accessibilityLabel(project.name + ", \(project.all.count)")
        .accessibilityValue(closed ? Loc.t("Collapsed", "Свёрнуто") : Loc.t("Expanded", "Развёрнуто"))
    }
}

private struct PanelFoot: View {
    @ObservedObject var usage: UsageModel
    let agents: [Agent]
    @EnvironmentObject private var settings: AppSettings
    var body: some View {
        HStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                counts(compact: false)
                counts(compact: true)
            }
            Spacer(minLength: 0)
            LimitChips(usage: usage, settings: settings)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, agents.isEmpty ? 0 : 9)
        .padding(.bottom, agents.isEmpty ? 5 : 2)
        .overlay(alignment: .top) {
            if !agents.isEmpty { Rectangle().fill(Ink.rule).frame(height: 0.5).padding(.horizontal, 14) }
        }
    }

    private func counts(compact: Bool) -> some View {
        HStack(spacing: 10) {
            ForEach(Vendor.allCases, id: \.self) { vendor in
                let count = agents.filter { $0.vendor == vendor }.count
                if count > 0 {
                    HStack(spacing: 4) {
                        ThemedVendorMark(vendor: vendor)
                        Text(String(count) + (compact ? "" : " " + vendor.title))
                            .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Ink.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(vendor.title + ", " + String(count))
                    .help(vendor.title)
                }
            }
        }
        .fixedSize()
    }
}

/// The second click of a double click: the tap fires on every click, so a single click is never delayed.
enum RowClick {
    @MainActor static var isDouble: Bool {
        // clickCount throws on anything but a mouse event (keyboard or VoiceOver activation).
        guard let e = NSApp.currentEvent, e.type == .leftMouseUp || e.type == .leftMouseDown else { return false }
        return e.clickCount == 2
    }
}

/// A list row: hover highlight, optional tree connector for subagents, click selects, double click opens the agent's window.
private struct Row<Content: View>: View {
    var indent = false
    var last = false
    var selected = false
    var action: (() -> Void)?
    var open: (() -> Void)?
    @ViewBuilder var content: () -> Content
    @State private var hover = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 7) {
            if indent { TreeLine(last: last).frame(width: 12) }
            content()
            if let open {
                PanelTool(icon: "arrow.up.right", title: Loc.t("Open session", "Открыть сессию"), action: open)
                    .opacity(hover || selected ? 1 : 0)
                    .allowsHitTesting(hover || selected)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: indent ? 25 : 30)
        .background {
            if selected { ThemeRowFill(style: Ink.optionOn) }
            else if hover && action != nil { ThemeRowFill(style: Ink.hover) }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { if RowClick.isDouble, let open { open() } else { action?() } }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: Loc.t("Show card", "Показать карточку")) { action?() }
        .accessibilityAction(named: Loc.t("Open session", "Открыть сессию")) { open?() }
    }
}

struct TreeLine: View {
    let last: Bool
    var body: some View {
        GeometryReader { g in
            Path { p in
                // Starts a little below the top so it never touches a wrapped line of the row above.
                let x: CGFloat = 4, mid = g.size.height / 2
                p.move(to: CGPoint(x: x, y: 4))
                p.addLine(to: CGPoint(x: x, y: last ? mid : g.size.height))
                p.move(to: CGPoint(x: x, y: mid))
                p.addLine(to: CGPoint(x: g.size.width, y: mid))
            }
            .stroke(Ink.faint, lineWidth: 1)
        }
    }
}

struct Pill: ButtonStyle {
    let primary: Bool
    var bordered = false
    var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, primary: primary, bordered: bordered, hovered: hovered)
    }
}

private struct PillBody: View {
    let configuration: ButtonStyleConfiguration
    let primary: Bool
    let bordered: Bool
    let hovered: Bool
    @Environment(\.theme) private var theme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.pillRadius, style: theme.cornerStyle)
        let pressed = configuration.isPressed
        if theme.bracketPills && !bordered {
            // A terminal menu item: brackets, inverted when it is the default choice.
            HStack(spacing: 0) { Text("[ "); configuration.label; Text(" ]") }
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .padding(.horizontal, primary ? 2 : 0).padding(.vertical, 1)
                .background(Rectangle().fill(primary || pressed ? AnyShapeStyle(Ink.primary) : AnyShapeStyle(Color.clear)))
                .foregroundStyle(primary || pressed ? Ink.primaryText : Ink.pillText)
                .fixedSize()
        } else {
            pill(shape: shape, pressed: pressed)
        }
    }

    private func pill(shape: RoundedRectangle, pressed: Bool) -> some View {
        configuration.label
            .font(.system(size: 11, weight: theme.hardShadow ? .heavy : primary ? .semibold : .medium,
                          design: theme.id == .console ? .monospaced : theme.design))
            .padding(.horizontal, theme.pillRadius > 20 ? 10 : 8).padding(.vertical, theme.id == .terminal || theme.id == .pixel ? 4 : 3)
            .background {
                if primary, let colors = theme.primaryGradient {
                    shape.fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                } else {
                    shape.fill(primary ? Ink.primary : hovered ? Ink.optionOn : Ink.pill)
                }
            }
            .overlay {
                if theme.hardShadow { shape.strokeBorder(Color.black, lineWidth: 1.5) }
                else if !primary { shape.strokeBorder(bordered ? AnyShapeStyle(Ink.pillText.opacity(hovered ? 0.65 : 0.35)) : AnyShapeStyle(Ink.pillStroke), lineWidth: theme.id == .synthwave || theme.id == .phosphor || theme.id == .blueprint ? 1 : 0.5) }
            }
            .foregroundStyle(primary ? Ink.primaryText : Ink.pillText)
            // Neo-brutal buttons sit on a hard black shadow and sink into it when pressed.
            .background { if theme.hardShadow { shape.fill(Color.black).offset(x: pressed ? 0 : 2, y: pressed ? 0 : 2) } }
            .offset(x: theme.hardShadow && pressed ? 2 : 0, y: theme.hardShadow && pressed ? 2 : 0)
            .shadow(color: primary && theme.id == .synthwave ? Color(red: 1, green: 0.3, blue: 0.7).opacity(0.7) : .clear, radius: 6)
            .opacity(!theme.hardShadow && pressed ? 0.7 : 1)
            .padding(.trailing, theme.hardShadow ? 2 : 0).padding(.bottom, theme.hardShadow ? 2 : 0)
            .fixedSize()
    }
}

/// Text that gives off light. Themes without it get no shadow at all: even a clear one moves the list offscreen and changes how it renders.
struct Glow: ViewModifier {
    let color: Color?
    func body(content: Content) -> some View {
        if let color { content.shadow(color: color, radius: 3) } else { content }
    }
}
