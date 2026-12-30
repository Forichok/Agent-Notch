import SwiftUI
import NotchCore

struct PanelActions {
    var focusSearch: (Bool) -> Void = { _ in }
    var openSettings: (SettingsSection?) -> Void = { _ in }
    var openPrompts: () -> Void = {}
    var openDesk: (DeskPage) -> Void = { _ in }
}

struct PanelToolbar: View {
    let agents: [Agent]
    let actions: PanelActions
    @Binding var scope: PanelScope
    @Binding var searching: Bool
    @Binding var query: String
    let projects: [ProjectNode]
    let showPanorama: Bool
    @Binding var project: String?
    @Binding var history: Bool
    let unread: Bool
    let matches: Int
    let move: (Int) -> Void
    let submit: () -> Void
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool

    private var searchHint: String { Loc.t("Find a session, project or branch", "Найти сессию, проект или ветку") }

    private var historyTitle: String { Loc.t("Activity history", "История событий") }

    @ViewBuilder private var lead: some View {
        if history || project != nil {
            let back = history ? Loc.t("Back to sessions", "Вернуться к сессиям") : Loc.t("All projects", "Все проекты")
            Button {
                if history { history = false } else { project = nil; scope = .all }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.accent)
                    Text(history ? Loc.t("History", "История") : project ?? "")
                        .font(.system(size: 14, weight: .semibold, design: theme.design))
                        .truncationMode(.middle).lineLimit(1).foregroundStyle(Ink.strong)
                }
                .frame(minHeight: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(back).accessibilityLabel(back)
        } else {
            Button { actions.openDesk(.search) } label: {
                HStack(spacing: 7) {
                    NotchEmblem().frame(width: 22, height: 18).accessibilityHidden(true)
                    Text("Agent Notch").font(.system(size: 14, weight: .semibold, design: theme.design))
                        .foregroundStyle(Ink.strong).fixedSize()
                }.frame(height: 27).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(SettingsText.name("commands.key"))
            .help(SettingsText.name("commands.key") + "  " + settings.shortcuts.commands.display)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 3) {
                if searching {
                    Image(systemName: "magnifyingglass").foregroundStyle(Ink.dim)
                    TextField(searchHint, text: $query)
                        .textFieldStyle(.plain).focused($focused)
                        .font(.system(size: 13, design: theme.design))
                        .foregroundStyle(Ink.strong).tint(theme.color(.accent))
                        .onSubmit(submit)
                        .onKeyPress(.downArrow) { move(1); return .handled }
                        .onKeyPress(.upArrow) { move(-1); return .handled }
                        .onExitCommand { toggleSearch() }
                        .onAppear { DispatchQueue.main.async { focused = true } }
                        .padding(.leading, 5)
                    if matches > 0 {
                        HStack(spacing: 5) {
                            Text(String(matches)).monospacedDigit().foregroundStyle(Ink.strong)
                            Text("↑↓  ↩").foregroundStyle(Ink.secondary).accessibilityHidden(true)
                        }
                        .font(.system(size: 11, weight: .semibold)).fixedSize()
                        .help(Loc.t("Use ↑↓ to choose a session and Return to open its card.",
                                    "Выберите сессию стрелками ↑↓ и нажмите Return, чтобы открыть карточку."))
                        .padding(.trailing, 4)
                    }
                    PanelTool(icon: "xmark.circle.fill", title: Loc.t("Close search", "Закрыть поиск") + "  esc", action: toggleSearch)
                } else {
                    lead
                    Spacer(minLength: 2)
                    if !history && !agents.isEmpty { ProcessLoadToggle() }
                    KeepAwakeToggle().padding(.trailing, 4)
                    if !agents.isEmpty {
                        let label = history ? Loc.t("Show sessions", "Показать сессии") : historyTitle
                        let badge = unread && !history
                        PanelTool(icon: history ? "list.bullet" : "clock.arrow.circlepath",
                                  title: badge ? label + Loc.t(" · New events", " · Есть новые события") : label) {
                            project = nil
                            scope = .all
                            history.toggle()
                        }
                        .overlay(alignment: .topTrailing) {
                            if badge {
                                Circle().fill(Ink.accent).frame(width: 5, height: 5)
                                    .padding(2).allowsHitTesting(false)
                            }
                        }
                        PanelTool(icon: "magnifyingglass", title: searchHint, action: toggleSearch)
                    }
                    PanelTool(icon: "text.bubble", title: PromptText.menu + "  " + settings.shortcuts.vault.display, action: actions.openPrompts)
                    PanelTool(icon: "gearshape", title: SettingsText.window + "  ⌘,") { actions.openSettings(nil) }
                }
            }
            .frame(height: 27)
            if showPanorama && !history && !searching {
                let frame = RoundedRectangle(cornerRadius: theme.id == .pixel ? 0 : min(10, theme.radius), style: theme.cornerStyle)
                ProjectPanorama(projects: projects, focused: project) { name in
                    scope = .all
                    project = project == name ? nil : name
                }
                .frame(height: 86)
                .clipShape(frame)
                .overlay(frame.strokeBorder(Ink.rule, lineWidth: 0.5).allowsHitTesting(false))
            }
            if !history && !agents.isEmpty {
                HStack(spacing: 3) {
                    ForEach(PanelScope.allCases, id: \.self) { section in
                        let count = agents.lazy.filter { section.includes($0.state) }.count
                        if count > 0 || scope == section {
                            ScopeButton(section: section, count: count, selected: section == scope,
                                        hasErrors: section == .attention && agents.contains { $0.state == .error }) {
                                scope = scope == section ? .all : section
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    if !searching {
                        ViewThatFits(in: .horizontal) {
                            Button { actions.openDesk(.search) } label: {
                                Text(settings.shortcuts.commands.display)
                                    .font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(Ink.secondary)
                                    .padding(.horizontal, 6).frame(height: 22)
                                    .background(Ink.option, in: RoundedRectangle(cornerRadius: min(theme.pillRadius, 5)))
                            }
                            .fixedSize().buttonStyle(.plain).help(SettingsText.name("commands.key"))
                            Color.clear.frame(width: 0, height: 1)
                        }
                        .layoutPriority(-1)
                    }
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.rule).frame(height: 0.5).padding(.horizontal, 14) }
    }

    private func toggleSearch() {
        if searching { focused = false; query = "" }
        if !searching { history = false; project = nil }
        searching.toggle()
        actions.focusSearch(searching)
    }
}

private struct ScopeButton: View {
    let section: PanelScope
    let count: Int
    let selected: Bool
    let hasErrors: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hover = false

    private var title: String {
        switch section {
        case .all: Loc.t("All", "Все")
        case .attention: Loc.t("Needs you", "Внимание")
        case .working: Loc.t("Working", "В работе")
        case .done: Loc.t("Done", "Готово")
        }
    }
    private var signal: Ink {
        switch section {
        case .attention: hasErrors ? .error : .waiting
        case .working: .working
        case .all, .done: .secondary
        }
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if section != .all {
                    Image(systemName: section == .working ? "waveform" : section == .attention ?
                          (hasErrors ? "exclamationmark.circle.fill" : "bell.fill") : "checkmark")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(signal)
                }
                Text(title).foregroundStyle(selected || hover ? Ink.strong : Ink.secondary).lineLimit(1).minimumScaleFactor(0.86)
                Text(String(count)).monospacedDigit().foregroundStyle(section == .all ? Ink.strong : signal)
            }
            .font(.system(size: 11, weight: .medium, design: theme.design))
            .padding(.horizontal, theme.id == .pixel ? 6 : 8).frame(height: 25)
            .background {
                RoundedRectangle(cornerRadius: min(theme.pillRadius, 8), style: theme.cornerStyle)
                    .fill(selected ? theme.color(.optionOn) : hover ? theme.color(.hover) : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityLabel(title + ", " + String(count))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PanelTool: View {
    let icon: String
    let title: String
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .foregroundStyle(hover ? Ink.strong : Ink.secondary)
                .frame(width: 26, height: 26)
                .background(hover ? theme.color(.option) : .clear, in: RoundedRectangle(cornerRadius: min(6, theme.pillRadius)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(title).accessibilityLabel(title)
    }
}

/// A miniature of the cutout and signal lights on the app icon.
struct NotchEmblem: View {
    @Environment(\.theme) private var theme
    var body: some View {
        Canvas { context, size in
            let unit = size.width / 22
            context.scaleBy(x: unit, y: unit)
            let pixel = theme.id == .pixel
            let outer = Path(roundedRect: CGRect(x: 0.75, y: 1.25, width: 20.5, height: 15.5),
                             cornerRadius: pixel ? 0 : 3.5)
            context.stroke(outer, with: .color(theme.color(.secondary)), lineWidth: 1.4)
            let notch = Path(roundedRect: CGRect(x: 7, y: 1, width: 8, height: 4.5),
                             cornerRadius: pixel ? 0 : 1.5)
            context.fill(notch, with: .color(theme.color(.secondary)))
            for (index, ink) in [InkRole.working, .waiting, .error].enumerated() {
                let rect = CGRect(x: 4.5 + 5 * CGFloat(index), y: 9, width: 3.2, height: 3.2)
                context.fill(pixel ? Path(rect) : Path(ellipseIn: rect), with: .color(theme.color(ink)))
            }
        }
    }
}

struct PanelEmpty: View {
    let filtered: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 7) {
            if filtered {
                Image(systemName: "magnifyingglass").font(.system(size: 18)).foregroundStyle(Ink.dim)
            } else {
                HStack(spacing: 12) {
                    ForEach(Vendor.allCases, id: \.self) { vendor in
                        ResolvedVendorMark(vendor: vendor, state: .done, isLight: false, size: 20)
                    }
                }.padding(.bottom, 4)
            }
            Text(filtered ? Loc.t("No matching sessions", "Сессий не найдено") : Loc.t("No sessions yet", "Пока нет сессий"))
                .font(.system(size: 14, weight: .semibold, design: theme.design)).foregroundStyle(Ink.strong)
            if !filtered {
                Text(Loc.t("Start a task in Claude Code, Codex or ZCode to see it here.",
                           "Запустите задачу в Claude Code, Codex или ZCode. Она появится здесь."))
                    .font(.system(size: 12)).foregroundStyle(Ink.secondary)
                    .frame(maxWidth: 260).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
            }
            Button(filtered ? Loc.t("Show all", "Показать все") : Loc.t("Check connections", "Проверить подключения"), action: action)
                .buttonStyle(Pill(primary: false)).padding(.top, 5)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 20)
    }
}
