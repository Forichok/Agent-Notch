import AppKit
import SwiftUI
import NotchCore

/// Exercise the actual SwiftUI field editor in a nonactivating panel. No hooks or global input.
@MainActor
private func checkPanel() async throws {
    guard let scratch = ScratchDefaults("panel-checks") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.sounds = false
    settings.theme = .pixel
    let store = Store(settings: settings)
    var agents = Fixtures.agents("projects")!
    func refresh() {
        store.useFixture(agents)
        store.activity.update(store.projects, settings: settings)
    }
    refresh()
    let panel = KeyPanel(contentRect: NSRect(x: 20, y: 30, width: 412, height: 600),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.alphaValue = 0.02
    panel.hidesOnDeactivate = false
    var height: CGFloat = 0
    let actions = PanelActions(focusSearch: { [weak panel] active in
        panel?.wantsKey = active
        if active { panel?.makeKey() }
    })
    let view = NSHostingView(rootView: PanelView(store: store, actions: actions, onHeight: { height = $0 })
        .environmentObject(settings).environmentObject(store.usage))
    view.sizingOptions = []
    panel.contentView = view
    panel.orderFrontRegardless()
    defer { panel.orderOut(nil) }

    func waitFor(_ label: String, _ test: () -> Bool) async throws {
        for _ in 0..<80 {
            if test() { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw NSError(domain: "PanelChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
    }
    func click(x: CGFloat, y: CGFloat) async throws {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: panel.frame.height - y), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                               context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let down = event(.leftMouseDown)
        NSApp.postEvent(event(.leftMouseUp), atStart: true)
        panel.sendEvent(down)
        if let up = NSApp.nextEvent(matching: .leftMouseUp, until: Date().addingTimeInterval(0.1),
                                    inMode: .default, dequeue: true) { panel.sendEvent(up) }
        try await Task.sleep(for: .milliseconds(150))
    }
    func key(_ character: String, _ code: UInt16) async throws {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                    context: nil, characters: character, charactersIgnoringModifiers: character,
                                    isARepeat: false, keyCode: code)!
        panel.sendEvent(event)
        try await Task.sleep(for: .milliseconds(90))
    }

    try await waitFor("Panel did not render") { height > 300 }
    let original = height
    try await click(x: 80, y: 104)
    try await waitFor("House did not filter the project") { height < original - 30 }
    try await click(x: 24, y: 23)
    try await waitFor("Back did not restore all projects") { abs(height - original) < 1 }
    agents[6].state = .working
    refresh()
    try await waitFor("No activity badge") { store.activity.history.hasUnread }
    try await click(x: 297, y: 23)
    try await waitFor("History did not clear the badge") { !store.activity.history.hasUnread }
    try await click(x: 156, y: 100)
    try await waitFor("Wrong card from history") { store.selected == agents[6].id }
    store.selected = nil
    try await click(x: 24, y: 23)
    try await click(x: 326, y: 25)
    try await waitFor("Search did not focus") { panel.firstResponder is NSTextView }
    let matches = PanelListing(projects: settings.listSections(store.projects), scope: .all, query: "", pinned: []).matches
    try await key("\u{F701}", 125)
    try await key("\r", 36)
    try await waitFor("Return used the old highlight after Down") { store.selected == matches[1].id }
    try await key("\u{F700}", 126)
    try await key("\u{F700}", 126)
    try await key("\r", 36)
    try await waitFor("Up did not wrap to the last result") { store.selected == matches.last?.id }
    try await key("\u{1B}", 53)
    try await waitFor("Escape left search active") { !panel.wantsKey }
    settings.showPanorama = false
    let reloaded = AppSettings(defaults: scratch.defaults)
    try await waitFor("Harbor preference lost") { !reloaded.showPanorama }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    do {
        try await checkPanel()
        print("OK panel project focus, history, keyboard selection and preference persistence")
        exit(0)
    } catch {
        fputs("FAIL \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}
app.run()
