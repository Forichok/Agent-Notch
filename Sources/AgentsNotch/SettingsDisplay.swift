import SwiftUI
import NotchCore

/// Pause animated samples that the form keeps mounted outside its viewport.
struct SettingsPreviewActivity: ViewModifier {
    @Environment(\.surfaceActive) private var windowVisible
    @State private var inView = false

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.environment(\.surfaceActive, windowVisible && inView)
                .onScrollVisibilityChange(threshold: 0.01) { inView = $0 }
        } else {
            content
        }
    }
}

struct SettingsAppearance: View {
    @ObservedObject var settings: AppSettings
    var searchAnchor: String?
    @State private var target = AppearanceTarget.app
    @State private var rowOrder = false
    @State private var cardOrder = false
    private let rowSwitches: [RowPart] = [.model, .effort, .activity, .branch, .runningTime, .context, .cost]

    init(settings: AppSettings, searchAnchor: String? = nil) {
        self.settings = settings
        self.searchAnchor = searchAnchor
        _target = State(initialValue: searchAnchor.flatMap(AppearanceTarget.matching) ?? .app)
    }

    var body: some View {
        ScrollViewReader { reader in
            form
                .task(id: searchAnchor) {
                    guard let searchAnchor else { return }
                    if let destination = AppearanceTarget.matching(searchAnchor) {
                        target = destination
                        await Task.yield()
                        reader.scrollTo(SettingsText.theme, anchor: .top)
                    } else {
                        await Task.yield()
                        reader.scrollTo(anchor(for: searchAnchor), anchor: .top)
                    }
                }
        }
        .sheet(isPresented: $rowOrder) { SettingsOrderSheet(title: SettingsText.orderTitle, parts: $settings.rowParts) }
        .sheet(isPresented: $cardOrder) { SettingsOrderSheet(title: SettingsText.cardOrderTitle, parts: $settings.cardBlocks) }
    }

    private func anchor(for term: String) -> String {
        if term == SettingsText.markSize { return SettingsText.marks }
        if term == Loc.t("Detail level", "Подробность") { return SettingsText.presetHelp }
        if RowPart.allCases.contains(where: { SettingsText.name($0.rawValue) == term }) { return SettingsText.inRow }
        if CardTab.allCases.contains(where: { SettingsText.name($0.rawValue) == term }) { return SettingsText.card }
        return term
    }

    private var form: some View {
        Form {
            Section {
                AppearanceTargets(settings: settings, target: $target).id(SettingsText.theme)
                SettingsLivePreview(settings: settings, target: target)
                    .id(target)
                    .modifier(SettingsPreviewActivity())
                SettingsStyleBar(settings: settings, target: target)
                if target == .island {
                    Toggle(isOn: $settings.islandPreview) {
                        SettingsLabel(SettingsText.islandPreview,
                            hint: Loc.t("Click the notch or agent icons to open or close the list, even with previews off. Completion notices use the same style.",
                                        "Клик по чёлке или значкам открывает и закрывает список даже без сводки. Уведомления о завершении используют тот же стиль."))
                    }.toggleStyle(.switch)
                } else if target == .widget {
                    Toggle(isOn: $settings.widget.enabled) {
                        SettingsLabel(WidgetMenuText.title, hint: WidgetMenuText.help)
                    }.toggleStyle(.switch)
                    Picker(WidgetMenuText.size, selection: $settings.widget.size) {
                        ForEach(WidgetSize.allCases, id: \.self) { Text(WidgetMenuText.size($0)).tag($0) }
                    }.pickerStyle(.segmented)
                    Toggle(isOn: $settings.widget.showProcessLoad) {
                        SettingsLabel(WidgetMenuText.processLoad, hint: SettingsText.processLoadHint)
                    }.toggleStyle(.switch).accessibilityIdentifier("widget-process-load")
                }
                SettingsThemePicker(settings: settings, target: target)
            }
            Section {
                Toggle(isOn: $settings.showPanorama) {
                    SettingsLabel(SettingsText.panorama, hint: SettingsText.panoramaHelp)
                }.toggleStyle(.switch).id(SettingsText.panorama)
                SettingsPresetPicker(settings: settings).id(SettingsText.presetHelp)
            }
            Section(SettingsText.marks) {
                HStack(spacing: 10) {
                    ForEach([MarkStyle.dots, .logos, .logosMono], id: \.self) { style in
                        SettingsMarkCard(style: style, selected: !settings.usesThemeMarks && settings.appearance.markStyle == style) {
                            settings.appearance.markStyle = style
                            settings.themeMarks = false
                        }
                    }
                    if settings.theme != .terminal {
                        SettingsThemeMarkCard(theme: settings.currentTheme, selected: settings.usesThemeMarks) { settings.themeMarks = true }
                    }
                }.padding(.vertical, 4).modifier(SettingsPreviewActivity()).id(SettingsText.marks)
                Picker(SettingsText.markSize, selection: $settings.appearance.markSize) {
                    ForEach(MarkSize.allCases, id: \.self) { Text(SettingsText.name($0.rawValue)).tag($0) }
                }.pickerStyle(.segmented)
            }
            Section(SettingsText.vendorIcons) {
                ForEach(Vendor.allCases, id: \.self) {
                    SettingsVendorIconRow(settings: settings, vendor: $0).modifier(SettingsPreviewActivity())
                }.id(SettingsText.vendorIcons)
                Text(SettingsText.vendorIconHelp).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(rowSwitches, id: \.self) { part in
                    Toggle(isOn: Binding(get: { settings.rowPartShown(part) }, set: { settings.setRowPart(part, shown: $0) })) {
                        SettingsLabel(SettingsText.name(part.rawValue), hint: SettingsText.rowHints[part])
                    }.toggleStyle(.switch)
                }
            } header: {
                HStack {
                    Text(SettingsText.inRow).id(SettingsText.inRow)
                    Spacer()
                    Button(SettingsText.order) { rowOrder = true }.controlSize(.small)
                }
            }
            Section {
                ForEach(CardTab.allCases, id: \.self) { tab in
                    let block = CardBlock(rawValue: tab.rawValue) ?? .done
                    Toggle(SettingsText.name(tab.rawValue), isOn: Binding(get: { settings.cardBlockShown(block) },
                                                                          set: { settings.setCardBlock(block, shown: $0) }))
                        .toggleStyle(.switch)
                }
            } header: {
                HStack {
                    SettingsLabel(SettingsText.card, hint: SettingsText.cardHelp).id(SettingsText.card)
                    Spacer()
                    Button(SettingsText.order) { cardOrder = true }.controlSize(.small)
                }
            }
        }
    }
}

/// Кратко / Подробно / Всё; a fourth «Своё» segment appears only after a change by hand.
struct SettingsPresetPicker: View {
    @ObservedObject var settings: AppSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 12) {
                Text(Loc.t("Detail level", "Подробность")).fontWeight(.medium)
                Spacer()
                picker
            }
            Text(SettingsText.presetHelp).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var picker: some View {
        let current = settings.preset
        return Picker(Loc.t("Detail level", "Подробность"), selection: Binding<String>(
                get: { current?.rawValue ?? "own" },
                set: { if let preset = DisplayPreset(rawValue: $0) { settings.apply(preset) } })) {
                ForEach(DisplayPreset.allCases, id: \.self) { Text(SettingsText.name($0.rawValue)).tag($0.rawValue) }
                if current == nil { Text(SettingsText.own).tag("own") }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}

struct SettingsMarkCard: View {
    let style: MarkStyle
    let selected: Bool
    let choose: () -> Void
    var body: some View {
        Button(action: choose) {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    ForEach(Vendor.allCases, id: \.self) { StatusMark(vendor: $0, state: .working, isLight: false, style: style, size: 14) }
                }
                .frame(maxWidth: .infinity).frame(height: 30)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 6))
                .environment(\.colorScheme, .dark)
                Text(SettingsText.name(style.rawValue)).font(.system(size: 11)).multilineTextAlignment(.center)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(height: 28, alignment: .top)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1),
                                                                    lineWidth: selected ? 2.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// «Как в теме»: the marks of the chosen theme, on a black wing like the other cards.
struct SettingsThemeMarkCard: View {
    let theme: Theme
    let selected: Bool
    let choose: () -> Void
    var body: some View {
        Button(action: choose) {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    ForEach(Vendor.allCases, id: \.self) { ThemeMark(theme: theme, vendor: $0, state: .working, isLight: false, size: 14) }
                }
                .frame(maxWidth: .infinity).frame(height: 30)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 6))
                .environment(\.colorScheme, .dark)
                Text(SettingsText.themeMarks).font(.system(size: 11)).multilineTextAlignment(.center)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(height: 28, alignment: .top)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1),
                                                                    lineWidth: selected ? 2.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The real wing and list, fed a made-up scene, so every switch shows its effect at once.
struct SettingsLivePreview: View {
    @ObservedObject var settings: AppSettings
    let target: AppearanceTarget
    @StateObject private var store: Store
    @StateObject private var widget = WidgetModel()

    init(settings: AppSettings, target: AppearanceTarget) {
        self.settings = settings
        self.target = target
        _store = StateObject(wrappedValue: {
            let store = Store(settings: settings)
            // Recent start times, so «Время работы» has something to show.
            let now = Date().timeIntervalSince1970
            let agents = (Fixtures.agents("glm") ?? []).filter { $0.parentId == nil && $0.project == "wedding-app" && $0.ask == nil }
            store.useFixture(agents.enumerated().map { i, agent in
                var agent = agent
                agent.startedAt = now - Double(180 + i * 420)
                if target == .widget && agent.vendor == .claude { agent.logPath = "/preview/\(agent.id).jsonl" }
                if agent.parentId == nil { agent.branch = agent.title }
                return agent
            })
            if target == .widget, let row = store.agents.first(where: { $0.vendor == .claude }) {
                for load in [7.4, 25, 16, 105, 61, 43, 75, 58, 31, 18.5] {
                    let reading = SessionResources.example(scope: .sessionProcess, cpuPercent: load,
                                                           residentBytes: 448 << 20, processNumber: 1)
                    store.listResources.update(from: [row], visible: [row], batch: [row.id: reading])
                }
            }
            // Made-up amounts, so «Примерная цена сессии» shows its effect too.
            let costs = Dictionary(uniqueKeysWithValues: store.agents.enumerated().map { i, agent in
                (agent.id, SessionCost(tokens: 1, usd: 0.18 + Double(i) * 0.37))
            })
            store.usage.useFixture(limits: [], spend: [], contexts: [:], costs: costs, now: Date())
            return store
        }())
    }

    @ViewBuilder var body: some View {
        if target == .island {
            SettingsIslandPreview().environmentObject(settings)
        } else {
            live
        }
    }

    private var live: some View {
        VStack(spacing: 5) {
            if target == .widget {
                DesktopWidgetView(store: store, model: widget)
                    .fixedSize()
                    .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
                    .padding(.vertical, 16)
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity)
        .background(SettingsLandscape())
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .environmentObject(settings)
        .environmentObject(store.usage)
    }

    private var list: some View {
        VStack(spacing: 5) {
            WingView(layout: store.layout)
                .padding(.horizontal, 14).frame(height: 22).frame(minWidth: 148)
                .background(UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8).fill(.black))
                .environment(\.colorScheme, .dark)
            PanelView(store: store, scrolls: false)
                .fixedSize()
                .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
                .padding(.bottom, 15)
        }
    }
}

/// Layered ridgelines keep a contrasting edge behind both opaque and translucent themes.
struct SettingsLandscape: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [Color(red: 0.12, green: 0.24, blue: 0.32), Color(red: 0.40, green: 0.53, blue: 0.55),
                                  Color(red: 0.94, green: 0.73, blue: 0.52)]),
                startPoint: .zero, endPoint: CGPoint(x: w, y: h * 0.75)))
            for layer in 0..<3 {
                let i = CGFloat(layer)
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: h * (0.49 + i * 0.16)))
                ridge.addQuadCurve(to: CGPoint(x: w * 0.5, y: h * (0.77 + i * 0.13)),
                                   control: CGPoint(x: w * 0.27, y: h * (0.90 + i * 0.22)))
                ridge.addQuadCurve(to: CGPoint(x: w, y: h * (0.28 + i * 0.18)),
                                   control: CGPoint(x: w * 0.79, y: h * (0.44 + i * 0.14)))
                ridge.addLine(to: CGPoint(x: w, y: h)); ridge.addLine(to: CGPoint(x: 0, y: h)); ridge.closeSubpath()
                let colors = [Color(red: 0.29, green: 0.43, blue: 0.45), Color(red: 0.21, green: 0.35, blue: 0.39),
                              Color(red: 0.13, green: 0.25, blue: 0.29)]
                context.fill(ridge, with: .color(colors[layer]))
            }
        }
        .accessibilityHidden(true)
    }
}
