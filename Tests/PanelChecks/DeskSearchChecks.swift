import Foundation
import NotchCore
import SwiftUI

@MainActor
func checkDeskSearchResults() throws {
    guard let scratch = ScratchDefaults("desk-search-checks") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    let settings = AppSettings(defaults: scratch.defaults)
    settings.rows.showFinished = true
    let query = DeskQuery("  Waiting   for me    Atlas   -OfflineTests ")
    try expectSearch(query.filter == .waiting && query.toggling(.waiting) == "Atlas -OfflineTests"
                     && query.toggling(.errors) == DeskQuery.Filter.errors.label + " Atlas -OfflineTests",
                     "Changing filters lost the original terms or typed case")
    try expectSearch(DeskQuery("waiting-room").filter == nil && DeskQuery("DoneToday").filter == nil,
                     "A partial prefix became a filter")
    try checkArchivedSearch(settings)
    try checkRequestSearch(settings)
    try checkSessionLabels(settings)
}

@MainActor
private func checkSessionLabels(_ settings: AppSettings) throws {
    settings.theme = .pixel
    let theme = DeskInk.theme(.pixel, on: .search)
    func row(_ project: String, title: String = "Разбери все ошибки импорта и исправь самые важные…") throws -> Data {
        let agent = Agent(id: "same", vendor: .codex, title: title, state: .working, project: project)
        let item = DeskItem(id: "s/same", icon: "", name: title, note: "Codex · " + project,
                            tokens: "", route: .session(agent))
        let scene = DeskSearchLine(item: item, selected: true, recent: true, run: {}, pin: {})
            .font(.system(size: 13, design: theme.design))
            .frame(width: DeskView.listWidth - 20)
            .environmentObject(settings).environment(\.theme, theme)
            .environment(\.themeSnapshot, true).environment(\.surfaceActive, false)
        guard let data = ImageRenderer(content: scene).nsImage?.tiffRepresentation else {
            throw NSError(domain: "DeskSearchChecks", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing session row"])
        }
        return data
    }

    // VoiceOver can read the entire label even when every visible project has collapsed to an ellipsis.
    let first = try row("atlas-1-core")
    try expectSearch(first == row("atlas-1-core"), "A static search row changed between draws")
    try expectSearch(first != row("atlas-2-core"), "A long task title hid the project in the search results")
    let prefix = "Run the complete set of integration checks after updating the dependencies for "
    try expectSearch(row("Atlas", title: prefix + "CLI") != row("Atlas", title: prefix + "API"),
                     "Two tasks in the same project lost their distinct endings")
}

private func expectSearch(_ success: Bool, _ message: String) throws {
    if !success {
        throw NSError(domain: "DeskSearchChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

@MainActor
private func checkArchivedSearch(_ settings: AppSettings) throws {
    let desk = WorkDesk()
    let now = Date()
    func results(_ query: String, _ agents: [Agent] = []) -> [DeskItem] {
        DeskItem.results(DeskQuery(query), projects: settings.projects(from: agents), settings: settings, desk: desk).items
    }
    for query in ["list", "список", "all agents", "все агенты"] {
        let first = results(query).first
        try expectSearch(first?.id == "list" && first?.note == settings.shortcuts.list.display,
                         "The agent list and shortcut are missing from search for \(query)")
        guard case .list(.all) = first?.route else {
            return try expectSearch(false, "The agent list opened with a filter")
        }
    }
    func finished(_ id: String) -> Agent {
        var agent = Agent(id: id, vendor: .codex, title: id, state: .done, project: "Beacon")
        agent.lastAt = now.timeIntervalSince1970
        return agent
    }

    var pinned = finished("Lighthouse upgrade")
    pinned.state = .working
    let recent = finished("Pier repaint")
    let initial = finished("Mooring repair")
    var interrupted = finished("Stopped work")
    interrupted.interrupted = true
    var yesterday = finished("Previous day")
    yesterday.lastAt = Calendar.current.date(byAdding: .day, value: -1, to: now)!.timeIntervalSince1970
    var child = finished("Child session")
    child.parentId = recent.id
    let archive = [recent, initial, interrupted, yesterday, child]
    desk.sync(settings.projects(from: archive + [pinned]), settings: settings, now: now)
    pinned.state = .done
    desk.sync(settings.projects(from: archive + [pinned]), settings: settings, now: now)
    desk.save("s/" + pinned.id)
    desk.used("s/" + recent.id)
    desk.sync([], settings: settings, now: now)

    try expectSearch(results("lighthouse").map(\.id) == ["s/" + pinned.id],
                     "Search lost a pinned completion after it expired from the list")
    try expectSearch(results("pier").map(\.id) == ["s/" + recent.id],
                     "Search lost a recent completion already finished at startup")
    try expectSearch(results("mooring").isEmpty, "Unpinned archive leaked into ordinary search")
    try expectSearch(Set(results("done today").map(\.id)) == Set([pinned, recent, initial].map { "s/" + $0.id }),
                     "Today's search lost a startup completion or included a child, interruption, or previous day")
    try expectSearch(desk.day.completions.map(\.agentID) == [pinned.id], "Search changed the completion count")

    var resumed = pinned
    resumed.state = .working
    resumed.title = "Renamed lighthouse"
    let current = results("lighthouse", [resumed]).filter { $0.id == "s/" + pinned.id }
    try expectSearch(current.count == 1 && current.first?.name == resumed.title,
                     "An archived agent replaced or duplicated a current session")
    try expectSearch(!results("done today", [resumed]).contains { $0.id == "s/" + pinned.id },
                     "A resumed session still appeared as complete")
    settings.behavior.hiddenProjects = ["Beacon"]
    try expectSearch(results("done today").isEmpty && results("lighthouse").isEmpty,
                     "Search included an archive from a hidden project")
    settings.behavior.hiddenProjects = []
    settings.rows.showFinished = false
    try expectSearch(results("done today").isEmpty && results("lighthouse").isEmpty,
                     "Search ignored the preference to hide finished sessions")
    settings.rows.showFinished = true
}

@MainActor
private func checkRequestSearch(_ settings: AppSettings) throws {
    let desk = WorkDesk()
    let approval = Agent(id: "approval", vendor: .claude, title: "Harbor refactor", state: .waiting, project: "Breakwater",
                         ask: "borrowed neighboring preview", activity: "borrowed neighboring activity")
    let external = Agent(id: "external", vendor: .codex, title: "Terminal session", state: .waiting, project: "Quay",
                         ask: "select channel in terminal")
    let projects = settings.projects(from: [approval, external])
    var hooks = HookState()
    let shell = HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: approval.id,
                          tool: "Bash", toolUseID: "shell", detail: "swift test", full: "swift test --filter coastalHarbor")
    guard let question = HookEvent(vendor: .claude, payload: [
        "session_id": approval.id, "hook_event_name": "PermissionRequest", "tool_name": "AskUserQuestion",
        "tool_use_id": "question", "tool_input": ["questions": [
            ["question": "Which lighthouse should we survey?", "options": [["label": "North"]]],
            ["question": "When does the tide turn?", "options": [["label": "Morning"]]]
        ]]
    ]) else { fatalError("Invalid question fixture") }
    let plan = HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: approval.id,
                          tool: "ExitPlanMode", toolUseID: "plan", plan: "# Rebuild the pier\nSurvey the seafloor.", toolInput: "{}")
    _ = hooks.receive(plan, ticket: 4, now: 22)
    _ = hooks.receive(question, ticket: 8, now: 21)
    _ = hooks.receive(shell, ticket: 9, now: 20)
    hooks.delivery(8, .sent)
    hooks.delivery(4, .sent)
    hooks.delivery(4, .notDelivered)

    desk.save("new")
    desk.used("day")
    desk.save("r/8")
    desk.used("r/9")
    try expectSearch(desk.favorites == ["new"] && desk.recents == ["day"],
                     "A transient ticket was remembered as a durable favorite or recent")
    func results(_ query: String) -> [DeskItem] {
        DeskItem.results(DeskQuery(query), projects: projects, settings: settings, desk: desk, pending: hooks.pending).items
    }

    try expectSearch(results("").prefix(4).map(\.id) == ["r/9", "r/8", "new", "day"],
                     "Blank search failed to put waiting and sent requests in FIFO order ahead of favorites")
    try expectSearch(results("ждут меня").map(\.id) == ["r/9", "r/8", "s/external"],
                     "Waiting filter lost a live request or repeated it as a session")
    try expectSearch(results("waiting for me select channel").map(\.id) == ["s/external"],
                     "Search lost a prompt shown in the agent's own window")

    let counts = DeskItem.results(DeskQuery("ошибки Breakwater"), projects: projects, settings: settings,
                                  desk: desk, pending: hooks.pending).counts
    try expectSearch(counts == [.waiting: 2, .error: 1], "Filter counts lost the project, the second ticket or the active filter")
    let commands = results("waiting for me bash coastalharbor breakwater refactor")
    try expectSearch(commands.map(\.id) == ["r/9"] && commands.first?.name.contains("swift test") == true
                     && commands.first?.note.contains(approval.title) == true && commands.first?.note.contains(approval.project) == true,
                     "Search missed a command argument, tool, project or agent name")
    let questions = results("tide turn")
    guard questions.count == 1, case let .request(ask, agent) = questions.first?.route else {
        throw NSError(domain: "DeskSearchChecks", code: 2, userInfo: [NSLocalizedDescriptionKey: "Question search lost its exact request route"])
    }
    try expectSearch(ask.ticket == 8 && ask.event == question && agent.id == approval.id && agent.state == .waiting
                     && questions.first?.name.contains("lighthouse") == true,
                     "Question search pointed at another ticket or showed the wrong state")
    try expectSearch(results("borrowed neighboring").isEmpty && results("coastalharbor lighthouse").isEmpty,
                     "Search combined terms from different requests on the same agent")

    let failures = results("errors exitplanmode seafloor")
    guard failures.count == 1, case let .request(failed, owner) = failures.first?.route else {
        throw NSError(domain: "DeskSearchChecks", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed plan was absent from error search"])
    }
    try expectSearch(failed.ticket == 4 && failed.event == plan && owner.state == .error
                     && failures.first?.name.contains("Rebuild the pier") == true && results("waiting for me seafloor").isEmpty,
                     "Failed plan showed the wrong ticket, title or state")

    settings.behavior.claude = false
    try expectSearch(results("waiting for me").map(\.id) == ["s/external"] && results("errors").isEmpty,
                     "Hidden vendor's requests appeared in search")
    settings.behavior.claude = true
    settings.answerFromNotch = false
    try expectSearch(results("waiting for me borrowed").map(\.id) == ["s/approval"],
                     "Search lost the session route when answering from the notch was disabled")
    settings.answerFromNotch = true
    let patch = "*** Begin Patch\n*** Update File: Quay.swift\n*** Move to: HarborView.swift\n@@\n-origSnippet\n+freshSnippet\n*** End Patch"
    guard let change = HookEvent(vendor: .codex, payload: [
        "hook_event_name": "PermissionRequest", "session_id": external.id, "tool_name": "apply_patch",
        "tool_input": ["command": patch], "call_id": "move", "message": "freshSnippet"
    ]) else { fatalError("Invalid patch fixture") }
    _ = hooks.receive(change, ticket: 35, now: 23)
    try expectSearch(results("HarborView.swift Quay.swift").map(\.id) == ["r/35"],
                     "Search missed a renamed file")
    try expectSearch(results("origSnippet").isEmpty && results("freshSnippet").isEmpty,
                     "Patch contents appeared in search")
    for (ticket, command) in [(37, "rm -rf build other"), (36, "rm -rf build")] {
        let event = HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: approval.id,
                              tool: "Bash", toolUseID: String(ticket), detail: command)
        _ = hooks.receive(event, ticket: ticket, now: ticket == 37 ? 30 : 31)
    }
    let risk = DeskItem.results(DeskQuery("rm -rf build"), projects: projects, settings: settings,
                                desk: desk, pending: hooks.pending)
    try expectSearch(risk.highRisk.map(\.id) == ["r/37", "r/36"] && risk.items.first?.id == "r/37",
                     "An exact title match pushed a newer request ahead of an older risk")
    let raw = patch.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n"
    let formatted = ProposedChangeView.markedPatch(raw, theme: .of(.pixel))
    try expectSearch(String(formatted.characters).utf8.elementsEqual(raw.utf8) && formatted.runs.count > 2,
                     "Highlighting changed the source, discarded a final newline or lost the distinction between additions and removals")
}
