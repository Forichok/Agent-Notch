import AppKit
import SwiftUI
import NotchCore

@MainActor
func checkEditReview() throws {
    guard let scratch = ScratchDefaults("related-edit-checks") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.apply(.everything)
    settings.sounds = false
    settings.workAlerts = true
    settings.answerFromNotch = true
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: home) }
    let installer = HookInstaller(home: home, environment: [:])
    let store = Store(settings: settings, hookInstaller: installer)
    let agents = [Agent(id: "a", vendor: .claude, title: "Routes", state: .working, project: "Maps", cwd: "/repo"),
                  Agent(id: "b", vendor: .codex, title: "Cache", state: .working, project: "Tiles", cwd: "/repo")]
    let first = HookEvent(vendor: .claude, payload: [
        "hook_event_name": "PermissionRequest", "session_id": "a", "tool_name": "Write",
        "tool_input": ["file_path": "Route.swift", "content": "first change"]
    ])!
    let second = HookEvent(vendor: .codex, payload: [
        "hook_event_name": "PermissionRequest", "session_id": "b", "tool_name": "apply_patch",
        "tool_input": ["command": "*** Begin Patch\n*** Update File: /repo/Route.swift\n@@\n-old\n+second change\n*** End Patch"]
    ])!
    store.useFixture(agents, asks: [first, second])
    func expect(_ success: Bool, _ message: String) throws {
        guard success else { throw NSError(domain: "RelatedEdit", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
    let firstAsk = store.hooks.pending[0], secondAsk = store.hooks.pending[1]
    let reminder = AttentionReminder.request(DeskRequestID(secondAsk))
    guard case let .request(target, owner)? = reminder.resolve(in: store)?.target else {
        throw NSError(domain: "RelatedEdit", code: 3)
    }
    try expect(target == secondAsk && owner.id == secondAsk.event.agentKey, "Reminder did not resolve the exact ticket")
    try expect(store.relatedEdit(for: firstAsk)?.request == secondAsk, "Review missed the other request")
    try expect(store.relatedEdit(for: secondAsk)?.request == firstAsk, "The other request could not compare back")
    try expect(first.needsClick && second.needsClick, "Comparison made a request eligible for a keyboard shortcut")
    store.decide(firstAsk, .allow)
    try expect(store.hooks.pending == [firstAsk, secondAsk], "A direct approval bypassed comparison of two proposals")
    let plan = store.editReviewPlan(for: firstAsk)
    guard let proof = plan.key else { throw NSError(domain: "RelatedEdit", code: 2) }
    try expect(!plan.permits(nil) && plan.permits(proof), "Both proposals must be on screen before approval")
    store.decide(secondAsk, .allow, compared: proof)
    try expect(store.hooks.pending == [firstAsk, secondAsk], "A comparison unlocked the wrong recipient")
    settings.workAlerts = false
    try expect(store.relatedEdit(for: firstAsk) == nil, "Disabled alerts offered a comparison")
    store.decide(firstAsk, .allow, compared: proof)
    try expect(store.hooks.pending == [firstAsk, secondAsk], "Turning off alerts bypassed comparison")
    settings.workAlerts = true
    let index = settings.card.blocks.firstIndex { $0.part == .files }!
    settings.card.blocks[index].enabled = false
    try expect(store.relatedEdit(for: firstAsk) == nil, "Comparison revealed hidden files")
    store.decide(firstAsk, .allow)
    try expect(store.hooks.pending == [firstAsk, secondAsk], "A hidden preview unlocked the pending change")
    settings.card.blocks[index].enabled = true
    settings.presentationMode = true
    try expect(reminder.resolve(in: store) == nil, "A stale reminder revealed a private request")
    store.decide(firstAsk, .allow, compared: proof)
    store.decide(firstAsk, .deny)
    try expect(store.hooks.pending == [firstAsk, secondAsk], "Screen sharing accepted a stale answer")
    settings.presentationMode = false
    let three = Store(settings: settings, hookInstaller: installer)
    let third = Agent(id: "c", vendor: .claude, title: "Routes 2", state: .working, project: "Maps", cwd: "/repo")
    var competing = first
    competing.sessionId = third.id
    three.useFixture(agents + [third], asks: [first, second])
    let initial = three.hooks.pending[0]
    let initialView = three.editReviewPlan(for: initial).key
    three.useFixture(agents + [third], asks: [competing])
    three.decide(initial, .allow, compared: initialView)
    let current = three.editReviewPlan(for: initial)
    try expect(current.key?.peers.count == 2 && !current.permits(initialView) && three.hooks.pending.first == initial,
               "A newly arrived third proposal did not invalidate the earlier comparison")
    three.decide(initial, .allow, compared: current.key)
    try expect(three.hooks.pending.first?.delivery == .notDelivered,
               "Reviewing every current proposal failed to reach the isolated mock delivery")
    settings.behavior.hiddenProjects = ["Tiles"]
    try expect(reminder.resolve(in: store) == nil, "A reminder opened a hidden project")
    try expect(store.relatedEdit(for: firstAsk) == nil, "Comparison revealed a hidden project")
    settings.behavior.hiddenProjects = []
    settings.behavior.codex = false
    try expect(store.relatedEdit(for: firstAsk) == nil, "Comparison revealed a hidden vendor")
    settings.behavior.codex = true
    settings.answerFromNotch = false
    try expect(store.relatedEdit(for: firstAsk) == nil, "Comparison remained after disconnecting answers")
    let saved = try FileManager.default.contentsOfDirectory(atPath: home.path)
    try expect(saved.isEmpty, "A mock answer or a hidden mock request wrote a decision log")
}

@MainActor
func checkFileAliases() async throws {
    guard let scratch = ScratchDefaults("related-file-aliases") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.apply(.everything)
    settings.sounds = false
    settings.workAlerts = true
    settings.answerFromNotch = true
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("Route.swift")
    let other = folder.appendingPathComponent("Other.swift")
    let link = folder.appendingPathComponent("Alias.swift")
    for location in [file, other] { try Data().write(to: location) }
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
    let agents = ["a", "b"].map { Agent(id: $0, vendor: .claude, title: $0, state: .working, project: "Maps", cwd: folder.path) }
    func write(_ agent: String, _ path: URL, large: Bool = false) -> HookEvent {
        HookEvent(vendor: .claude, payload: [
            "hook_event_name": "PermissionRequest", "session_id": agent, "tool_name": "Write",
            "tool_input": ["file_path": path.path, "content": large ? String(repeating: "x", count: 65536) : "Update"]
        ])!
    }
    func fixture(_ second: HookEvent) -> Store {
        let store = Store(settings: settings, hookInstaller: HookInstaller(home: folder, environment: [:]))
        store.useFixture(agents, asks: [write("a", file), second])
        return store
    }
    func expect(_ message: String, until test: () -> Bool) async throws {
        for _ in 0..<100 {
            if test() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(domain: "RelatedEdit", code: 4, userInfo: [NSLocalizedDescriptionKey: message])
    }
    let blocked = fixture(write("b", file, large: true))
    let selected = blocked.hooks.pending[0]
    blocked.decide(selected, .allow)
    try await expect("An incomplete peer unlocked the smaller write") {
        blocked.editReviewPlan(for: selected).unavailable && blocked.hooks.pending.first == selected
    }
    let live = fixture(write("b", link))
    let original = live.hooks.pending[0]
    try await expect("Two distinct files never became reviewable") { live.editReviewPlan(for: original).permits(nil) }
    try FileManager.default.removeItem(at: link)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    live.decide(original, .allow)
    try await expect("Retargeting a symlink after preview bypassed comparison") {
        live.editReviewPlan(for: original).key != nil && live.hooks.pending.first == original
    }
    live.decide(original, .allow, compared: live.editReviewPlan(for: original).key)
    try await expect("A verified pair of aliases could not reach mock delivery") {
        live.hooks.pending.first?.delivery == .notDelivered
    }

    let child = folder.appendingPathComponent("child")
    let nested = folder.appendingPathComponent("alternate/child")
    for location in [child, nested] {
        try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
    }
    try Data().write(to: folder.appendingPathComponent("alternate/Route.swift"))
    let current = folder.appendingPathComponent("current")
    try FileManager.default.createSymbolicLink(at: current, withDestinationURL: nested)
    let indirect = fixture(write("b", current.appendingPathComponent("../Route.swift")))
    let active = indirect.hooks.pending[0]
    try await expect("Unrelated relative target should allow a decision") { indirect.editReviewPlan(for: active).permits(nil) }
    try FileManager.default.removeItem(at: current)
    try FileManager.default.createSymbolicLink(at: current, withDestinationURL: child)
    indirect.decide(active, .allow)
    try await expect("The parent of a symlink was resolved before the final approval check") {
        indirect.editReviewPlan(for: active).key != nil && indirect.hooks.pending.first == active
    }
}

@MainActor
func checkEditsAfterTests() async throws {
    guard let scratch = ScratchDefaults("later-edit-checks") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.apply(.everything)
    settings.sounds = false
    settings.workAlerts = true
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(settings: settings)
    let desk = store.desk
    var agents = try DeskReviewSample.load(store, folder: folder)
    func expect(_ success: Bool, _ message: String) throws {
        guard success else { throw NSError(domain: "LaterEdit", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
    for _ in 0..<120 {
        if agents.allSatisfy({ desk.summary(for: $0) != nil }) { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    try expect(desk.summary(for: agents[0])?.contains("✓") == false && desk.signalCount == 1,
               "Catch up showed a green test after a different agent edited the same file")
    let current = desk.day.times.last!
    settings.behavior.claude = false
    desk.sync(store.deskProjects, settings: settings, now: current + 1)
    try expect(desk.signalCount == 0 && desk.summary(for: agents[0])?.contains("✓") == true,
               "A hidden editor's changes were still visible")
    agents[0].state = .working
    store.useFixture(agents)
    desk.sync(store.deskProjects, settings: settings, now: current + 2)
    try expect(!desk.signals.contains { $0.kind == .quiet },
               "Replaying an afternoon edit before 14:00 made the resumed agent look idle")
    try expect(desk.summary(for: agents[0]) == nil && desk.signalCount == 0, "Prior tests followed a resumed session")
}

@MainActor
func checkMultipleEditsAfterTests() async throws {
    guard let scratch = ScratchDefaults("multiple-edit-checks") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.apply(.everything)
    settings.sounds = false
    settings.workAlerts = true
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(settings: settings)
    let desk = store.desk
    let agents = try DeskReviewSample.loadMultiple(store, folder: folder)
    let current = desk.day.times.last!
    func expect(_ success: Bool, _ message: String) throws {
        guard success else { throw NSError(domain: "MultipleEdits", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
    func waitFor(_ predicate: () -> Bool) async throws {
        for _ in 0..<120 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    try await waitFor { desk.laterEdits.contains { $0.rerun != nil } }
    try expect(agents[2].lastAt >= current.timeIntervalSince1970,
               "The active reviewer predates the sample's final observation")
    try expect(desk.signalCount == 1 && desk.laterEdits.count == 2, "Two confirmed edits should share one signal")
    let evidence = try desk.laterEdits.first { $0.rerun != nil }.unwrap("A visible agent's matching rerun was missing")
    let rerunner = agents[2]
    try expect(desk.laterEdits.first?.rerun == nil && evidence.rerun?.agentID == rerunner.id,
               "A repeat appeared before the newest edit was confirmed, or the later repeat used the wrong agent")
    let detail = try DetailReader.read(path: rerunner.logPath!, vendor: rerunner.vendor).unwrap("Repeat log unreadable")
    try expect(evidence.rerun?.command(in: detail)?.command == DeskReviewSample.test, "Link could not resolve the exact repeat")
    let source = try DetailReader.read(path: agents[0].logPath!, vendor: agents[0].vendor).unwrap("Source log unreadable")
    try expect(evidence.recheckPrompt(in: source, cwd: agents[0].cwd) == nil, "An observed repeat left a stale draft")
    let panel = KeyPanel(contentRect: .init(x: 0, y: 0, width: DeskView.splitWidth, height: 564),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.alphaValue = 0.02
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    let state = DeskState()
    state.select(.signals)
    let host = NSHostingView(rootView: DeskView(store: store, model: state, choose: state.preview, close: {})
        .environmentObject(settings))
    host.sizingOptions = []
    panel.contentView = host
    panel.orderBack(nil)
    defer { panel.orderOut(nil); panel.contentView = nil }
    func button(_ label: String) -> AccessibleElement? {
        deskElements(host).first { $0.role == .button && $0.labels.contains(where: { $0.contains(label) }) }
    }
    let all = Loc.t("Show all edited files", "Показать все изменённые файлы")
    let passed = Loc.t("Rerun passed", "Повтор прошёл")
    let coverage = Loc.t("Copy recheck prompt", "Скопировать запрос на перепроверку")
    try await waitFor { button(all) != nil }
    try expect(button(all) != nil && button(passed) == nil, "All the files appeared before disclosure")
    _ = button(all)?.object.accessibilityPerformPress?()
    try await waitFor { button(passed) != nil }
    _ = button(passed)?.object.accessibilityPerformPress?()
    try await waitFor { button(coverage) != nil }
    try expect(state.inspection == .session(rerunner.id, focus: .rerun(evidence))
        && button(coverage) != nil && deskLabels(host).contains(DeskReviewSample.test),
        "The second file's rerun failed to show the matching command and coverage prompt")
    settings.behavior.hiddenProjects = [rerunner.project]
    desk.sync(store.deskProjects, settings: settings, now: current + 1)
    try await waitFor { button(coverage) == nil && button(passed) == nil }
    try expect(button(coverage) == nil && button(passed) == nil, "A hidden rerun left its action visible")
    try expect(desk.laterEdits.count == 2 && desk.laterEdits.allSatisfy { $0.rerun == nil }, "Hiding the repeat hid the edit or retained evidence")
    let fallback = try desk.laterEdits.first { $0.matchesOriginal(evidence) }.unwrap("Original test disappeared")
    try expect(fallback.recheckPrompt(in: source, cwd: agents[0].cwd) != nil, "Hiding a repeat did not restore the request")
    settings.behavior.hiddenProjects = []
    desk.sync(store.deskProjects, settings: settings, now: current + 2)
    try await waitFor { desk.laterEdits.contains { $0.rerun != nil } }
    try expect(desk.laterEdits.contains { $0.rerun != nil }, "Unhiding the agent did not restore the repeat")
    let logBlock = settings.card.blocks.firstIndex { $0.part == .log }!
    settings.card.blocks[logBlock].enabled = false
    desk.sync(store.deskProjects, settings: settings, now: current + 3)
    try expect(desk.laterEdits.isEmpty, "Hiding the Log block left evidence visible")
}

private extension Optional {
    func unwrap(_ message: String) throws -> Wrapped {
        guard let self else { throw NSError(domain: "MultipleEdits", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        return self
    }
}
