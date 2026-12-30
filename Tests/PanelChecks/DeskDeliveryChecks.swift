import AppKit
import Darwin
import NotchCore
import SwiftUI

@MainActor
func checkDeskDelivery() async throws {
    func fail(_ message: String) -> NSError {
        NSError(domain: "DeskDelivery", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    let env = ProcessInfo.processInfo.environment
    guard Array(CommandLine.arguments.dropFirst()) == ["--desk-delivery"],
          let path = env["AN_DESK_DELIVERY_ROOT"], env["HOME"] == path, env["CFFIXED_USER_HOME"] == path else {
        throw fail("Run the desk delivery check through Tests/Fixtures/desk-delivery.sh")
    }
    let root = URL(fileURLWithPath: path, isDirectory: true)
    var permissions = stat()
    guard root.path == path, root.deletingLastPathComponent().path == "/private/tmp",
          root.lastPathComponent.hasPrefix("and."), root.lastPathComponent.utf8.count == 10,
          FileManager.default.currentDirectoryPath == path, lstat(path, &permissions) == 0,
          permissions.st_uid == getuid(), permissions.st_mode & S_IFMT == S_IFDIR,
          permissions.st_mode & 0o777 == 0o700 else {
        throw fail("Desk delivery needs a private fixture directory")
    }

    func checkPath(_ url: URL) throws {
        // Foundation can report the same macOS temp directory through /tmp or /private/tmp.
        let alias = "/tmp/" + root.lastPathComponent
        var current = url.path
        if current.hasPrefix(alias + "/") {
            guard let real = realpath(alias, nil) else { throw fail("Could not verify the fixture alias") }
            defer { free(real) }
            guard String(cString: real) == path else { throw fail("Fixture alias escaped the fixture") }
            current = path + current.dropFirst(alias.count)
        }
        guard current.hasPrefix(path + "/"), !current.split(separator: "/").contains("..") else {
            throw fail("Desk delivery path escaped the fixture")
        }
        while current != path {
            var info = stat()
            if lstat(current, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else {
                    throw fail("A fixture path already contained a file or link")
                }
            } else if errno != ENOENT {
                throw fail("Could not verify a fixture path")
            }
            current = (current as NSString).deletingLastPathComponent
        }
    }

    for (key, directory) in [("CLAUDE_CONFIG_DIR", ".claude"), ("CODEX_HOME", ".codex"),
                             ("ZCODE_STORAGE_DIR", ".zcode"), ("TMPDIR", "tmp"), ("XDG_CONFIG_HOME", "config"),
                             ("XDG_CACHE_HOME", "cache"), ("XDG_DATA_HOME", "data"), ("XDG_STATE_HOME", "state")] {
        let url = root.appendingPathComponent(directory)
        guard env[key] == url.path else { throw fail("\(key) did not point to the fixture") }
        try checkPath(url)
    }

    let installer = HookInstaller(home: root, environment: [:])
    let socket = ConnectionReport.socketPath(installer)
    let support = installer.helper.deletingLastPathComponent()
    let audit = support.appendingPathComponent("decisions.jsonl")
    let defaultsFile = root.appendingPathComponent("prefs.plist")
    let soundFolder = root.appendingPathComponent("sounds")
    let receipt = ConnectionReceipt(installer: installer)
    let logPaths = LogScanner(home: root, execRuns: { [] }, rolloutParents: { [:] }).watchPaths
    let glmDatabase = GLMSessions(home: root).directory.appendingPathComponent("db.sqlite")
    for url in [URL(fileURLWithPath: socket), installer.helper, installer.appPin, audit,
                audit.appendingPathExtension("lock"), audit.appendingPathExtension("1"), defaultsFile,
                soundFolder, glmDatabase]
        + Vendor.allCases.flatMap({ [installer.file($0), receipt.file($0)] })
        + logPaths.map({ URL(fileURLWithPath: $0) }) {
        try checkPath(url)
    }
    let address = sockaddr_un()
    guard socket.utf8.count < MemoryLayout.size(ofValue: address.sun_path),
          let executable = Bundle.main.executableURL?.resolvingSymlinksInPath().path,
          let defaults = UserDefaults(suiteName: defaultsFile.path) else {
        throw fail("Could not prepare the isolated desk delivery check")
    }

    let settings = AppSettings(defaults: defaults, soundLibraryDirectory: soundFolder)
    settings.apply(.everything)
    settings.sounds = false
    settings.answerFromNotch = true
    let store = Store(settings: settings, hookInstaller: installer)
    // The full start scans other processes and starts usage readers. This check needs just the listener.
    let server: HookServer
    do { server = try store.startHooks() }
    catch { throw fail("Could not bind the fixture socket (\(error.localizedDescription))") }
    defer { server.stop() }
    guard server.path == socket else { throw fail("Desk delivery chose a different socket") }

    let session = "desk-delivery-fixture"
    let owner = Agent(id: session, vendor: .claude, title: "Delivery fixture", state: .working, project: "Fixture")
    let codex = Agent(id: "desk-patch-fixture", vendor: .codex, title: "Patch fixture", state: .working, project: "Fixture")
    store.useFixture([owner, codex])
    let before = "let map = server.fetch(route)"
    let after = "let map = cache.load(route)"
    func launchClient(event: String = "PermissionRequest", tool: String, wait: Double,
                      acknowledge: HookDecision?) throws -> Task<HookDecision?, Never> {
        let edit = tool == "fixture-second"
        let input = edit ? ["file_path": "Sources/fixture-second.swift", "old_string": before, "new_string": after]
                         : ["command": "printf '%s' \(tool)"]
        let body = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": event, "session_id": session, "tool_name": edit ? "Edit" : "Bash", "tool_use_id": tool,
            "tool_input": input, "cwd": root.path
        ])
        return Task.detached {
            HookClient.send(vendor: .claude, payload: body, wait: wait, path: socket,
                            pathCheck: { $0 == executable }, deliver: { $0 == acknowledge })
        }
    }

    func eventually<T>(_ message: String, _ read: () -> T?) async throws -> T {
        for _ in 0..<100 {
            if let value = read() { return value }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw fail(message)
    }
    func waiting(_ tool: String) -> PendingAsk? {
        store.hooks.pending.first { $0.toolUseID == tool && $0.delivery == .waiting }
    }

    let firstClient = try launchClient(tool: "fixture-first", wait: 12, acknowledge: .pass)
    let first = try await eventually("First socket request never reached Store") { waiting("fixture-first") }
    let reason = "Keep the cache adapter"
    let secondClient = try launchClient(tool: "fixture-second", wait: 12, acknowledge: .denyWith(message: reason))
    let second = try await eventually("Second socket request never reached Store") { waiting("fixture-second") }
    guard waiting("fixture-first") == first, first.ticket != second.ticket else {
        throw fail("Both requests must be waiting under a distinct ticket")
    }

    let state = DeskState()
    let panel = KeyPanel(contentRect: .init(x: 0, y: 0, width: 620, height: 564),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.alphaValue = 0.02
    // Inject events into this field editor without taking the user's keyboard.
    panel.wantsKey = false
    panel.hidesOnDeactivate = false
    let host = NSHostingView(rootView: DeskView(store: store, model: state, choose: { route in
        if case let .request(ask, agent) = route { state.inspect(ask, agent: agent) }
    }, close: {})
        .environmentObject(settings))
    host.sizingOptions = []
    panel.contentView = host
    panel.ignoresMouseEvents = true
    panel.orderBack(nil)
    defer { panel.orderOut(nil); panel.contentView = nil }

    let secondID = DeskRequestID(second)
    _ = try await eventually("Search field did not focus") { panel.firstResponder as? NSTextView }
    state.query = "fixture-second"
    _ = try await eventually("Search did not select the filtered ticket") {
        state.cursor == "r/\(second.ticket)" ? true : nil
    }
    guard let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                       context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                       isARepeat: false, keyCode: 36) else { throw fail("Could not send Return") }
    guard !panel.isKeyWindow else { throw fail("The test panel took keyboard focus") }
    panel.sendEvent(enter)
    let selected = try await eventually("Return did not open the selected ticket") { () -> PendingAsk? in
        guard case let .request(id) = state.inspection else { return nil }
        return id.resolve(in: store.hooks.pending)
    }
    guard selected == second else { throw fail("The inspector opened the first ticket") }
    panel.setContentSize(.init(width: DeskView.splitWidth, height: 564))
    _ = try await eventually("The inspector did not show both sides of the proposed edit") {
        let labels = deskLabels(host)
        return labels.contains(before) && labels.contains(after) ? true : nil
    }

    // A competing patch arrives while this proposal is open. Comparing it must not change the ticket.
    let alternative = "let map = tiles.local(route)"
    let extraLines = (1...8).map { "+// Tile \($0)" }.joined(separator: "\n")
    let patch = "*** Begin Patch\n*** Update File: Sources/fixture-second.swift\n@@\n-\(before)\n\(extraLines)\n+\(alternative)\n*** End Patch"
    let payload = try JSONSerialization.data(withJSONObject: [
        "hook_event_name": "PermissionRequest", "session_id": codex.id, "tool_name": "apply_patch",
        "call_id": "fixture-patch", "tool_input": ["command": patch], "cwd": root.path
    ])
    let patchClient = Task.detached {
        HookClient.send(vendor: .codex, payload: payload, wait: 12, path: socket,
                        pathCheck: { $0 == executable }, deliver: { $0 == .allow })
    }
    let change = try await eventually("Codex patch never reached Store") { waiting("fixture-patch") }
    let compareLabel = Loc.t("Compare", "Сравнить")
    let compare = try await eventually("No comparison for two agents editing the same file") {
        deskElements(host).first { $0.role == .button && $0.labels.contains(compareLabel) && $0.object.isAccessibilityEnabled?() == true }
    }
    let direct = SettingsListText.allow(hint: false, shortcut: settings.shortcuts.allow)
    func canApprove() -> Bool {
        deskElements(host).contains { $0.role == .button && $0.labels.contains(direct) && $0.object.isAccessibilityEnabled?() == true }
    }
    try await Task.sleep(for: .milliseconds(600))
    guard !canApprove() else { throw fail("Approval was available before comparing the two proposals") }
    _ = compare.object.accessibilityPerformPress?()
    _ = try await eventually("Comparison didn't reveal the other proposal next to the selected one") {
        let visible = deskLabels(host).joined(separator: "\n")
        return visible.contains(after) && visible.contains(alternative) ? true : nil
    }
    guard state.inspection == .request(secondID), waiting("fixture-patch") == change else {
        throw fail("Comparing the patch changed the selected request")
    }
    _ = try await eventually("Reviewing both proposals did not unlock the selected approval") { canApprove() ? true : nil }
    let label = Loc.t("Deny with a note…", "Отклонить с пояснением…")
    func openEditor() async throws -> NSTextView {
        let comment = try await eventually("The selected request has no way to explain a denial") {
            deskElements(host).first { $0.role == .button && $0.labels.contains(label) && $0.object.isAccessibilityEnabled?() == true }
        }
        _ = comment.object.accessibilityPerformPress?()
        return try await eventually("A comment did not get an empty editor of its own") { () -> NSTextView? in
            guard state.explaining, let editor = panel.firstResponder as? NSTextView, editor.string.isEmpty else { return nil }
            return editor
        }
    }
    let discarded = try await openEditor()
    let split = Loc.t("Split the work", "Разделить задачу")
    let suggestion = try await eventually("Missing an editable response for competing edits") {
        deskElements(host).first { $0.role == .button && $0.labels.contains(split) && $0.object.isAccessibilityEnabled?() == true }
    }
    _ = suggestion.object.accessibilityPerformPress?()
    _ = try await eventually("The suggestion did not fill the draft") { !discarded.string.isEmpty ? true : nil }
    let draft = discarded.string
    // The pinned note editor reduces the viewport. The peer's last line must still be reachable.
    func inspector(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, scroll.convert(scroll.bounds, to: host).minX >= 600,
           scroll.documentVisibleRect.height > 100, let document = scroll.documentView,
           document.bounds.height > scroll.documentVisibleRect.height { return scroll }
        for child in view.subviews {
            if let found = inspector(child) { return found }
        }
        return nil
    }
    let scroller = try await eventually("A long comparison cannot scroll with the note open") { inspector(host) }
    guard let document = scroller.documentView else { throw fail("Missing comparison contents") }
    let bottom = document.bounds.maxY - scroller.documentVisibleRect.height
    document.scroll(NSPoint(x: 0, y: bottom))
    _ = try await eventually("The end of the comparison is inaccessible while explaining a denial") {
        scroller.documentVisibleRect.maxY >= document.bounds.maxY - 1 &&
            deskLabels(host).joined().contains(alternative) && discarded.string == draft &&
            panel.firstResponder === discarded ? true : nil
    }
    guard waiting("fixture-second") == second, !discarded.string.contains(after),
          !discarded.string.contains(alternative) else { throw fail("A suggestion was sent or included source code") }
    discarded.insertText("discard me", replacementRange: NSRange(location: 0, length: (discarded.string as NSString).length))
    guard let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                        context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                        isARepeat: false, keyCode: 53),
          state.handleNavigation(escape, panel: panel, store: store, close: {}),
          !state.explaining, state.inspection == .request(secondID), waiting("fixture-second") == second else {
        throw fail("Escape should only discard the current comment")
    }
    let editor = try await openEditor()
    editor.insertText(reason, replacementRange: NSRange(location: 0, length: 0))
    let send = Loc.t("Send denial", "Отправить отказ")
    let deny = try await eventually("Cannot explicitly send a denial") {
        deskElements(host).first { $0.role == .button && $0.labels.contains(send) && $0.object.isAccessibilityEnabled?() == true }
    }
    guard waiting("fixture-second") == second, state.query == "fixture-second",
          !deskElements(host).contains(where: { $0.role == .button && $0.labels.contains(direct) }) else {
        throw fail("Typing an explanation moved, answered or still allowed direct approval of a request")
    }
    _ = deny.object.accessibilityPerformPress?()

    let delivered = try await eventually("DeskView did not receive the exact second request's receipt") {
        state.receipt.flatMap { $0.id == secondID && $0.result == .delivered ? $0 : nil }
    }
    guard await secondClient.value == .denyWith(message: reason), delivered.id.toolUseID == "fixture-second",
          waiting("fixture-first") == first, waiting("fixture-patch") == change, secondID.resolve(in: store.hooks.pending) == nil else {
        throw fail("The denial did not go exclusively to the second waiting client")
    }
    let deliveredTitle = Loc.t("Answer delivered", "Ответ доставлен")
    _ = try await eventually("No delivery confirmation on screen") {
        let labels = deskLabels(host)
        return labels.contains(deliveredTitle) && labels.contains(where: { $0.contains(owner.vendor.title) && $0.contains(owner.title) }) ? true : nil
    }
    let firstID = DeskRequestID(first)
    state.inspect(first, agent: owner)
    let abandoned = try await openEditor()
    guard deskLabels(host).contains(Loc.t("Read only", "Только чтение")), !deskLabels(host).contains(split) else {
        throw fail("The command inherited the suggestions for a conflicting edit")
    }
    abandoned.insertText("already handled", replacementRange: NSRange(location: 0, length: 0))
    let closed = try launchClient(event: "PostToolUse", tool: "fixture-first", wait: 0, acknowledge: nil)
    _ = await closed.value
    _ = try await eventually("The external hook did not close the first request") {
        firstID.resolve(in: store.hooks.pending) == nil ? true : nil
    }
    guard await firstClient.value == .pass, state.inspection == .request(firstID), state.receipt == nil else {
        throw fail("The externally closed request picked up a receipt from the other ticket")
    }

    _ = try await eventually("Externally closed request did not show a neutral status") {
        let labels = deskLabels(host)
        return labels.contains(Loc.t("Request closed", "Запрос закрыт"))
            && !labels.contains(deliveredTitle) && !state.explaining ? true : nil
    }
    let auditData = try Data(contentsOf: audit)
    let auditText = String(decoding: auditData, as: UTF8.self)
    guard !auditText.contains(before), !auditText.contains(after), !auditText.contains(reason),
          !auditText.contains("already handled") else {
        throw fail("Source code or the private comment leaked into the audit")
    }
    let lines = auditData.split(separator: 10)
    guard lines.count == 1, let line = lines.first,
          let auditRow = try JSONSerialization.jsonObject(with: Data(line)) as? [String: String],
          auditRow["tool_use_id"] == "fixture-second", auditRow["decision"] == "deny",
          auditRow["delivery"] == "delivered" else {
        throw fail("The fixture audit did not record exactly the delivered second ticket")
    }

    // The remaining patch should have no hint of the declined proposal.
    state.inspect(change, agent: codex)
    let allowLabel = SettingsListText.allow(hint: false, shortcut: settings.shortcuts.allow)
    let remainingPatch = try await eventually("Missing disclosure for the remaining long patch") {
        deskElements(host).first { $0.role == .button &&
            $0.labels.contains(Loc.t("Files in patch · 1", "Файлов в патче · 1")) &&
            $0.labels.contains(Loc.t("Collapsed", "Свёрнуто")) && $0.object.isAccessibilityEnabled?() == true }
    }
    _ = remainingPatch.object.accessibilityPerformPress?()
    let allow = try await eventually("Missing patch or disabled approval button") { () -> AccessibleElement? in
        let visible = deskLabels(host).joined(separator: "\n")
        guard visible.contains(before), visible.contains(alternative),
              !visible.contains(after), !visible.contains(compareLabel) else { return nil }
        return deskElements(host).first { $0.role == .button && $0.labels.contains(allowLabel) && $0.object.isAccessibilityEnabled?() == true }
    }
    _ = allow.object.accessibilityPerformPress?()
    _ = try await eventually("No delivery receipt for the selected patch") {
        state.receipt.flatMap { $0.id == DeskRequestID(change) && $0.result == .delivered ? true : nil }
    }
    let logText = try String(contentsOf: audit, encoding: .utf8)
    guard await patchClient.value == .allow, logText.contains("fixture-second.swift"), logText.contains("fixture-patch"),
          !logText.contains(before), !logText.contains(after), !logText.contains(alternative), !logText.contains("Begin Patch"),
          logText.split(separator: "\n").count == 2 else { throw fail("Patch delivery or audit redaction failed") }
}
