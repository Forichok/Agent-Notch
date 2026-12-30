import SwiftUI
import NotchCore

enum CardFocus: Hashable {
    case commands, file(String), test(LaterEdit), rerun(LaterEdit)

    var tab: CardTab { path == nil ? .log : .files }
    var path: String? { if case let .file(path) = self { return path }; return nil }
    var evidence: LaterEdit? {
        switch self {
        case .test(let edit), .rerun(let edit): edit
        default: nil
        }
    }
}

struct CardView: View {
    let agent: Agent
    let detail: AgentDetail?
    var loading = false
    var blocks: [CardBlock] = CardBlock.allCases
    var context: ContextUsage?
    var cost: SessionCost?
    var onOpen: () -> Void = {}
    /// The desktop widget's card wears the widget's style; every other card follows the app theme.
    var style: Theme?
    var embedded = false
    let focusedFile: String?
    let focusedTest: LaterEdit?
    let focusedRerun: LaterEdit?
    var requestsOnly: Binding<Bool>?
    var resources: SessionResourceLine?
    let review: LaterEdit?
    var children: [Agent]
    var onHeight: (CGFloat) -> Void
    @State private var tab: CardTab?
    @State private var hovered: String?
    @State private var overOpen = false
    @EnvironmentObject private var settings: AppSettings

    init(agent: Agent, detail: AgentDetail?, loading: Bool = false, blocks: [CardBlock] = CardBlock.allCases,
         context: ContextUsage? = nil, cost: SessionCost? = nil, tab: CardTab? = nil, style: Theme? = nil, embedded: Bool = false,
         focusedFile: String? = nil, focusedTest: LaterEdit? = nil, focusedRerun: LaterEdit? = nil,
         review: LaterEdit? = nil, requestsOnly: Binding<Bool>? = nil,
         resources: SessionResourceLine? = nil, children: [Agent] = [],
         onHeight: @escaping (CGFloat) -> Void = { _ in },
         onOpen: @escaping () -> Void = {}) {
        self.agent = agent; self.detail = detail; self.loading = loading; self.blocks = blocks
        self.context = context; self.cost = cost; self.style = style; self.onOpen = onOpen
        self.children = children; self.onHeight = onHeight; self.embedded = embedded
        self.focusedFile = focusedFile
        self.focusedTest = focusedTest
        self.focusedRerun = focusedRerun
        self.requestsOnly = requestsOnly
        self.resources = resources
        self.review = review
        _tab = State(initialValue: tab)
    }

    private var theme: Theme { style ?? settings.currentTheme }
    private var tabs: [CardTab] { CardContent.tabs(blocks: blocks) }
    private var visibleTab: CardTab? { tab.flatMap { tabs.contains($0) ? $0 : nil } }

    var body: some View {
        let brief = CardBrief(agent: agent, detail: detail, blocks: blocks)
        VStack(alignment: .leading, spacing: 0) {
            header(brief: brief).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
                .background(CardHeight())
            if !tabs.isEmpty { navigation.background(CardHeight()) }
            Rectangle().fill(Ink.rule).frame(height: 1)
            ScrollView {
                Group {
                    if visibleTab == nil {
                        CardOverview(agent: agent, detail: detail, blocks: blocks, children: children, brief: brief, loading: loading,
                                     review: review, showTab: selectTab)
                    } else if loading {
                        CardNotice(icon: "clock", text: Loc.t("Reading the log…", "Читаем журнал…"))
                    } else if let detail, let visibleTab {
                        let rerun = visibleTab == .log && focusedRerun?.isRerunSuperseded(in: detail, cwd: agent.cwd) != true
                            ? focusedRerun : nil
                        CardTabBody(detail: detail, tab: visibleTab, blocks: blocks, cwd: agent.cwd,
                                    isSubagent: agent.parentId != nil, focusedFile: focusedFile,
                                    focusedTest: focusedTest, focusedRerun: rerun, showTab: selectTab)
                    } else {
                        CardNotice(icon: "doc.badge.clock", text: Loc.t("The log is not available yet", "Журнал пока недоступен"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(CardHeight())
            }
            .id(visibleTab)
            VStack(alignment: .leading, spacing: 6) { metrics }
                .padding(.horizontal, 16).padding(.bottom, 12)
            .background(CardHeight())
        }
        .onPreferenceChange(CardHeightKey.self) { height in onHeight(height + 1) }
        .frame(width: embedded ? nil : 340)
        .frame(maxHeight: .infinity, alignment: .top)
        .modifier(CardSurface(embedded: embedded, theme: theme))
        .themed(theme)
        .font(.system(size: 12.5, design: theme.design))
        .foregroundStyle(Ink.text)
    }

    private func selectTab(_ item: CardTab?) {
        guard item != visibleTab, item.map(tabs.contains) ?? true else { return }
        tab = item
        SoundPlayer.shared.play(.cardTabChanged, settings: settings)
    }

    private var navigation: some View {
        HStack(spacing: 0) {
            destination(nil)
            ForEach(tabs, id: \.self) { destination($0) }
        }
        .padding(.horizontal, 10).padding(.bottom, 6)
    }

    private func destination(_ item: CardTab?) -> some View {
        let name = item.map { SettingsText.name($0.rawValue) } ?? Loc.t("Overview", "Обзор")
        let icon = switch item {
        case nil: "rectangle.grid.1x2"
        case .done: "checkmark.circle"
        case .remaining: "list.bullet"
        case .files: "doc.on.doc"
        case .log: "terminal"
        case .prompts: "text.bubble"
        }
        let selected = item == visibleTab
        return Button { selectTab(item) } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).accessibilityHidden(true)
                Text(name).font(.system(size: 10, weight: selected ? .bold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.9)
            }
            .foregroundStyle(selected ? Ink.accent : hovered == name ? Ink.strong : Ink.secondary)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(RoundedRectangle(cornerRadius: min(theme.pillRadius, 6)).fill(Ink.accent.opacity(selected ? 0.13 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { hovered = name } else if hovered == name { hovered = nil } }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func header(brief: CardBrief?) -> some View {
        let title = visibleTab == nil && brief?.isTitle == true ? (brief?.preview ?? agent.title) : agent.title
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                AgentStatusMark(agent: agent)
                Text(agent.vendor.title.uppercased()).tracking(1)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                Rectangle().fill(Ink.rule).frame(width: 1, height: 10)
                Text(CardState.label(agent)).fontWeight(.semibold).foregroundStyle(CardState.ink(agent))
                Spacer(minLength: 2)
                if let requestsOnly {
                    let active = requestsOnly.wrappedValue
                    let label = active
                        ? Loc.t("Restore all sounds for this session", "Вернуть все звуки этой сессии")
                        : Loc.t("Only sound for questions and approvals until this session ends",
                                "До конца сессии озвучивать только вопросы и запросы разрешения")
                    Button { requestsOnly.wrappedValue.toggle() } label: {
                        Image(systemName: active ? "bell.slash.fill" : "bell")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(active ? Ink.waiting : Ink.secondary)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(label).accessibilityLabel(label)
                    .accessibilityValue(active ? Loc.t("Requests only", "Только запросы") : Loc.t("All sounds", "Все звуки"))
                }
                Button(action: onOpen) {
                    HStack(spacing: 4) {
                        Text(Loc.t("Open", "Открыть"))
                        Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true)
                    }
                }
                .buttonStyle(Pill(primary: false, hovered: overOpen))
                .onHover { overOpen = $0 }
                .help(Loc.t("Open the session", "Открыть сессию"))
            }
            Text(title).font(.system(size: 18, weight: .bold, design: theme.design))
                .foregroundStyle(Ink.strong).lineLimit(2).help(title)
            let location = [agent.project, agent.branch ?? detail?.meta.branch, agent.worktree ?? detail?.meta.worktree]
                .compactMap { $0 }.reduce(into: [String]()) { parts, name in
                    if !name.isEmpty && name != agent.title && !parts.contains(name) { parts.append(name) }
                }.joined(separator: "  ·  ")
            if !location.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "folder").accessibilityHidden(true)
                    Text(location).lineLimit(2).truncationMode(.middle).help(location)
                }
            }
        }
        .foregroundStyle(Ink.secondary)
        .font(.system(size: 11.5))
    }

    @ViewBuilder private var metrics: some View {
        let showModel = blocks.contains(.modelTime)
        let showUsage = blocks.contains(.contextCost)
        let model = detail?.meta.model ?? agent.model
        let effort = detail?.meta.effort ?? agent.effort
        let amount = showUsage ? CardFormat.cost(cost) : nil
        let start = showModel ? (detail?.meta.startedAt ?? (agent.startedAt > 0 ? agent.startedAt : nil)) : nil
        let modelRow = (showModel && (model != nil || effort != nil)) || start != nil || amount != nil
        if modelRow || (showUsage && (context != nil || resources != nil)) {
            Rectangle().fill(Ink.rule).frame(height: 1)
        }
        if modelRow {
            HStack(spacing: 6) {
                if showModel {
                    if let model {
                        Text(model).fontWeight(.medium).foregroundStyle(Ink.text)
                            .lineLimit(1).truncationMode(.middle).help(model)
                    }
                    if let effort {
                        let label = SettingsText.name("effort") + " · \(effort.rawValue)/4"
                        EffortBars(effort: effort).accessibilityLabel(label).help(label)
                    }
                    Spacer(minLength: 3)
                    if let start {
                        SurfaceTimeline(every: 1) { date in
                            if let duration = CardFormat.runTime(startedAt: start, lastAt: detail?.meta.lastAt ?? (agent.lastAt > 0 ? agent.lastAt : nil),
                                                                 live: agent.state.isLive, now: date.timeIntervalSince1970) {
                                HStack(spacing: 4) {
                                    Image(systemName: "clock").accessibilityHidden(true)
                                    Text(duration)
                                }
                                .fixedSize().help(SettingsText.name("runningTime"))
                            }
                        }
                    }
                }
                if let amount {
                    Text(amount).fixedSize().foregroundStyle(Ink.text)
                        .padding(.leading, showModel ? 4 : 0)
                        .accessibilityLabel(SettingsText.name("cost") + " " + amount)
                        .help(Loc.t("Session estimate at public model prices", "Примерная стоимость сессии по открытым тарифам моделей"))
                }
            }
            .monospacedDigit().font(.system(size: 11)).foregroundStyle(Ink.secondary)
        }
        if showUsage, let context {
            let label = UsageViewText.context(context)
            HStack(spacing: 10) {
                Text(label.prefix(1).uppercased() + label.dropFirst()).fixedSize().monospacedDigit()
                Capsule().fill(Ink.faint.opacity(theme.hardShadow ? 0.2 : 1))
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule().fill(UsageView.contextTone(context.percent).usageColor)
                                .frame(width: proxy.size.width * UsageView.fraction(context.percent))
                        }
                    }
                    .frame(height: 4)
                    .accessibilityHidden(true)
            }
            .font(.system(size: 10.5)).foregroundStyle(Ink.secondary)
            .help(Loc.t("\(context.usedTokens) of \(context.windowTokens) tokens", "\(context.usedTokens) из \(context.windowTokens) токенов"))
        }
        if showUsage, let resources { resources }
    }
}

private struct CardHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

private struct CardHeight: View {
    var body: some View {
        GeometryReader { proxy in Color.clear.preference(key: CardHeightKey.self, value: proxy.size.height) }
    }
}

struct CardNotice: View {
    let icon: String
    let text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 21)).accessibilityHidden(true)
            Text(text).multilineTextAlignment(.center)
        }
        .foregroundStyle(Ink.secondary)
        .frame(maxWidth: .infinity).padding(.vertical, 36)
    }
}

private struct CardSurface: ViewModifier {
    let embedded: Bool
    let theme: Theme

    @ViewBuilder func body(content: Content) -> some View {
        if embedded { content } else { content.themeSurface(theme) }
    }
}

struct LiveCardView: View {
    @ObservedObject var model: CardDetailModel
    @ObservedObject var store: Store
    @ObservedObject var settings: AppSettings
    var widget = false
    var embedded = false
    var focus: CardFocus?
    var style: Theme?
    var onHeight: (CGFloat) -> Void = { _ in }
    let onOpen: (Agent) -> Void
    @Environment(\.themeSnapshot) private var snapshot
    @State private var reading: ProcessReading?
    @State private var retry = 0
    @State private var sampling = false

    private struct Sample: Equatable {
        let source: ProcessReading.Source?
        let retry: Int
    }

    var body: some View {
        if let agent = model.agent, !settings.presentationMode {
            let reviews = evidence(for: agent)
            let source = ProcessReading.Source(agent, enabled: !snapshot && settings.cardBlockShown(.contextCost))
            CardView(agent: agent, detail: model.detail, loading: model.loading,
                     blocks: DisplayOrder.visible(settings.cardBlocks), context: model.context, cost: model.cost,
                     tab: focus?.tab, style: style ?? (widget ? settings.widgetTheme : nil), embedded: embedded, focusedFile: focus?.path,
                     focusedTest: reviews.test, focusedRerun: reviews.rerun, review: reviews.overview,
                     requestsOnly: agent.state.isLive && settings.sounds ? Binding(
                        get: { store.requestsOnlySessions.contains(agent.id) },
                        set: { store.setRequestsOnly($0, for: agent.id) }) : nil,
                     resources: resourceLine(for: source),
                     children: settings.rows.subagentTree == .hidden ? [] : model.children.filter { settings.rows.showFinished || $0.state.isLive },
                     onHeight: onHeight, onOpen: { onOpen(agent) })
                .id(agent.id)
                .environmentObject(settings)
                .task(id: Sample(source: source, retry: retry)) {
                    if reading?.source != source { reading = nil }
                    guard let source else { sampling = false; return }
                    sampling = true
                    if reading == nil {
                        // Arrow navigation often passes many sessions before settling on one.
                        do { try await Task.sleep(for: .milliseconds(520)) } catch { return }
                    }
                    let value = await SessionResources.sample(for: agent)
                    guard !Task.isCancelled else { return }
                    reading = value.map { ProcessReading(source: source, time: Date(), sample: $0) }
                    sampling = false
                }
                .onChange(of: agent, initial: true) { _, agent in
                    if agent.state == .waiting { store.markWaitingSessionSeen(agent.id) }
                }
        }
    }

    private func resourceLine(for source: ProcessReading.Source?) -> SessionResourceLine? {
        guard let reading, reading.source == source else { return nil }
        return SessionResourceLine(reading: reading, updating: sampling) { retry &+= 1 }
    }

    private func evidence(for agent: Agent) -> (overview: LaterEdit?, test: LaterEdit?, rerun: LaterEdit?) {
        guard !agent.interrupted, !store.desk.laterEdits.isEmpty,
              agent.state == .done || focus?.evidence != nil else { return (nil, nil, nil) }
        let visible = PanelActivity.visible(store.deskProjects, hideChildren: settings.rows.subagentTree == .hidden)
        let reviews = store.editReviews(in: Dictionary(visible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }))
        let overview = reviews.first { $0.subject.id == agent.id }?.edit
        guard let requested = focus?.evidence,
              let current = reviews.first(where: { $0.edit.matchesOriginal(requested) }) else { return (overview, nil, nil) }
        switch focus {
        case .test where current.subject.id == agent.id:
            return (overview, current.edit, nil)
        case .rerun where current.runner?.id == agent.id && current.edit.rerun == requested.rerun
                && current.edit.editedAt == requested.editedAt:
            return (overview, nil, current.edit)
        default: return (overview, nil, nil)
        }
    }
}
