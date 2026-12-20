import SwiftUI
import NotchCore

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
    @State private var tab: CardTab
    @State private var hovered: CardTab?
    @State private var overOpen = false
    @EnvironmentObject private var settings: AppSettings

    init(agent: Agent, detail: AgentDetail?, loading: Bool = false, blocks: [CardBlock] = CardBlock.allCases,
         context: ContextUsage? = nil, cost: SessionCost? = nil, tab: CardTab = .done, style: Theme? = nil,
         onOpen: @escaping () -> Void = {}) {
        self.agent = agent; self.detail = detail; self.loading = loading; self.blocks = blocks
        self.context = context; self.cost = cost; self.style = style; self.onOpen = onOpen
        _tab = State(initialValue: tab)
    }

    private var theme: Theme { style ?? settings.currentTheme }
    private var tabs: [CardTab] { CardContent.tabs(blocks: blocks) }
    private var visibleTab: CardTab? { tabs.contains(tab) ? tab : tabs.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 7)
            if !tabs.isEmpty { navigation }
            ScrollView {
                Group {
                    if tabs.isEmpty {
                        CardNotice(icon: "eye.slash", text: Loc.t("Tabs are hidden in settings", "Вкладки скрыты в настройках"))
                    } else if loading {
                        CardNotice(icon: "clock", text: Loc.t("Reading the log…", "Читаем журнал…"))
                    } else if let detail, let visibleTab {
                        CardTabBody(detail: detail, tab: visibleTab, blocks: blocks, cwd: agent.cwd,
                                    isSubagent: agent.parentId != nil, showTab: selectTab)
                    } else {
                        CardNotice(icon: "doc.badge.clock", text: Loc.t("The log is not available yet", "Журнал пока недоступен"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .id(visibleTab)
        }
        .frame(width: 340)
        .frame(maxHeight: .infinity, alignment: .top)
        .themeSurface(theme)
        .themed(theme)
        .font(.system(size: 12.5, design: theme.design))
        .foregroundStyle(Ink.text)
    }

    private func selectTab(_ item: CardTab) {
        guard item != visibleTab, tabs.contains(item) else { return }
        tab = item
        SoundPlayer.shared.play(.cardTabChanged, settings: settings)
    }

    private var navigation: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { item in
                let selected = visibleTab == item
                Button { selectTab(item) } label: {
                    Text(SettingsText.name(item.rawValue))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(selected || hovered == item ? Ink.strong : Ink.secondary)
                        .fixedSize()
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if selected { Capsule().fill(Ink.accent).frame(height: 2).padding(.horizontal, 3) }
                        }
                }
                .buttonStyle(.plain)
                .onHover { if $0 { hovered = item } else if hovered == item { hovered = nil } }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 9)
        .background(alignment: .bottom) { Rectangle().fill(Ink.rule.opacity(0.85)).frame(height: 0.5) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AgentStatusMark(agent: agent)
                Text(agent.title).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Ink.strong).lineLimit(2).help(agent.title)
                Spacer(minLength: 2)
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
            let location = [agent.project, agent.branch ?? detail?.meta.branch, agent.worktree ?? detail?.meta.worktree]
                .compactMap { $0 }.reduce(into: [String]()) { parts, name in
                    if !name.isEmpty && !parts.contains(name) { parts.append(name) }
                }.joined(separator: "  ·  ")
            if !location.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "folder").accessibilityHidden(true)
                    Text(location).lineLimit(2).truncationMode(.middle).help(location)
                }
            }
            metrics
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
        let start = showModel ? detail?.meta.startedAt : nil
        if (showModel && (model != nil || effort != nil)) || start != nil || amount != nil {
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
                            if let duration = CardFormat.runTime(startedAt: start, lastAt: detail?.meta.lastAt,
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
            .monospacedDigit()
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
            .help(Loc.t("\(context.usedTokens) of \(context.windowTokens) tokens", "\(context.usedTokens) из \(context.windowTokens) токенов"))
        }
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

struct LiveCardView: View {
    @ObservedObject var model: CardDetailModel
    @ObservedObject var settings: AppSettings
    var widget = false
    let onOpen: (Agent) -> Void

    var body: some View {
        if let agent = model.agent {
            CardView(agent: agent, detail: model.detail, loading: model.loading,
                     blocks: DisplayOrder.visible(settings.cardBlocks), context: model.context, cost: model.cost,
                     style: widget ? settings.widgetTheme : nil, onOpen: { onOpen(agent) })
                .id(agent.id)
                .environmentObject(settings)
        }
    }
}
