import AppKit
import SwiftUI
import NotchCore

/// Use the actual search field, with no hook server or live permission requests.
@MainActor
func checkDeskInteraction() async throws {
    try await checkDeskTestReview()
    guard let scratch = ScratchDefaults("desk-interaction") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.sounds = false
    settings.theme = .pixel
    settings.apply(.everything)
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: temp) }
    let store = Store(settings: settings, hookInstaller: HookInstaller(home: temp, environment: [:]))
    let agents = Fixtures.agents("ask")!
    let original = Fixtures.asks("ask")
    let later = HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: "fx-1",
                          tool: "Bash", toolUseID: "later", detail: "swift test --filter Checkout")
    store.useFixture(agents, asks: original + [later])
    let wide = NSRect(x: -1512, y: 120, width: 1512, height: 900)
    let narrow = NSRect(x: 0, y: 0, width: 780, height: 520)
    guard DeskWindow.frame(in: wide, inspecting: true).width == DeskView.splitWidth,
          DeskWindow.frame(in: wide, inspecting: true).minX == DeskWindow.frame(in: wide, inspecting: false).minX,
          DeskWindow.frame(in: wide, inspecting: true).minY == DeskWindow.frame(in: wide, inspecting: false).minY,
          DeskWindow.frame(in: narrow, inspecting: true).width == DeskView.listWidth,
          narrow.contains(DeskWindow.frame(in: narrow, inspecting: true)) else {
        throw NSError(domain: "DeskInteraction", code: 2, userInfo: [NSLocalizedDescriptionKey: "Incorrect search window placement"])
    }
    let state = DeskState()
    let panel = KeyPanel(contentRect: .init(x: 0, y: 0, width: 620, height: 564),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.alphaValue = 0.02
    // Inject events into this field editor without taking the user's keyboard.
    panel.wantsKey = false
    panel.hidesOnDeactivate = false
    var choice: DeskItem.Route?
    let host = NSHostingView(rootView: DeskView(store: store, model: state, choose: { route in
        choice = route
        state.preview(route)
    }, close: {})
        .environmentObject(settings))
    host.sizingOptions = []
    panel.contentView = host
    panel.ignoresMouseEvents = true
    panel.orderBack(nil)
    defer { panel.orderOut(nil); panel.contentView = nil }
    func expect(_ label: String, _ match: () -> Bool) async throws {
        for _ in 0..<50 {
            if match() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw NSError(domain: "DeskInteraction", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
    }
    func key(_ character: String, _ code: UInt16) async throws {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                    context: nil, characters: character, charactersIgnoringModifiers: character,
                                    isARepeat: false, keyCode: code)!
        guard !panel.isKeyWindow else {
            throw NSError(domain: "DeskInteraction", code: 4, userInfo: [NSLocalizedDescriptionKey: "The test panel took keyboard focus"])
        }
        if !state.handleNavigation(event, panel: panel, store: store, close: { panel.orderOut(nil) }) {
            panel.sendEvent(event)
        }
        try await Task.sleep(for: .milliseconds(80))
    }
    try await expect("Search did not focus") { panel.firstResponder is NSTextView }
    state.query = "waiting for me checkout"
    try await Task.sleep(for: .milliseconds(120))
    try await key("\r", 36)
    try await expect("Return lost the second request from the same agent") {
        guard case let .request(ask, owner) = choice else { return false }
        return ask.toolUseID == "later" && ask.event.full == "swift test --filter Checkout" && owner.id == "fx-1"
    }
    try await expect("Opening a request modified recents or submitted a decision") {
        store.desk.recents.isEmpty && store.hooks.pending.count == 3 && store.hooks.pending.allSatisfy { $0.delivery == .waiting }
    }
    let keyID = DeskRequestID(store.hooks.pending[2])
    try await expect("Compact layout displayed an invisible results list to accessibility") {
        let labels = deskLabels(host)
        return labels.contains("swift test --filter Checkout") && !labels.contains(Loc.t("Done today", "Готово сегодня"))
    }
    panel.setContentSize(.init(width: 1012, height: 564))
    try await expect("The exact command did not appear in the inspector") {
        deskLabels(host).contains("swift test --filter Checkout")
    }
    try await expect("Another command leaked into the inspector") {
        !deskLabels(host).contains("rm -rf dist build")
    }
    store.useFixture(agents, asks: [HookEvent(vendor: .claude, name: "PermissionRequest",
                                             sessionId: "fx-1", tool: "Bash", toolUseID: "fresh", detail: "swift build")])
    try await Task.sleep(for: .milliseconds(100))
    try await expect("A new request moved the active selection") {
        state.inspection == .request(keyID) && state.query == "waiting for me checkout" &&
            deskLabels(host).contains("swift test --filter Checkout")
    }
    try await expect("A filtered-out request was invisible in the recap badge") {
        deskElements(host).contains { $0.role == .button && $0.labels.contains(DeskPage.recap.title) && $0.labels.contains("4") }
    }
    state.back()
    state.query = "Checkout"
    try await Task.sleep(for: .milliseconds(120))
    let label = Loc.t("Waiting for me", "Ждут меня")
    func waiting() -> AccessibleElement? {
        deskElements(host).first { $0.role == .button && $0.labels.contains(label) }
    }
    try await expect("Waiting filter is not accessible") { waiting() != nil }
    _ = waiting()?.object.accessibilityPerformPress?()
    try await expect("Selecting a filter discarded the search terms") {
        state.query == label + " Checkout"
    }
    try await expect("Waiting filter lost focus") { panel.firstResponder is NSTextView }
    try await key("\r", 36)
    try await expect("Filter selected the wrong command") { state.inspection == .request(keyID) }
    state.select(.recap)
    func checkout() -> AccessibleElement? {
        deskElements(host).first { $0.role == .button && $0.labels.contains(where: { $0.contains("swift test --filter Checkout") }) }
    }
    try await expect("Recap merged requests from one agent") {
        state.inspection == nil && checkout() != nil && deskLabels(host).contains(where: { $0.contains("swift build") })
    }
    _ = checkout()?.object.accessibilityPerformPress?()
    try await expect("Recap did not open the selected ticket") { state.inspection == .request(keyID) }
    state.select(.search)
    try await expect("Returning from recap lost the selection or focus") {
        state.query == label + " Checkout" && state.cursor == "r/\(keyID.ticket)" && panel.firstResponder is NSTextView
    }
    let riskLabel = Loc.t("Open oldest high-risk request", "Открыть самый ранний опасный запрос")
    func riskJump() -> AccessibleElement? {
        deskElements(host).first { $0.role == .button && $0.labels.contains(riskLabel) }
    }
    try await expect("A filtered-out request leaked into the high-risk count") { riskJump() == nil }
    state.query = label
    try await expect("Filter failed to include all four tickets") {
        deskLabels(host).contains(where: { $0.contains("swift build") }) && state.cursor != nil
    }
    try await expect("An offscreen high-risk request needs a visible shortcut") {
        riskJump()?.labels.contains("1") == true && state.cursor == "r/\(store.hooks.pending[0].ticket)"
    }
    _ = riskJump()?.object.accessibilityPerformPress?()
    try await expect("Risk shortcut submitted, opened the wrong request or changed the filter") {
        state.inspection == .request(DeskRequestID(store.hooks.pending[1])) &&
            state.query == label && store.hooks.pending.allSatisfy { $0.delivery == .waiting }
    }
    state.back()
    try await expect("The risk shortcut lost keyboard focus") { panel.firstResponder is NSTextView }
    // A vanished row must not redirect Return to whichever command happened to replace it.
    state.cursor = "r/expired"
    choice = nil
    try await key("\r", 36)
    try await expect("A stale keyboard selection opened a different command") {
        state.inspection == nil && choice == nil
    }
    try await key("\u{F701}", 125)
    try await key("\r", 36)
    try await expect("Down did not recover from a vanished row") {
        state.inspection == .request(DeskRequestID(store.hooks.pending[0]))
    }
    try await expect("The expanded request lost keyboard control") { panel.firstResponder is NSTextView }
    try await key("\u{F701}", 125)
    try await expect("Arrow keys moved the highlight but left another request's controls active") {
        state.cursor == "r/\(store.hooks.pending[1].ticket)" &&
            state.inspection == .request(DeskRequestID(store.hooks.pending[1])) &&
            deskLabels(host).contains("rm -rf dist build")
    }
    panel.setContentSize(.init(width: DeskView.listWidth, height: 564))
    try await expect("Compact inspector did not cover the list") {
        !deskLabels(host).contains(Loc.t("Done today", "Готово сегодня"))
    }
    try await key("\u{F700}", 126)
    try await expect("Up did not navigate to the preceding request on a small screen") {
        state.inspection == .request(DeskRequestID(store.hooks.pending[0]))
    }
    try await key("\u{1B}", 53)
    try await expect("Compact Escape lost the results or search focus") {
        state.inspection == nil && state.cursor == "r/\(store.hooks.pending[0].ticket)" && panel.firstResponder is NSTextView
    }
    panel.setContentSize(.init(width: DeskView.splitWidth, height: 564))
    try await key("\r", 36)
    try await expect("Return did not reopen the highlighted request") { state.inspection != nil }
    try await key("\u{1B}", 53)
    try await expect("Escape did not leave the split inspector") { state.inspection == nil }
    try await key("\r", 36)
    try await expect("Return no longer worked after Escape") { state.inspection != nil }
    try await expect("Navigation answered a permission") { store.hooks.pending.allSatisfy { $0.delivery == .waiting } }
    state.query = "Checkout"
    try await expect("Typing a fresh search kept unrelated approval controls") { state.inspection == nil }
    try await expect("Waiting for filtered row") { state.cursor == "r/\(keyID.ticket)" }
    try await key("\r", 36)
    let denyLabel = SettingsListText.deny(hint: false, shortcut: settings.shortcuts.deny)
    func activeButton(_ label: String) -> AccessibleElement? {
        deskElements(host).first { $0.role == .button && $0.labels.contains(label) && $0.object.isAccessibilityEnabled?() == true }
    }
    try await expect("Deny was not enabled after the grace period") { activeButton(denyLabel) != nil }
    _ = activeButton(denyLabel)?.object.accessibilityPerformPress?()
    try await expect("Unconfirmed answer was mislabeled as delivered or sent to a different request") {
        keyID.resolve(in: store.hooks.pending)?.delivery == .notDelivered &&
            store.hooks.pending[0].delivery == .waiting && state.receipt == nil &&
            deskLabels(host).contains(DeliveryText.notDelivered)
    }
    try await expect("A dead hook offered a second answer") {
        activeButton(denyLabel) == nil && activeButton(DeliveryText.dismiss) != nil
    }
    _ = activeButton(DeliveryText.dismiss)?.object.accessibilityPerformPress?()
    try await expect("A dismissed request was replaced or given an incorrect receipt") {
        keyID.resolve(in: store.hooks.pending) == nil && state.inspection == .request(keyID) &&
            deskLabels(host).contains(Loc.t("Request closed", "Запрос закрыт"))
    }
    state.back()
    state.query = "docs/upload"
    try await expect("Session search lost the completed row") { state.cursor == "s/fx-4" }
    try await key("\r", 36)
    try await expect("Session did not open in the search window") { state.inspection == .session("fx-4") }
    func hasTab(_ tab: CardTab) -> Bool {
        deskElements(host).contains { $0.role == .button && $0.labels.contains(SettingsText.name(tab.rawValue)) }
    }
    try await expect("Session detail lost its prompts or command log tab") { hasTab(.prompts) && hasTab(.log) }
    settings.setCardBlock(.prompts, shown: false)
    try await expect("A hidden prompts tab remained in the preview") { !hasTab(.prompts) && hasTab(.log) }
    settings.setCardBlock(.prompts, shown: true)
    try await expect("Could not restore the prompts tab") { hasTab(.prompts) }
    state.back()
    try await expect("Closing the card lost the session or focus") {
        state.cursor == "s/fx-4" && state.query == "docs/upload" && panel.firstResponder is NSTextView
    }

    // One session can appear in both a file conflict and a repeated command failure.
    let now = Date()
    let shared = "Shared.swift"
    func editor(_ title: String, commands: Bool) throws -> Agent {
        let log = temp.appendingPathComponent(title + ".jsonl")
        var records: [Rec] = []
        func use(_ name: String, id: String, _ input: Rec) {
            records.append(["type": "assistant", "timestamp": (now - 3).ISO8601Format(),
                            "message": ["content": [["type": "tool_use", "name": name, "id": id, "input": input]]]])
        }
        use("Edit", id: "shared", ["file_path": shared, "old_string": "left", "new_string": "right"])
        use("Edit", id: "own", ["file_path": title + ".swift", "old_string": "left", "new_string": "right"])
        if commands {
            for index in 0..<3 {
                let id = "build-\(index)"
                use("Bash", id: id, ["command": "swift build"])
                records.append(["type": "user", "message": ["content": [
                    ["type": "tool_result", "tool_use_id": id, "is_error": true, "content": "fixture"]]]])
            }
        }
        var data = Data()
        for row in records { data.append(try JSONSerialization.data(withJSONObject: row)); data.append(10) }
        try data.write(to: log)
        var item = Agent(id: title, vendor: .claude, title: title, state: .working, project: "Maps",
                         startedAt: (now - 60).timeIntervalSince1970, cwd: "/synthetic", logPath: log.path)
        item.lastAt = now.timeIntervalSince1970
        return item
    }
    let pair = try [editor("MapKitFixture", commands: true), editor("AtlasFixture", commands: false)]
    store.useFixture(pair)
    settings.workAlerts = true
    store.desk.start(store)
    store.desk.sync(store.deskProjects, settings: settings, now: now)
    state.select(.signals)
    func signalButtons() -> [AccessibleElement] {
        deskElements(host).filter { $0.role == .button && $0.labels.contains(where: { $0.contains(pair[0].title) }) }
    }
    try await expect("The session did not appear under both signals") { signalButtons().count == 2 }
    _ = signalButtons().first?.object.accessibilityPerformPress?()
    try await expect("A conflict did not open Files with the shared path first") {
        let labels = deskLabels(host)
        guard let conflict = labels.firstIndex(of: shared), let other = labels.firstIndex(of: "MapKitFixture.swift") else { return false }
        return conflict < other
    }
    _ = signalButtons().last?.object.accessibilityPerformPress?()
    try await expect("The failure did not switch the same session to its command log") {
        let labels = deskLabels(host)
        return labels.contains("swift build") && !labels.contains(shared)
    }
    settings.setCardBlock(.log, shown: false)
    try await expect("Following a signal bypassed the user's tab settings") { !hasTab(.log) }

    guard let invalid = HookEvent(vendor: .claude, payload: [
        "hook_event_name": "PermissionRequest", "session_id": pair[0].id, "tool_name": "Write",
        "tool_use_id": "unreadable", "tool_input": ["file_path": "unsafe\u{202E}target", "content": "source"]
    ]) else { fatalError("Missing unsafe-path fixture") }
    store.useFixture(pair, asks: [invalid])
    guard let blocked = store.hooks.pending.last else { fatalError("No waiting request") }
    state.inspect(blocked, agent: pair[0])
    let allowLabel = SettingsListText.allow(hint: false, shortcut: settings.shortcuts.allow)
    try await expect("An unreadable change exposed its path or offered approval") {
        let labels = deskLabels(host)
        return activeButton(denyLabel) != nil && activeButton(allowLabel) == nil &&
            !labels.contains(where: { $0.contains("unsafe") })
    }
    store.decide(blocked, .allow)
    try await expect("An unreadable change was allowed despite its missing preview") {
        DeskRequestID(blocked).resolve(in: store.hooks.pending)?.delivery == .waiting
    }
}

@MainActor
func checkDeskTestReview() async throws {
    for (test, edit) in [(12.1, 12.2), (60.0, 61.0), (89.0, 179.0)] {
        guard EditTimeline.time(test, test: test, edit: edit) != EditTimeline.time(edit, test: test, edit: edit) else {
            throw NSError(domain: "DeskInteraction", code: 5, userInfo: [
                NSLocalizedDescriptionKey: "The test and the edit appeared to happen at the same time"])
        }
    }
    guard let scratch = ScratchDefaults("desk-test-review") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.sounds = false
    settings.apply(.everything)
    settings.workAlerts = true
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(settings: settings, hookInstaller: HookInstaller(home: folder, environment: [:]))
    var agents = try DeskReviewSample.load(store, folder: folder)
    let subject = agents[0]
    let state = DeskState()
    state.select(.signals)
    let panel = KeyPanel(contentRect: .init(x: 0, y: 0, width: DeskView.listWidth, height: 564),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.alphaValue = 0.02
    panel.wantsKey = false
    panel.hidesOnDeactivate = false
    panel.ignoresMouseEvents = true
    let host = NSHostingView(rootView: DeskView(store: store, model: state, choose: state.preview, close: {})
        .environmentObject(settings))
    host.sizingOptions = []
    panel.contentView = host
    panel.orderBack(nil)
    defer { panel.orderOut(nil); panel.contentView = nil }

    func expect(_ message: String, _ match: () -> Bool) async throws {
        for _ in 0..<75 {
            if match() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw NSError(domain: "DeskInteraction", code: 5, userInfo: [NSLocalizedDescriptionKey: message])
    }
    func button(_ label: String) -> AccessibleElement? {
        deskElements(host).first { $0.role == .button && $0.labels.contains(where: { $0.contains(label) }) }
    }
    let edited = Loc.t("Edited after tests", "Правки после тестов")
    let passed = Loc.t("Test passed", "Тест прошёл")
    let passedBeforeEdit = Loc.t("Passed before the edit", "Тест прошёл до правки")
    try await expect("The edit signal did not expose the original test") {
        store.desk.laterEdits.first?.agentID == subject.id && button(passed) != nil
    }
    _ = button(passed)?.object.accessibilityPerformPress?()
    try await expect("Following the signal did not open the original test in the log") {
        let labels = deskLabels(host)
        return labels.contains(passedBeforeEdit) && labels.contains(DeskReviewSample.test)
            && button(Loc.t("Copy recheck prompt", "Скопировать запрос на перепроверку")) != nil
    }
    _ = button(Loc.t("Overview", "Обзор"))?.object.accessibilityPerformPress?()
    try await expect("The signal's overview did not report the later edit") { button(edited) != nil }

    _ = state.back()
    let fileChanged = Loc.t("File changed", "Файл изменён")
    try await expect("The signal did not expose the later edit") { button(fileChanged) != nil }
    _ = button(fileChanged)?.object.accessibilityPerformPress?()
    try await expect("The file link did not open the writer's card at the edited file") {
        state.inspection == .session(agents[1].id, focus: .file(DeskReviewSample.path))
            && deskLabels(host).contains("OfflineStore.swift")
    }

    state.select(.search)
    state.query = settings.deskTitle(subject)
    try await expect("Search did not return the tested session") { button(settings.deskTitle(subject)) != nil }
    _ = button(settings.deskTitle(subject))?.object.accessibilityPerformPress?()
    try await expect("Search did not open the tested session without a focus") { state.inspection == .session(subject.id) }
    try await expect("The session overview opened from search lost the later edit") {
        button(edited) != nil && button(passed) == nil
    }
    _ = button(SettingsText.name(CardTab.log.rawValue))?.object.accessibilityPerformPress?()
    try await expect("Opening the log from search highlighted a test without a signal selection") {
        deskLabels(host).contains(DeskReviewSample.test) && !deskLabels(host).contains(passedBeforeEdit)
    }
    _ = button(Loc.t("Overview", "Обзор"))?.object.accessibilityPerformPress?()
    try await expect("The overview lost the later edit after visiting the log") { button(edited) != nil }

    settings.workAlerts = false
    try await expect("The overview kept the signal with activity alerts disabled") {
        button(edited) == nil && button(passed) != nil
    }
    settings.workAlerts = true
    try await expect("Enabling activity alerts lost the later edit") { button(edited) != nil }
    settings.behavior.claude = false
    try await expect("The overview revealed an edit from a hidden session") {
        button(edited) == nil && button(passed) != nil
    }
    settings.behavior.claude = true
    try await expect("The overview lost the edit after the editor became visible") { button(edited) != nil }

    agents[0].state = .working
    store.useFixture(agents)
    try await expect("The overview carried the old signal into a resumed session") {
        button(edited) == nil && button(passed) != nil
    }
}

// SwiftUI nodes implement the AppKit selectors without declaring NSAccessibilityProtocol.
@MainActor
struct AccessibleElement {
    let object: AnyObject
    var role: NSAccessibility.Role? { object.accessibilityRole?() ?? nil }
    var labels: [String] {
        // SwiftUI nodes implement the selector without formally adopting NSAccessibilityProtocol.
        // Read it as an object before testing for text. Scroll bars return numbers.
        let getter = NSSelectorFromString("accessibilityValue")
        let node = object as? NSObject
        let value = node?.responds(to: getter) == true ? node?.perform(getter)?.takeUnretainedValue() : nil
        return [object.accessibilityLabel?(), object.accessibilityTitle?(), value as? String].compactMap { $0 }
    }
}

@MainActor
func deskElements(_ root: Any, depth: Int = 0) -> [AccessibleElement] {
    guard depth < 40 else { return [] }
    let element = AccessibleElement(object: root as AnyObject)
    let children: [Any] = element.object.accessibilityChildren?() ?? []
    return [element] + children.flatMap { deskElements($0, depth: depth + 1) }
}

@MainActor
func deskLabels(_ root: Any) -> [String] {
    deskElements(root).flatMap(\.labels)
}
