import AppKit
import SwiftUI
import NotchCore

@MainActor
private func checkSettingsClose() throws {
    let panel = SettingsHostWindow(contentRect: NSRect(x: 12, y: 12, width: 120, height: 48),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.alphaValue = 0.02
    panel.ignoresMouseEvents = true
    panel.orderBack(nil)
    defer { panel.orderOut(nil) }
    func key(_ modifiers: NSEvent.ModifierFlags, _ letter: String = "w", code: UInt16 = 13, unmodified: String? = nil) -> Bool {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
            characters: letter, charactersIgnoringModifiers: unmodified ?? letter, isARepeat: false, keyCode: code) else { return false }
        return panel.performKeyEquivalent(with: event)
    }
    guard !key([]), !key([.command, .shift]), !key(.command, "z"), panel.isVisible,
          key(.command, "w", code: 6), !panel.isVisible else {
        throw NSError(domain: "PanelChecks", code: 3,
                      userInfo: [NSLocalizedDescriptionKey: "Command-W follows the keyboard layout, including AZERTY"])
    }
    panel.orderBack(nil)
    guard key(.command, "w", unmodified: "ц"), !panel.isVisible else {
        throw NSError(domain: "PanelChecks", code: 4,
                      userInfo: [NSLocalizedDescriptionKey: "Command-W must close Settings with Cyrillic input"])
    }
}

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
    var searchActive = false
    let actions = PanelActions(focusSearch: { active in searchActive = active })
    let view = NSHostingView(rootView: PanelView(store: store, actions: actions, onHeight: { height = $0 })
        .environmentObject(settings).environmentObject(store.usage))
    view.sizingOptions = []
    panel.contentView = view
    panel.ignoresMouseEvents = true
    panel.orderBack(nil)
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
    try await waitFor("Search did not focus") { searchActive && panel.firstResponder is NSTextView }
    let matches = PanelListing(projects: settings.listSections(store.projects), scope: .all, query: "", pinned: []).matches
    try await key("\u{F701}", 125)
    try await key("\r", 36)
    try await waitFor("Return used the old highlight after Down") { store.selected == matches[1].id }
    try await key("\u{F700}", 126)
    try await key("\u{F700}", 126)
    try await key("\r", 36)
    try await waitFor("Up did not wrap to the last result") { store.selected == matches.last?.id }
    try await key("\u{1B}", 53)
    try await waitFor("Escape left search active") { !searchActive }
    settings.showPanorama = false
    let reloaded = AppSettings(defaults: scratch.defaults)
    try await waitFor("Harbor preference lost") { !reloaded.showPanorama }
    panel.orderOut(nil)
    try checkRunner()
    let desk = store.desk
    desk.start(store)
    let now = Date()
    let baseline = Calendar.current.startOfDay(for: now)
    let start = max(baseline, now - 60)
    agents = Fixtures.agents("projects")!
    agents[0].lastAt = now.timeIntervalSince1970
    settings.rows.showFinished = true
    refresh()
    desk.sync(store.deskProjects, settings: settings, now: start)
    for i in 0...2 { agents[i].state = .done }
    refresh()
    desk.sync(store.deskProjects, settings: settings, now: now)
    func results(_ query: String) -> [DeskItem] {
        let limits = [VendorLimits(vendor: .codex, windows: [], updatedAt: now)]
        return DeskItem.results(DeskQuery(query), projects: store.deskProjects, settings: settings, desk: desk, limits: limits).items
    }
    try await waitFor("Unexpected title in hover preview") {
        IslandSummary(agents: agents, useBranch: false)?.title == "Codex"
    }
    let reel = HarborReel(day: desk.day, now: now)
    try await waitFor("Last completion has no burst") { reel.bursts.contains { !$0.isEmpty } }
    try await waitFor("Today search lost a result") { results("готово сегодня").first?.id == "s/fx-1" }
    try await waitFor("Russian request filter") { results("ждут меня").map(\.id) == ["s/fx-4"] }
    try await waitFor("Error search with project") { results("ошибки hexhaven").first?.id == "s/fx-7" }
    try await waitFor("New agent search") { results("новый агент").first?.id == "new" }
    func currentSummary() -> String? { desk.day.archive["fx-1"].flatMap { desk.summary(for: $0) } }
    try await waitFor("Summary did not arrive") { currentSummary() != nil }
    let prior = currentSummary()
    settings.limits.warningPercent = 76
    desk.sync(store.deskProjects, settings: settings)
    guard currentSummary() == prior else {
        throw NSError(domain: "PanelChecks", code: 3, userInfo: [NSLocalizedDescriptionKey: "Threshold erased results"])
    }
    settings.limits.codex = false
    try await waitFor("Disabled limits are searchable") { results("лимиты").allSatisfy { $0.id != "limits/codex" } }
    agents.removeAll { $0.id == "fx-1" }
    refresh()
    desk.sync(store.deskProjects, settings: settings)
    try await waitFor("Expired result lost its card") { desk.archivedResult("fx-1", settings: settings) != nil }
    desk.markRead()
    try await waitFor("Read recap still has changes") { desk.changes.isEmpty }
    settings.rows.showFinished = false
    desk.sync(store.deskProjects, settings: settings)
    agents[agents.count - 1].state = .working
    refresh()
    desk.sync(store.deskProjects, settings: settings)
    let hidden = store.projects
    settings.behavior.hiddenProjects = ["hexhaven"]
    desk.sync(hidden, settings: settings)
    try await waitFor("Hidden delivery row entered archive") { desk.day.archive["fx-7"] == nil }
    desk.sync([], settings: settings)
    try await waitFor("Stale unread badge") { desk.changes.isEmpty }

    settings.behavior.hiddenProjects = []
    desk.used("day")
    desk.save("signals")
    try await waitFor("Pin and recent ranking") { results("").prefix(2).map(\.id) == ["signals", "day"] }
    let saved = AppSettings(defaults: scratch.defaults)
    try await waitFor("Favorite lost on restart") { saved.deskFavorites == ["signals"] }
    desk.save("signals")
    let state = DeskState()
    var choice: DeskItem.Route?
    let host = NSHostingView(rootView: DeskView(store: store, model: state, choose: { choice = $0 }, close: {})
        .environmentObject(settings))
    host.sizingOptions = []
    panel.setContentSize(NSSize(width: 620, height: 564))
    panel.contentView = host
    panel.orderBack(nil)
    try await waitFor("Command search did not focus") { panel.firstResponder is NSTextView }
    guard let editor = panel.firstResponder as? NSTextView else {
        throw NSError(domain: "PanelChecks", code: 4, userInfo: [NSLocalizedDescriptionKey: "Missing field editor"])
    }
    func editKey(_ key: UInt16, _ character: String, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                     context: nil, characters: character, charactersIgnoringModifiers: character,
                                     isARepeat: false, keyCode: key)!
        if flags.contains(.command) {
            panel.wantsKey = true
            defer { panel.wantsKey = false }
            if panel.performKeyEquivalent(with: event) { return }
        }
        panel.sendEvent(event)
    }
    for (code, letter) in zip([37, 0, 2, 16, 3, 34, 1, 4] as [UInt16], "ladyfish") {
        editKey(code, String(letter))
    }
    try await waitFor("Keyboard typing dropped characters") { state.query == "ladyfish" }
    editKey(0, "ф", .command)
    try await waitFor("Select all missed the focused field") { editor.selectedRange() == NSRange(location: 0, length: 8) }
    editKey(51, "\u{7f}")
    try await waitFor("Delete did not update search") { state.query.isEmpty }
    try await key("\u{F701}", 125)
    try await key("\r", 36)
    try await waitFor("Wrong command after ↓ Return") { if case .launch = choice { return true }; return false }
    try await click(x: 172, y: 27)
    try await waitFor("Recap tab did not open") { state.page == .recap }
    try await click(x: 385, y: 27)
    try await waitFor("Replay tab did not open") { state.page == .day }
    // A key-down delivered to our own windows can bypass the system-wide Carbon handler.
    var toggles = 0
    var unexpected = 0
    let keys = HotKeys(settings: settings, allow: { unexpected += 1 }, deny: { unexpected += 1 },
                       list: {}, vault: {}, commands: { toggles += 1 })
    defer { withExtendedLifetime(keys) {} }
    func pressK(_ flags: NSEvent.ModifierFlags = [.control, .option], repeated: Bool = false) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                     context: nil, characters: "k", charactersIgnoringModifiers: "k",
                                     isARepeat: repeated, keyCode: 40)!
        NSApp.sendEvent(event)
    }
    pressK()
    try await waitFor("Commands shortcut missed a local key-down") { toggles == 1 }
    pressK(repeated: true)
    pressK([.control, .option, .shift])
    settings.isRecordingShortcut = true
    pressK()
    settings.isRecordingShortcut = false
    var keysChanged = settings.shortcuts
    keysChanged.commands = NotchCore.KeyboardShortcut(keyCode: 40, modifiers: [.control, .option, .shift])
    settings.shortcuts = keysChanged
    pressK()
    pressK([.control, .option, .shift])
    try await waitFor("Local search ignored recording, repeat or remapping") { toggles == 2 && unexpected == 0 }
    let scratchEditor = ShortcutEditor(frame: panel.frame)
    panel.contentView = scratchEditor
    guard panel.makeFirstResponder(scratchEditor) else {
        throw NSError(domain: "PanelChecks", code: 5, userInfo: [NSLocalizedDescriptionKey: "Missing shortcut editor"])
    }
    editKey(7, "ч", .command)
    editKey(8, "с", .command)
    editKey(9, "м", .command)
    try await waitFor("Cut, copy or paste did not reach the editor") { scratchEditor.actions == ["cut", "copy", "paste"] }
}

/// Record routing without touching the user's clipboard.
private final class ShortcutEditor: NSTextView {
    var actions: [String] = []
    override func cut(_ sender: Any?) { actions.append("cut") }
    override func copy(_ sender: Any?) { actions.append("copy") }
    override func pasteAsPlainText(_ sender: Any?) { actions.append("paste") }
}

/// Use /bin/pwd as a stand-in. No Terminal, real CLI, user session or remote service is touched.
private func checkRunner() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let cwd = root.appendingPathComponent("Project's $(echo changed) folder")
    let scripts = root.appendingPathComponent("command")
    try fm.createDirectory(at: cwd, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: scripts, withIntermediateDirectories: true)
    let path = scripts.appendingPathComponent("Test.command")
    let script = DeskLauncher.script(executable: URL(fileURLWithPath: "/bin/pwd"), folder: cwd)
    try script.write(to: path, atomically: true, encoding: .utf8)
    let out = Pipe()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [path.path]
    process.standardOutput = out
    try process.run()
    process.waitUntilExit()
    let observed = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .newlines)
    guard process.terminationStatus == 0,
          URL(fileURLWithPath: observed).resolvingSymlinksInPath().path == cwd.resolvingSymlinksInPath().path,
          !fm.fileExists(atPath: scripts.path) else {
        throw NSError(domain: "PanelChecks", code: 2, userInfo: [NSLocalizedDescriptionKey: "Terminal folder or cleanup"])
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    do {
        // A self-query makes AppKit build SwiftUI's lazy accessibility tree, even without VoiceOver.
        // Query on a worker so the app's own main thread can answer. No other process is inspected.
        let access = await Task.detached {
            var role: CFTypeRef?
            return AXUIElementCopyAttributeValue(AXUIElementCreateApplication(getpid()), kAXRoleAttribute as CFString, &role)
        }.value
        guard access == .success else {
            throw NSError(domain: "PanelChecks", code: Int(access.rawValue),
                          userInfo: [NSLocalizedDescriptionKey: "Could not read the test app's accessibility role"])
        }
        if CommandLine.arguments.dropFirst().first == "--desk-delivery" {
            try await checkDeskDelivery()
            print("OK isolated desk delivery, receipt and external close")
            exit(0)
        }
        try checkSettingsClose()
        try checkReturnToDesk()
        try await checkPresentationMode()
        try checkAttentionRequestInspection()
        try await checkAttentionFinishBatch()
        try await checkSettingsPreview()
        try checkDeskSearchResults()
        try checkDeskContrast()
        try checkEditReview()
        try await checkFileAliases()
        try await checkEditsAfterTests()
        try await checkMultipleEditsAfterTests()
        try await checkDeskInteraction()
        try await checkDeskFinishes()
        try await checkWorkReaderScale()
        try await checkNotchHover()
        try checkIslandStyles()
        try await checkResourceMonitor()
        try await checkPanel()
        print("OK notch hover, styles, visible CPU/RAM, panel navigation, search, recap, privacy, replay, shortcuts, favorites and isolated launch script")
        exit(0)
    } catch {
        fputs("FAIL \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}
app.run()
