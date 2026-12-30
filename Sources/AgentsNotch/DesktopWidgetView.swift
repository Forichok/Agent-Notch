import SwiftUI
import NotchCore

/// What the widget window shares with its view: its own card selection and whether it is being dragged.
@MainActor
final class WidgetModel: ObservableObject {
    @Published var selected: Agent.ID?
    @Published var dragging = false
    /// Bumped whenever the widget may have just come into view or under the pointer: answer buttons re-arm from zero.
    @Published var armEpoch = 0
    /// The tallest the list may be on the current display; past it the list scrolls.
    @Published var maxListHeight: CGFloat = 600
}

extension WidgetLine {
    /// Stable identity, so a row's state never passes to another agent when lines shift.
    var key: String {
        switch self {
        case .project(let name): "p:" + name
        case .session(let a, _): "s:" + a.id
        case .kid(let a, _): "k:" + a.id
        case .doneKids(let kids): "d:" + (kids.first?.id ?? "")
        case .attention(let a, _): "a:" + a.id
        case .more: "more"
        }
    }
}

extension WidgetSize {
    var width: CGFloat {
        switch self {
        case .small: 260
        case .medium: 340
        case .large: 380
        }
    }
    var minHeight: CGFloat {
        switch self {
        case .small: 170
        case .medium: 230
        case .large: 420
        }
    }
    /// Rows the list may take before it makes room (see WidgetPlan).
    var capacity: Int {
        switch self {
        case .small: 4
        case .medium: 9
        case .large: 18
        }
    }
}

enum WidgetMenuText {
    static var size: String { Loc.t("Size", "Размер") }
    static func size(_ s: WidgetSize) -> String {
        switch s {
        case .small: Loc.t("Small", "Маленький")
        case .medium: Loc.t("Medium", "Средний")
        case .large: Loc.t("Large", "Большой")
        }
    }
    static var style: String { Loc.t("Widget style", "Стиль виджета") }
    static var processLoad: String { Loc.t("CPU and RAM", "CPU и память") }
    static var followTheme: String { Loc.t("Same as theme", "Как тема") }
    static var hide: String { Loc.t("Hide widget", "Скрыть виджет") }
    static var settings: String { Loc.t("Settings…", "Настройки…") }
    static var title: String { Loc.t("Desktop widget", "Виджет на рабочем столе") }
    static var help: String {
        Loc.t("Lies on the desktop under all windows. Drag it anywhere; right-click for size and style.",
              "Лежит на рабочем столе под всеми окнами. Перетащите куда удобно; правый клик — размер и стиль.")
    }
    static func done(_ n: Int) -> String { Loc.t("\(n) more done", "ещё \(n) готово") }
}

/// The desktop widget: a big count, the agents by project with their requests, the limits at the bottom.
/// Every style draws the same lines and buttons; only the dress changes.
struct DesktopWidgetView: View {
    @ObservedObject var store: Store
    @ObservedObject var model: WidgetModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var usage: UsageModel
    @Environment(\.surfaceActive) private var active
    // Previews and snapshots can display fixture readings without becoming observers.
    var observeProcesses = false
    var onSize: (CGSize) -> Void = { _ in }
    var onDrag: (_ ended: Bool) -> Void = { _ in }
    var openSettings: () -> Void = {}
    @GestureState private var dragActive = false
    @State private var listHeight: CGFloat = 0
    @State private var focusedProject: String?

    var body: some View {
        if settings.presentationMode {
            PrivateSummary(counts: PrivacyCounts(store), theme: settings.widgetTheme, widget: true)
                .frame(width: settings.widget.size.width)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in Color.clear.onAppear { onSize(g.size) }.onChange(of: g.size) { _, s in onSize(s) } })
        } else {
            details
        }
    }

    @ViewBuilder private var details: some View {
        let theme = settings.widgetTheme
        let size = settings.widget.size
        let projects = store.projects
        let live = projects.flatMap(\.live)
        let panorama = settings.showPanorama && size != .small && store.hooks.pending.isEmpty
            && [.midnight, .pixel, .terminal].contains(theme.id)
        let focused = panorama ? projects.first { $0.name == focusedProject } : nil
        VStack(alignment: .leading, spacing: 0) {
            if panorama {
                VStack(spacing: 7) {
                    ProjectPanorama(projects: projects, focused: focused?.name) { name in
                        focusedProject = focusedProject == name ? nil : name
                    }
                    .frame(height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: theme.id == .pixel ? 0 : 7))
                    WidgetPanoramaReadout(live: focused?.live.count ?? live.count,
                                          projects: projects.count, focused: focused?.name) {
                        focusedProject = nil
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
            } else {
                WidgetHero(live: live.count, waiting: live.filter { $0.state == .waiting }.count,
                           errors: live.filter { $0.state == .error }.count, size: size)
            }
            if projects.isEmpty {
                Text(SettingsListText.empty(minutes: settings.appearance.finishedMinutes))
                    .font(.system(size: 11)).foregroundStyle(dim).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 8)
            } else {
                list(projects, focused: focused, size: size)
            }
            Spacer(minLength: 0)
            WidgetLimits(usage: usage, compact: size == .small)
        }
        .padding(.vertical, 10)
        .modifier(Glow(color: theme.glow))
        .frame(width: size.width, alignment: .topLeading)
        // An empty widget stays compact rather than holding a gap above the limits.
        .frame(minHeight: projects.isEmpty ? 0 : size.minHeight, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .themeSurface(theme, radius: max(theme.radius, theme.id == .pixel ? 0 : 18))
        .themed(theme)
        .font(.system(size: 12, design: theme.design))
        .foregroundStyle(Ink.text)
        .background(GeometryReader { g in Color.clear.onAppear { onSize(g.size) }.onChange(of: g.size) { _, s in onSize(s) } })
        // Gesture state resets on a cancelled drag too, so the drop always lands and the buttons wake up again.
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .updating($dragActive) { _, active, _ in active = true }
            .onChanged { _ in onDrag(false) })
        .onChange(of: dragActive) { _, active in if !active { onDrag(true) } }
        .onHover { inside in if inside { model.armEpoch += 1 } }
        .onChange(of: focused?.name) { _, value in
            if value == nil { focusedProject = nil }
        }
        .contextMenu { menu }
    }

    @ViewBuilder private func list(_ projects: [ProjectNode], focused: ProjectNode?, size: WidgetSize) -> some View {
        let pinned = Set(store.hooks.pending.map(\.event.agentKey))
        let lines = focused.map {
            WidgetPlan.focusedLines(projects, selection: $0, tree: settings.rows.subagentTree, order: settings.rows.sort)
        } ?? WidgetPlan.lines(settings.listSections(projects), tree: settings.rows.subagentTree, pinned: pinned,
                              capacity: size.capacity)
        let meters = settings.widget.showProcessLoad
        let layout: [String] = meters ? lines.map { line in
            switch line {
            case .session(let a, _), .kid(let a, _), .attention(let a, _):
                (ProcessReading.Source(a, enabled: true) == nil ? "" : "+") + line.key
            default: line.key
            }
        } + store.hooks.pending.map { "ticket:\($0.ticket)" } : []
        let rows = VStack(alignment: .leading, spacing: 0) {
            ForEach(lines, id: \.key) { line in
                self.line(line, projects: projects, focused: focused?.name, layout: layout)
            }
        }
        .environment(\.widgetMonitor, meters ? store.listResources : nil)
        .padding(.top, 2)
        .background(GeometryReader { g in Color.clear.onAppear { listHeight = g.size.height }.onChange(of: g.size.height) { _, h in listHeight = h } })
        // Many requests or a long plan can outgrow the display; then the list scrolls instead of leaving the screen.
        // Preserve row identity when expanding command text crosses the scroll threshold.
        ScrollView { rows }
            .frame(height: min(max(1, listHeight), model.maxListHeight))
            .modifier(ObserveVisibleProcesses(model: store.listResources,
                      enabled: observeProcesses && active && settings.widget.enabled && meters))
    }

    // A row appearing above a request can move its Allow button under the pointer.
    private struct ArmKey: Equatable {
        let request: String
        let layout: [String]
    }

    @ViewBuilder private func line(_ line: WidgetLine, projects: [ProjectNode], focused: String?, layout: [String]) -> some View {
        switch line {
        case .project(let name):
            WidgetProjectHeader(name: name)
        case .session(let agent, let folded):
            WidgetRow(agent: agent, folded: folded, select: select, open: { store.open($0) })
        case .kid(let agent, let last):
            WidgetRow(agent: agent, small: true, indent: true, last: last, select: select, open: { store.open($0) })
        case .doneKids(let kids):
            HStack(spacing: 7) {
                TreeLine(last: true).frame(width: 12)
                HStack(spacing: 2) {
                    ForEach(kids) { k in
                        Button { RowClick.isDouble ? store.open(k) : select(k) } label: { AgentStatusMark(agent: k, small: true).padding(2) }.buttonStyle(.plain)
                    }
                }
                Text(kids.count == 1 ? "\(kids[0].title) — " + Loc.t("done", "готово") : WidgetMenuText.done(kids.count))
                    .foregroundStyle(dim).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 11))
            .padding(.horizontal, 14).frame(minHeight: 22)
        case .attention(let agent, let parent):
            let project = projects.first { p in p.all.contains { $0.id == agent.id } }?.name ?? agent.project
            let item = AttentionItem(agent: agent, project: project, parent: parent)
            let asks = store.hooks.pending.filter { $0.event.agentKey == agent.id }
            if asks.isEmpty {
                ArmedRow(key: ArmKey(request: "\(agent.id).\(model.armEpoch)", layout: layout), dragging: model.dragging) {
                    AttentionRow(item: item, multi: focused != nil && project != focused, store: store, ask: nil, select: select)
                }
            } else {
                ForEach(asks) { ask in
                    ArmedRow(key: ArmKey(request: "\(ask.ticket).\(model.armEpoch)", layout: layout), dragging: model.dragging) {
                        AttentionRow(item: item, multi: false, store: store, ask: ask, select: select)
                    }
                }
            }
        case .more(let n):
            Text(WidgetText.more(n)).font(.system(size: 11)).foregroundStyle(dim)
                .padding(.horizontal, 14).padding(.vertical, 4)
        }
    }

    private func select(_ agent: Agent) {
        model.selected = model.selected == agent.id ? nil : agent.id
    }

    @ViewBuilder private var menu: some View {
        Picker(WidgetMenuText.size, selection: $settings.widget.size) {
            ForEach(WidgetSize.allCases, id: \.self) { Text(WidgetMenuText.size($0)).tag($0) }
        }
        Picker(WidgetMenuText.style, selection: $settings.widget.style) {
            Text(WidgetMenuText.followTheme).tag(ThemeID?.none)
            Divider()
            ForEach(ThemeID.allCases, id: \.self) { Text(SettingsText.theme($0)).tag(ThemeID?.some($0)) }
        }
        Divider()
        Toggle(WidgetMenuText.processLoad, isOn: $settings.widget.showProcessLoad)
        Divider()
        Button(WidgetMenuText.hide) { settings.widget.enabled = false }
        Button(WidgetMenuText.settings, action: openSettings)
    }
}

extension EnvironmentValues {
    @Entry var widgetMonitor: ListResourceMonitor? = nil
}

struct WidgetProcessLine: View {
    let agent: Agent
    var select: ((Agent) -> Void)? = nil
    @Environment(\.widgetMonitor) private var monitor

    var body: some View {
        if let monitor, ProcessReading.Source(agent, enabled: true) != nil {
            let reading = ProcessMeter(agent: agent, monitor: monitor, inline: true)
            if let select {
                // In an attention row only the title and this reading open the
                // card. Keep the tap target separate from the reply controls.
                Button { select(agent) } label: { reading.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHint(Loc.t("Show the agent card", "Показать карточку агента"))
            } else {
                reading
            }
        }
    }
}

private struct WidgetProjectHeader: View {
    let name: String
    @Environment(\.theme) private var theme
    var body: some View {
        Text(theme.headingPrefix + (theme.headingUppercase ? name.uppercased() : name))
            .font(theme.headingFont).tracking(theme.headingUppercase ? 0.8 : 0)
            .foregroundStyle(theme.headingUppercase ? Ink.dim : Ink.secondary)
            .lineLimit(1)
            .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 2)
    }
}

/// One agent: the notch's row parts, the folded subagents as a counter, the run time ticking on the right.
private struct WidgetRow: View {
    let agent: Agent
    var folded = 0
    var small = false
    var indent = false
    var last = false
    let select: (Agent) -> Void
    let open: (Agent) -> Void
    @State private var hover = false
    @Environment(\.theme) private var theme
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 7) {
                if indent { TreeLine(last: last).frame(width: 12) }
                RowParts(agent: agent, small: small, excluding: [.runningTime])
                    .opacity(agent.state.isLive ? 1 : 0.6)
                Spacer(minLength: 4)
                if folded > 0 { Text("+\(folded)").font(.system(size: 10.5, weight: .medium)).foregroundStyle(dim) }
                if settings.rowPartShown(.runningTime) { WidgetClock(agent: agent) }
            }
            .frame(minHeight: 22)
            WidgetProcessLine(agent: agent)
                .padding(.leading, (indent ? 19 : 0) + (settings.widget.size == .small ? 0 : 15))
                .offset(y: -2.5)
        }
        .padding(.horizontal, 14 + theme.rowInset)
        .background { if hover { ThemeRowFill(style: Ink.hover) } }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { RowClick.isDouble ? open(agent) : select(agent) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Loc.t("Show the agent card", "Показать карточку агента"))
        .accessibilityAction { select(agent) }
        .accessibilityAction(named: Loc.t("Open session", "Открыть сессию")) { open(agent) }
    }
}

/// "12:40" while the agent runs; nothing once it is done.
struct WidgetClock: View {
    let agent: Agent
    var body: some View {
        if agent.state.isLive, agent.startedAt > 0 {
            SurfaceTimeline(every: Date().timeIntervalSince1970 - agent.startedAt < 3600 ? 1 : 60) { date in
                if let text = Self.text(startedAt: agent.startedAt, now: date.timeIntervalSince1970) {
                    Text(text).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Ink.secondary)
                }
            }
        }
    }

    /// m:ss under an hour, then h:mm; over two days is a start time from somewhere else.
    static func text(startedAt: Double, now: Double) -> String? {
        let elapsed = now - startedAt
        guard elapsed.isFinite, elapsed >= 0, elapsed < 2 * 86_400 else { return nil }
        let s = Int(elapsed)
        if s < 3600 { return String(format: "%d:%02d", s / 60, s % 60) }
        return String(format: "%d:%02d %@", s / 3600, s % 3600 / 60, Loc.t("h", "ч"))
    }
}
