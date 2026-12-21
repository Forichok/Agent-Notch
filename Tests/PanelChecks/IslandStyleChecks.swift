import AppKit
import SwiftUI
import NotchCore

@MainActor
func checkIslandStyles() throws {
    func expect(_ test: Bool, _ message: String) throws {
        if !test { throw NSError(domain: "IslandStyle", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }

    guard let scratch = ScratchDefaults("island-styles") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.sounds = false
    settings.theme = .pixel
    let island = AppearanceTarget.island.selection(settings)
    let app = AppearanceTarget.app.selection(settings)
    let widget = AppearanceTarget.widget.selection(settings)
    try expect(island.wrappedValue == .followApp && settings.islandTheme?.id == .pixel, "Existing users must follow their theme")
    let gallery = AppearanceTarget.gallery
    try expect(gallery.count == ThemeID.allCases.count && Set(gallery) == Set(ThemeID.allCases), "Incomplete gallery")
    try expect(Set(gallery.map(SettingsText.theme)).count == gallery.count, "Duplicate theme labels")
    widget.wrappedValue = .theme(.paper)
    island.wrappedValue = .theme(.reef)
    app.wrappedValue = .theme(.terminal)
    let saved = AppSettings(defaults: scratch.defaults)
    try expect(saved.theme == .terminal && saved.widgetTheme.id == .paper && saved.islandTheme?.id == .reef,
               "Changing the app theme relinked an independent surface")
    island.wrappedValue = .black
    try expect(settings.islandTheme == nil && AppSettings(defaults: scratch.defaults).islandStyle == .black,
               "Classic black lost on restart")
    let first = Agent(id: "1", vendor: .codex, title: "Private title", state: .working, project: String(repeating: "long", count: 15))
    var asking = Agent(id: "2", vendor: .claude, title: "Private command", state: .waiting, project: "project", ask: "private")
    asking.branch = "branch"
    let failure = Agent(id: "3", vendor: .glm, title: "Another title", state: .error, project: "project")
    let agents = [first, asking, failure]
    settings.theme = .pixel
    func finishIcon(_ icon: VendorIcon) -> Data? {
        settings.vendorIcons[.codex] = icon
        var agent = first
        agent.state = .done
        let notice = FinishNotice(agent: agent, title: "Test", line: "Done", preview: nil)
        let scene = ToastView(notice: notice, onOpen: {}).environmentObject(settings)
            .environment(\.themeSnapshot, true).environment(\.surfaceActive, false)
        return ImageRenderer(content: scene).nsImage?.tiffRepresentation
    }
    for style in [IslandStyle.black, .theme(.terminal), .theme(.reef)] {
        island.wrappedValue = style
        let a = finishIcon(.symbol("bolt.fill"))
        let b = finishIcon(.symbol("square.fill"))
        try expect(a != nil && b != nil && a != b, "Finish ignored a custom vendor icon in \(style)")
        if style != .theme(.reef) {
            let automatic = finishIcon(.auto)
            let fallback = finishIcon(.builtIn(settings.appearance.markStyle))
            try expect(automatic != nil && automatic == fallback, "Missing default mark on the dark island")
        }
    }
    settings.vendorIcons[.codex] = .auto
    settings.theme = .terminal
    island.wrappedValue = .black
    func previewIcon(_ icon: VendorIcon) -> Data? {
        settings.vendorIcons[.codex] = icon
        let scene = IslandPreview(summary: IslandSummary(agents: [first], useBranch: false)!)
            .environmentObject(settings).environment(\.themeSnapshot, true).environment(\.surfaceActive, false)
        return ImageRenderer(content: scene).nsImage?.tiffRepresentation
    }
    try expect(previewIcon(.symbol("bolt.fill")) != previewIcon(.symbol("square.fill")), "Black preview ignored explicit icon")
    settings.vendorIcons[.codex] = .auto
    let summary = IslandSummary(agents: agents, useBranch: false)!
    try expect(summary.title == "Claude" && summary.counts == [.working: 1, .waiting: 1, .error: 1], "Summary priority or privacy")
    try expect(IslandSummary(agents: agents, useBranch: true)?.title == "branch", "Explicit branch setting")
    for id in gallery {
        let theme = Theme.of(id)
        if theme.hardShadow {
            // A solid black layer sits below the button, including in its pressed and hover states.
            for fill in [InkRole.primary, .pill, .optionOn] {
                try expect(NSColor(theme.color(fill)).alphaComponent == 1, "Shadow bleeds through \(id.rawValue) button")
            }
        }
        island.wrappedValue = .theme(id)
        try expect(settings.islandTheme?.id == id && settings.theme == .terminal && settings.widgetTheme.id == .paper,
                   "Style selection leaked to other surfaces")
        for sample in [summary, IslandSummary(agents: [first], useBranch: false)!] {
            let view = IslandPreview(summary: sample).environmentObject(settings)
                .environment(\.themeSnapshot, true).environment(\.surfaceActive, false)
            let size = NSHostingView(rootView: view).fittingSize
            try expect(size == NSSize(width: 352, height: 54), "Island moved in \(id.rawValue)")
        }
    }
    island.wrappedValue = .followApp
    widget.wrappedValue = .followApp
    app.wrappedValue = .theme(.sakura)
    try expect(settings.islandTheme?.id == .sakura && settings.widgetTheme.id == .sakura, "Failed to relink")
    try expect(SettingsMatch.results(for: "челка").first?.detail == SettingsText.islandStyle, "Notch search")
    try expect(SettingsMatch.results(for: "кинцуги").first?.detail == SettingsText.theme(.kintsugi), "Theme search")
}
