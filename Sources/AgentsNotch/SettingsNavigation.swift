import SwiftUI
import NotchCore

private enum SettingsGroup: CaseIterable {
    case notch, workspace, system

    var title: String {
        switch self {
        case .notch: Loc.t("Notch", "Чёлка")
        case .workspace: Loc.t("Workspace", "Рабочее пространство")
        case .system: Loc.t("System", "Система")
        }
    }

    var sections: [SettingsSection] {
        switch self {
        case .notch: [.appearance, .list, .sounds]
        case .workspace: [.requests, .limits, .vault, .house]
        case .system: [.connection, .general]
        }
    }
}

struct SettingsMatch: Identifiable {
    let section: SettingsSection
    let detail: String
    let rank: Int
    var id: SettingsSection { section }

    static func results(for query: String) -> [Self] {
        SettingsSection.allCases.compactMap { $0.match(query) }
            .sorted { $0.rank < $1.rank }
    }
}

extension SettingsSection {
    var summary: String {
        switch self {
        case .appearance: Loc.t("Themes for the app, notch and widget", "Темы приложения, чёлки и виджета")
        case .list: Loc.t("Session order, projects and subagents", "Порядок сессий, проекты и субагенты")
        case .requests: Loc.t("Permissions and keyboard shortcuts", "Разрешения и сочетания клавиш")
        case .sounds: Loc.t("Event sounds, volume and your audio files", "Звуки событий, громкость и свои аудиофайлы")
        case .limits: Loc.t("Usage windows and low-limit warnings", "Периоды учёта и предупреждения об остатке")
        case .vault: Loc.t("Saved prompts, usage history and installed skills", "Сохранённые промпты, статистика и установленные скиллы")
        case .house: Loc.t("Project rooms, wallpaper and screen saver", "Комнаты проектов, обои и заставка")
        case .connection: Loc.t("Agent connections, window access and hidden projects", "Подключение агентов, доступ к окнам и скрытые проекты")
        case .general: Loc.t("Startup, sleep, updates and app information", "Автозапуск, режим сна, обновления и сведения о приложении")
        }
    }

    // Use the control labels as search terms, so results use the same wording as the form.
    var searchTerms: [String] {
        switch self {
        case .appearance:
            [SettingsText.theme, SettingsText.panorama, SettingsText.islandStyle, SettingsText.islandPreview, SettingsText.marks, SettingsText.vendorIcons, SettingsText.card, SettingsText.inRow,
             WidgetMenuText.title, WidgetMenuText.style, WidgetMenuText.size, WidgetMenuText.processLoad,
             SettingsText.markSize, Loc.t("Detail level", "Подробность"), SettingsText.presetHelp] + ThemeID.allCases.map(SettingsText.theme)
                + RowPart.allCases.map { SettingsText.name($0.rawValue) }
                + CardTab.allCases.map { SettingsText.name($0.rawValue) }
        case .list:
            [SettingsText.sorting, SettingsText.groupProjects, SettingsText.tree, SettingsText.titleSource,
             SettingsText.processLoad, Loc.t("Processor and memory", "Загрузка процессора и оперативная память"), "RAM", "CPU",
             SettingsText.showFinished, SettingsText.finished, SettingsText.wing, SettingsText.wingContent, SettingsText.maxMarks,
             SettingsText.grouping, SettingsText.separate, SettingsText.vendors, SettingsText.claude, SettingsText.codex, SettingsText.glm]
        case .requests:
            [SettingsText.keys, SettingsText.workAlerts, SettingsText.name("commands.key"), SettingsText.answer, SettingsText.openRequest, Loc.t("Hotkeys", "Хоткеи"),
             SettingsText.name("allow"), SettingsText.name("deny"), SettingsText.name("list.key"), SettingsText.name("vault.key")]
        case .sounds:
            [Loc.t("Sound library", "Библиотека звуков"), Loc.t("My sounds", "Свои звуки"), Loc.t("Volume", "Громкость"), Loc.t("Import audio", "Импорт звуков"),
             Loc.t("Sound set", "Набор звуков"), Loc.t("Add files", "Добавить файлы")]
                + SoundEvent.allCases.map(SoundText.label)
        case .limits:
            [SettingsText.chips, SettingsText.warning, SettingsText.windows, SettingsText.claude, SettingsText.codex]
                + LimitWindow.allCases.map { SettingsText.name($0.rawValue) }
        case .vault:
            [PromptText.library, PromptText.stats, SkillText.tab, PromptText.restore, PromptText.clipboard]
        case .house:
            [HouseText.rooms, HouseText.saver, HouseText.layoutTitle, HouseText.frameRateTitle, HouseText.screensTitle,
             HouseText.pinchZoom, Loc.t("Wallpaper", "Обои")]
        case .connection:
            [SettingsText.claudeCode, SettingsText.codex, SettingsText.zcode, SettingsText.glm, SettingsText.hidden,
             SettingsText.windowsAccess, Loc.t("Accessibility", "Универсальный доступ"), Loc.t("Hooks", "Хуки"),
             Loc.t("iPhone and iPad widgets", "Виджеты iPhone и iPad"), "Orca", "QR"]
        case .general:
            [SettingsText.login, Loc.t("Keep awake", "Без сна"), UpdateText.title, SettingsText.resetAll,
             SettingsText.about, SettingsText.version, KeepAwakeText.passwordless, Loc.t("Sleep", "Сон"), "GitHub"]
        }
    }

    /// A subtitle that tells someone why this section matched their search.
    fileprivate func match(_ query: String) -> SettingsMatch? {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        func matches(_ text: String) -> Bool {
            words.allSatisfy { text.localizedStandardContains(String($0)) }
        }
        func hit(_ detail: String, _ rank: Int) -> SettingsMatch {
            SettingsMatch(section: self, detail: detail, rank: rank)
        }

        let terms = searchTerms
        if title.localizedCaseInsensitiveCompare(query) == .orderedSame { return hit(summary, 0) }
        if matches(title) { return hit(terms.first(where: matches) ?? summary, 1) }
        if let exact = terms.first(where: { $0.localizedCaseInsensitiveCompare(query) == .orderedSame }) { return hit(exact, 2) }
        if self == .appearance, matches(WidgetMenuText.processLoad + " RAM " + WidgetMenuText.title
            + Loc.t(" processor memory", " процессор оперативная память")), !matches(WidgetMenuText.title) {
            return hit(WidgetMenuText.processLoad, 3)
        }
        if self == .appearance, matches(SettingsText.islandStyle + " " + SettingsText.islandPreview + " "
                + SettingsText.blackIsland + " " + Loc.t("notch island theme hover", "чёлка челка челки островок тема наведение")) {
            return hit(SettingsText.islandStyle, 3)
        }
        if self == .appearance, !matches(SettingsText.theme), let theme = ThemeID.allCases.first(where: {
            matches(SettingsText.theme + " " + SettingsText.theme($0) + " " + $0.rawValue)
        }) { return hit(SettingsText.theme(theme), 3) }
        if let term = terms.first(where: { matches(title + " " + $0) }) { return hit(term, 3) }
        return matches(title + " " + summary) ? hit(summary, 4) : nil
    }

}

struct SettingsSidebar: View {
    let selection: SettingsSection
    @Binding var query: String
    var choose: (SettingsSection, String?) -> Void
    @FocusState private var searchFocused: Bool
    @State private var hovered: SettingsSection?
    @State private var keyboardResult: SettingsSection?
    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                NotchEmblem().frame(width: 24, height: 20)
                    .frame(width: 34, height: 34)
                    .background(Color(red: 0.115, green: 0.12, blue: 0.15), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Agent Notch").font(.system(size: 15, weight: .semibold))
                    Text(SettingsText.title).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 17).padding(.bottom, 15)
            searchField.padding(.horizontal, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if searching {
                        let results = SettingsMatch.results(for: query)
                        groupTitle(Loc.t("Search results", "Результаты поиска"))
                        if results.isEmpty {
                            Text(Loc.t("No matching settings", "Настройки не найдены"))
                                .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 8)
                        }
                        ForEach(results) { result in
                            row(result.section, match: result.detail, active: result.section == (keyboardResult ?? results.first?.section))
                        }
                    } else {
                        ForEach(SettingsGroup.allCases, id: \.self) { group in
                            groupTitle(group.title)
                            ForEach(group.sections) { section in row(section, active: selection == section) }
                        }
                    }
                }.padding(.horizontal, 10).padding(.bottom, 14)
            }
        }
        .padding(.top, 36).frame(width: 214)
        .background(Color.primary.opacity(0.038))
        .background {
            Button("") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true)
        }
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(Loc.t("Find a setting", "Поиск настроек"), text: $query)
                .textFieldStyle(.plain).focused($searchFocused)
                .onSubmit {
                    let results = SettingsMatch.results(for: query)
                    guard let result = results.first(where: { $0.section == keyboardResult }) ?? results.first else { return }
                    select(result.section, match: result.detail)
                }
                .onKeyPress(.downArrow) { moveResult(by: 1) }
                .onKeyPress(.upArrow) { moveResult(by: -1) }
                .onChange(of: query) { _, _ in keyboardResult = nil }
                .onExitCommand { query = ""; searchFocused = false }
            if query.isEmpty {
                Text("⌘F").font(.system(size: 10)).foregroundStyle(.secondary).accessibilityHidden(true)
            } else {
                Button { query = ""; searchFocused = true } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel(Loc.t("Clear search", "Очистить поиск"))
            }
        }
        .font(.system(size: 12)).padding(.horizontal, 8).frame(height: 29)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.8), in: RoundedRectangle(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7).strokeBorder(searchFocused ? Color.accentColor : Color.primary.opacity(0.13),
                                                          lineWidth: searchFocused ? 1.5 : 1).allowsHitTesting(false)
        }
    }

    private func groupTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 8).padding(.top, 16).padding(.bottom, 5)
            .accessibilityAddTraits(.isHeader)
    }

    private func moveResult(by offset: Int) -> KeyPress.Result {
        let results = SettingsMatch.results(for: query)
        guard !results.isEmpty else { return .ignored }
        let index = results.firstIndex(where: { $0.section == keyboardResult }) ?? 0
        keyboardResult = results[min(max(index + offset, 0), results.count - 1)].section
        return .handled
    }

    private func row(_ section: SettingsSection, match: String? = nil, active: Bool) -> some View {
        Button { select(section, match: match) } label: {
            HStack(spacing: 9) {
                Image(systemName: section.icon).font(.system(size: 13, weight: .medium))
                    .frame(width: 19).foregroundStyle(active ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title).font(.system(size: 12.5, weight: active ? .semibold : .regular)).lineLimit(2)
                    if let match {
                        Text(match).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, match == nil ? 6 : 7)
            .frame(minHeight: 29)
            .background(active ? Color.accentColor.opacity(0.14) :
                            hovered == section ? Color.primary.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over in
            if over { hovered = section } else if hovered == section { hovered = nil }
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func select(_ section: SettingsSection, match: String?) {
        choose(section, match)
        query = ""
        searchFocused = false
    }
}
