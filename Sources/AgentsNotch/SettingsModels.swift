import Foundation
import NotchCore

// Raw values are stable storage identifiers; labels live in SettingsText.
enum WingContent: String, Codable, CaseIterable { case marks, counts, projects }
enum DisplayGrouping: String, Codable, CaseIterable { case project, vendor }
enum TitleSource: String, Codable, CaseIterable { case session, firstPrompt, branch }
typealias RowSort = SessionSort
typealias SubagentTree = SessionTreeMode
typealias LimitWindow = LimitPeriod
enum ShortcutAction: String, CaseIterable { case allow, deny, list, vault, commands }

/// The camera and desktop can follow the app or keep different styles.
/// Pure black is the original camera cutout, distinct from the Terminal palette.
enum IslandStyle: Codable, Hashable {
    case followApp, black, theme(ThemeID)

    func resolved(following app: ThemeID) -> ThemeID? {
        switch self {
        case .followApp: app
        case .black: nil
        case .theme(let id): id
        }
    }
}

/// Defaults are the «Подробно» preset; marks default to app logos with a status dot.
struct AppearancePrefs: Codable, Equatable {
    var markStyle: MarkStyle = .logos
    var markSize: MarkSize = .medium
    var showModel = true
    var showActivity = true
    var showContext = true
    var limitChips: LimitChipMode = DisplayPreset.detailed.limitChips
    var finishedMinutes = DisplayPreset.detailed.finishedMinutes
}

struct WingPrefs: Codable, Equatable {
    var content: WingContent = .marks
    var maxMarks = 6
    var grouping: DisplayGrouping = .project
    var separateSubagents = true
}

struct RowPrefs: Codable, Equatable {
    var parts = RowPart.allCases.map { DisplayPart($0, enabled: DisplayPreset.detailed.rowParts.contains($0)) }
    var titleSource: TitleSource = .session
    var sort: RowSort = .attention
    var groupByProject = true
    var showFinished = true
    var subagentTree: SubagentTree = DisplayPreset.detailed.subagentTree
}

struct CardPrefs: Codable, Equatable {
    var blocks = CardBlock.allCases.map { DisplayPart($0, enabled: DisplayPreset.detailed.cardBlocks.contains($0)) }
}

struct LimitsPrefs: Codable, Equatable {
    var claude = true
    var codex = true
    var windows: [LimitWindow] = DisplayPreset.detailed.limitWindows
    var warningPercent = 80
}

struct BehaviorPrefs: Codable, Equatable {
    var openOnRequest = true
    var soundName = "Glass"
    var hiddenProjects: [String] = []
    var claude = true
    var codex = true
    var glm = true

    init() {}
    /// Settings saved before GLM was known have no `glm` key: everything else keeps its value, and GLM agents are shown.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        openOnRequest = try c.decodeIfPresent(Bool.self, forKey: .openOnRequest) ?? true
        soundName = try c.decodeIfPresent(String.self, forKey: .soundName) ?? "Glass"
        hiddenProjects = try c.decodeIfPresent([String].self, forKey: .hiddenProjects) ?? []
        claude = try c.decodeIfPresent(Bool.self, forKey: .claude) ?? true
        codex = try c.decodeIfPresent(Bool.self, forKey: .codex) ?? true
        glm = try c.decodeIfPresent(Bool.self, forKey: .glm) ?? true
    }
}

struct ShortcutPrefs: Codable, Equatable {
    var allow: NotchCore.KeyboardShortcut = .allow
    var deny: NotchCore.KeyboardShortcut = .deny
    var list: NotchCore.KeyboardShortcut = .list
    var vault: NotchCore.KeyboardShortcut = .vault
    var commands = NotchCore.KeyboardShortcut(keyCode: 40, modifiers: [.control, .option])

    init() {}
    /// Settings saved before the prompt vault have no `vault` key: keep the other three and add the default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        allow = try c.decode(NotchCore.KeyboardShortcut.self, forKey: .allow)
        deny = try c.decode(NotchCore.KeyboardShortcut.self, forKey: .deny)
        list = try c.decode(NotchCore.KeyboardShortcut.self, forKey: .list)
        vault = try c.decodeIfPresent(NotchCore.KeyboardShortcut.self, forKey: .vault) ?? .vault
        if let configured = try c.decodeIfPresent(NotchCore.KeyboardShortcut.self, forKey: .commands) {
            commands = configured
        } else {
            // An existing custom binding always wins over a newly introduced default.
            let others = [allow, deny, list, vault]
            for key: UInt32 in [40, 2, 4, 38, 3] {
                let candidate = NotchCore.KeyboardShortcut(keyCode: key, modifiers: [.control, .option])
                if !others.contains(candidate) { commands = candidate; break }
            }
        }
    }

    subscript(_ action: ShortcutAction) -> NotchCore.KeyboardShortcut {
        get { switch action { case .allow: allow; case .deny: deny; case .list: list; case .vault: vault; case .commands: commands } }
        set { switch action { case .allow: allow = newValue; case .deny: deny = newValue; case .list: list = newValue; case .vault: vault = newValue; case .commands: commands = newValue } }
    }
    var isValid: Bool {
        let values = ShortcutAction.allCases.map { self[$0] }
        return values.allSatisfy(\.isValid) && values.indices.allSatisfy { i in values[(i + 1)...].allSatisfy { $0 != values[i] } }
    }
}

struct PromptPrefs: Codable, Equatable {
    /// Put back what was on the clipboard once the prompt is pasted.
    var restoreClipboard = true
}

struct GeneralPrefs: Codable, Equatable {
    var openAtLogin = false
}

enum WidgetSize: String, Codable, CaseIterable {
    case small, medium, large
}

/// The desktop widget: off until switched on in «Внешний вид».
struct WidgetPrefs: Codable, Equatable {
    var enabled = false
    var size: WidgetSize = .medium
    /// nil follows the app's theme; a theme here dresses only the widget.
    var style: ThemeID?
    var showProcessLoad = false
}

extension WidgetPrefs {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decode(Bool.self, forKey: .enabled)
        size = try values.decode(WidgetSize.self, forKey: .size)
        style = try values.decodeIfPresent(ThemeID.self, forKey: .style)
        showProcessLoad = try values.decodeIfPresent(Bool.self, forKey: .showProcessLoad) ?? false
    }
}

/// Where the widget was left: the display and the top-left corner, relative to that display's visible frame.
/// Kept apart from «widget» so dragging it makes no settings sound.
struct WidgetPlace: Codable, Equatable {
    var display: UInt32
    var x: Double
    var y: Double
}
