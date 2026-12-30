import Foundation
import NotchCore

func checkAttentionRequestInspection() throws {
    let event = HookEvent(vendor: .codex, name: "PermissionRequest", sessionId: "session", tool: "Bash", detail: "pwd")
    let new = HookEvent(vendor: .codex, name: "PermissionRequest", sessionId: "session", tool: "Bash", detail: "ls")
    var hooks = HookState()
    _ = hooks.receive(event, ticket: 1, now: 10)
    _ = hooks.receive(new, ticket: 2, now: 12)
    let oldID = DeskRequestID(hooks.pending[0])
    let newID = DeskRequestID(hooks.pending[1])
    var inspection = RequestInspectionSound()
    inspection.show(oldID)
    try require(inspection.suppresses(oldID), "The current inspector suppresses duplicate request audio")
    try require(!inspection.suppresses(newID) && !inspection.suppresses(nil), "A new request in the same session still sounds")
    inspection.show(newID)
    inspection.hide(oldID)
    try require(inspection.suppresses(newID), "A disappearing inspector cannot clear a newer one")
    inspection.hide(newID)
    try require(!inspection.suppresses(newID), "Closing the inspector releases its request")
}

@MainActor
func checkAttentionFinishBatch() async throws {
    try checkStoreReminders()
    let notifier = FinishNotifier(batchWindow: .milliseconds(20))
    notifier.wantsNoticeFor = { _ in true }
    notifier.wantsSoundFor = { _ in true }
    var notices: [FinishNotice] = []
    var sounds = 0
    notifier.onNotice = { notices.append($0) }
    notifier.onSound = { sounds += 1 }

    var first = Agent(id: "first", vendor: .claude, title: "Handle imports", state: .working, project: "a")
    var second = Agent(id: "second", vendor: .codex, title: "Build metrics", state: .working, project: "b")
    notifier.check([first, second], sounds: [], now: 1)
    first.state = .done
    notifier.check([first, second], sounds: [first], now: 2)
    second.state = .done
    notifier.check([first, second], sounds: [second], now: 3)
    try require(notices.isEmpty && sounds == 0, "Finishes wait for the batch window")
    try await Task.sleep(for: .milliseconds(120))
    try require(notices.count == 1 && notices[0].count == 2, "Two completions share one notice")
    try require(notices[0].title.contains("2") && notices[0].line.contains(first.title)
                && notices[0].line.contains(second.title), "The batch shows the count and names")
    try require(sounds == 1, "The batch plays one sound")

    first.state = .working
    notifier.check([first, second], sounds: [], now: 4)
    first.state = .done
    notifier.check([first, second], sounds: [first], now: 5)
    notifier.cancel()
    try await Task.sleep(for: .milliseconds(120))
    try require(notices.count == 1 && sounds == 1, "Cancellation is silent")

    var announced: String?
    notifier.onNotice = { announced = $0.agent.id }
    first.state = .working
    second.state = .working
    notifier.check([first, second], sounds: [], now: 6)
    first.state = .done
    second.state = .done
    notifier.check([first, second], sounds: [first, second], now: 7)
    notifier.wantsNoticeFor = { $0.id == "second" }
    notifier.wantsSoundFor = { _ in false }
    // A single notice crosses the utility queue and then returns to the main actor.
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while announced == nil, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    try require(announced == "second" && sounds == 1, "Visibility and sound preferences are checked again at delivery")
}

@MainActor
private func checkStoreReminders() throws {
    guard let scratch = ScratchDefaults("waiting-schedule") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.sounds = false
    settings.answerFromNotch = true
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: home) }
    let installer = HookInstaller(home: home, environment: [:])
    let store = Store(settings: settings, hookInstaller: installer)
    let owner = Agent(id: "short", vendor: .claude, title: "Short", state: .working, project: "Queue")
    let plan = HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: owner.id,
                         tool: "ExitPlanMode", toolUseID: "plan", plan: "Plan", toolInput: "{}")
    let other = HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: owner.id, tool: "Bash",
                          toolUseID: "command", detail: "swift test")
    var events: [AttentionReminder] = []
    store.onAttentionReminder = { events.append($0); return true }
    store.useFixture([owner], asks: [plan, other], askAge: 62)
    let requests = store.hooks.pending.map(DeskRequestID.init)
    store.showRequestInInspector(requests[1])
    let now = Date().timeIntervalSince1970
    store.refreshAttentionReminders(store.shown, now: now, deliver: true)
    store.refreshAttentionReminders(store.shown, now: now + 5, deliver: true)
    try require(events == [.request(requests[0])], "All short requests need a single reminder except the inspected one")
    let later = Store(settings: settings, hookInstaller: installer)
    later.onAttentionReminder = { events.append($0); return true }
    later.useFixture([owner], asks: [other], askAge: 63)
    settings.presentationMode = true
    settings.presentationMode = false
    later.refreshAttentionReminders(later.shown, now: now + 10, deliver: true)
    try require(events.count == 1, "A private request was replayed after privacy mode ended")

    let native = Store(settings: settings, hookInstaller: installer)
    native.onAttentionReminder = { events.append($0); return true }
    var session = Agent(id: "terminal", vendor: .codex, title: "Native", state: .waiting, project: "Queue", ask: "First?")
    session.hasPendingAsk = true
    native.useFixture([session])
    native.refreshAttentionReminders(native.shown, now: now)
    native.refreshAttentionReminders(native.shown, now: now + 301, deliver: true)
    guard events.count == 2, let original = events.last, original.resolve(in: native)?.agent.ask == "First?" else {
        throw NSError(domain: "AttentionFinishChecks", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing reminder for a native question"])
    }
    session.ask = "Next?"
    native.useFixture([session])
    try require(original.resolve(in: native) == nil, "A native reminder switched to a newer question in the same session")

    let together = Store(settings: settings, hookInstaller: installer)
    var occupied = false
    var displayed: [AttentionReminder] = []
    together.onAttentionReminder = { item in
        guard !occupied else { return false }
        displayed.append(item)
        occupied = true
        return true
    }
    together.useFixture([owner], asks: [plan, other], askAge: 65)
    together.refreshAttentionReminders(together.shown, now: now, deliver: true)
    together.refreshAttentionReminders(together.shown, now: now + 3, deliver: true)
    occupied = false
    together.refreshAttentionReminders(together.shown, now: now + 8, deliver: true)
    try require(displayed == together.hooks.pending.map { .request(DeskRequestID($0)) },
                "A busy island lost an unseen reminder or repeated one it already showed")

    let notification = HookEvent(vendor: .claude, name: "Notification", sessionId: owner.id,
                                 notificationType: "permission_prompt", message: "Approve?")
    for read in [false, true] {
        let terminal = Store(settings: settings, hookInstaller: installer)
        var notices: [AttentionReminder] = []
        terminal.onAttentionReminder = { notices.append($0); return true }
        terminal.useFixture([owner], asks: [notification])
        try require(terminal.hooks.pending.isEmpty && terminal.shown.first?.hasPendingAsk == true, "Missing terminal prompt")
        if read { terminal.markWaitingSessionSeen(owner.id) }
        terminal.refreshAttentionReminders(terminal.shown, now: now + 310, deliver: true)
        terminal.refreshAttentionReminders(terminal.shown, now: now + 620, deliver: true)
        try require(notices.count == (read ? 0 : 1), "A terminal prompt lost its own reminder or read status")
        if let item = notices.first {
            try require(item.resolve(in: terminal)?.agent.id == owner.id, "Terminal reminder could not find its owner")
            terminal.useFixture([owner], asks: [notification], askAge: 1)
            try require(item.resolve(in: terminal) == nil, "The same wording on a new question reused an earlier reminder")
        }
    }
}

private func require(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw NSError(domain: "AttentionFinishChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
