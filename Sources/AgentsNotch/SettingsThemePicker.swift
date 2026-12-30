import SwiftUI
import NotchCore

enum AppearanceTarget: CaseIterable {
    case app, island, widget

    var label: String {
        switch self {
        case .app: Loc.t("App", "Приложение")
        case .island: SettingsText.island
        case .widget: Loc.t("Widget", "Виджет")
        }
    }

    var symbol: String {
        switch self {
        case .app: "macwindow"
        case .island: "menubar.rectangle"
        case .widget: "rectangle.3.group"
        }
    }

    var styleLabel: String {
        switch self {
        case .app: SettingsText.theme
        case .island: SettingsText.islandStyle
        case .widget: WidgetMenuText.style
        }
    }

    static func matching(_ term: String) -> Self? {
        if [SettingsText.islandStyle, SettingsText.islandPreview].contains(term) { return .island }
        if [WidgetMenuText.style, WidgetMenuText.size, WidgetMenuText.title, WidgetMenuText.processLoad].contains(term) { return .widget }
        if term == SettingsText.theme || ThemeID.allCases.contains(where: { SettingsText.theme($0) == term }) { return .app }
        return nil
    }

    @MainActor func selection(_ settings: AppSettings) -> Binding<IslandStyle> {
        Binding {
            switch self {
            case .app: .theme(settings.theme)
            case .island: settings.islandStyle
            case .widget: settings.widget.style.map(IslandStyle.theme) ?? .followApp
            }
        } set: { choice in
            switch self {
            case .app:
                if case .theme(let id) = choice { settings.theme = id }
            case .island: settings.islandStyle = choice
            case .widget:
                if case .theme(let id) = choice { settings.widget.style = id }
                else if choice == .followApp { settings.widget.style = nil }
            }
        }
    }

    static let gallery: [ThemeID] = ThemeID.allCases.filter { IllustratedMotif($0) != nil }
        + ThemeID.allCases.filter { IllustratedMotif($0) == nil }
}

/// Show which surfaces are linked before a theme is applied.
struct AppearanceTargets: View {
    @ObservedObject var settings: AppSettings
    @Binding var target: AppearanceTarget

    var body: some View {
        HStack(spacing: 8) {
            ForEach(AppearanceTarget.allCases, id: \.self) { item in
                let selected = item == target
                Button { target = item } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 24)
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.label).font(.system(size: 12, weight: .semibold))
                            Text(styleName(item)).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .lineLimit(1).minimumScaleFactor(0.82)
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .background(selected ? Color.accentColor.opacity(0.085) : Color(nsColor: .controlBackgroundColor),
                                in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 1.5 : 0.6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label).accessibilityValue(styleName(item))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func styleName(_ item: AppearanceTarget) -> String {
        switch item.selection(settings).wrappedValue {
        case .followApp: SettingsText.followApp
        case .black: SettingsText.blackIsland
        case .theme(let id): SettingsText.theme(id)
        }
    }
}

/// The arrows cycle through the prints without scrolling the preview out of view.
struct SettingsStyleBar: View {
    @ObservedObject var settings: AppSettings
    let target: AppearanceTarget

    var body: some View {
        HStack(spacing: 8) {
            Text(target.styleLabel).fontWeight(.medium)
            Spacer()
            step(-1)
            Picker(target.styleLabel, selection: target.selection(settings)) {
                if target != .app {
                    Text(SettingsText.followApp).tag(IslandStyle.followApp)
                    if target == .island { Text(SettingsText.blackIsland).tag(IslandStyle.black) }
                    Divider()
                }
                ForEach(AppearanceTarget.gallery, id: \.self) { Text(SettingsText.theme($0)).tag(IslandStyle.theme($0)) }
            }
            .labelsHidden().pickerStyle(.menu).frame(width: 188)
            step(1)
        }
    }

    private func step(_ delta: Int) -> some View {
        let title = delta < 0 ? Loc.t("Previous theme", "Предыдущая тема") : Loc.t("Next theme", "Следующая тема")
        return Button {
            let choices = AppearanceTarget.gallery
            let selection = target.selection(settings)
            let current = selection.wrappedValue.resolved(following: settings.theme)
            let index = current.flatMap { choices.firstIndex(of: $0) } ?? (delta > 0 ? -1 : 0)
            selection.wrappedValue = .theme(choices[(index + delta + choices.count) % choices.count])
        } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .semibold)).frame(width: 17, height: 18)
        }
        .buttonStyle(.bordered).controlSize(.small).accessibilityLabel(title).help(title)
    }
}

struct SettingsThemePicker: View {
    @ObservedObject var settings: AppSettings
    let target: AppearanceTarget

    var body: some View {
        let selection = target.selection(settings)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 10)], spacing: 12) {
            ForEach(AppearanceTarget.gallery, id: \.self) { id in
                ThemeSwatch(theme: .of(id), selected: selection.wrappedValue == .theme(id)) {
                    selection.wrappedValue = .theme(id)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct ThemeSwatch: View {
    let theme: Theme
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 6) {
                ZStack {
                    if IllustratedMotif(theme.id) != nil {
                        Color.clear.themeSurface(theme, radius: 9, artwork: .gallery)
                    } else {
                        SettingsLandscape()
                        mini.padding(8)
                    }
                }
                .frame(height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 2 : 0.5))
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 14, weight: .bold))
                            .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor)
                            .background(.white, in: Circle()).padding(4)
                    }
                }
                Text(SettingsText.theme(theme.id)).font(.system(size: 11, weight: selected ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.82)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(SettingsText.theme(theme.id))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// A panel in miniature: a header line, an amber request with its button, two rows.
    private var mini: some View {
        VStack(alignment: .leading, spacing: 4) {
            line(Ink.secondary, 0.5)
            HStack(spacing: 3) {
                Circle().fill(Ink.waiting).frame(width: 4, height: 4)
                line(Ink.text, 0.45)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: min(theme.pillRadius, 3)).fill(Ink.primary).frame(width: 14, height: 5)
            }
            .padding(.vertical, 2).padding(.horizontal, 3)
            .background(RoundedRectangle(cornerRadius: theme.rowInset > 0 ? 3 : 0).fill(Ink.waitingBg))
            HStack(spacing: 3) { Circle().fill(Ink.working).frame(width: 4, height: 4); line(Ink.text, 0.6) }.padding(.horizontal, 3)
            HStack(spacing: 3) { Circle().fill(Ink.working).frame(width: 4, height: 4); line(Ink.dim, 0.4) }.padding(.horizontal, 3)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .themeSurface(theme, radius: min(theme.radius, 12) * 0.6)
        .themed(theme)
        .environment(\.themeSnapshot, true)
    }

    private func line(_ ink: Ink, _ fraction: CGFloat) -> some View {
        GeometryReader { g in Capsule().fill(ink).frame(width: g.size.width * fraction, height: 3) }.frame(height: 3)
    }
}

/// A calm desktop picture, the same in every preview, so themes compare on equal ground.
struct ThemeWallpaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.2, green: 0.36, blue: 0.62), Color(red: 0.52, green: 0.32, blue: 0.6), Color(red: 0.95, green: 0.55, blue: 0.42)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(red: 0.4, green: 0.85, blue: 0.9).opacity(0.55), .clear], center: UnitPoint(x: 0.85, y: 0.15), startRadius: 0, endRadius: 220)
        }
    }
}
