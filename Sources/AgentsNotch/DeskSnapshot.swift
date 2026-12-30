import AppKit
import SwiftUI
import NotchCore

extension Snapshot {
    /// Render the actual search, inspector and card from a local, disposable conversation.
    static func runDesk(to file: String, theme: ThemeID, scene: String) -> Bool {
        guard let scratch = ScratchDefaults("desk-snapshot") else { return false }
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID().uuidString).jsonl")
        defer { scratch.remove(); try? FileManager.default.removeItem(at: log) }
        let settings = AppSettings(defaults: scratch.defaults)
        settings.apply(.everything)
        settings.theme = theme
        settings.sounds = false
        let store = Store(settings: settings)
        let model = DeskState()
        if scene == "recheck" || scene == "recheck-file" || scene == "rerun" {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                let multiple = scene == "rerun"
                // This sample has a fixed time of day. A live duration would depend on the capture clock.
                if multiple, let clock = settings.card.blocks.firstIndex(where: { $0.part == .modelTime }) {
                    settings.card.blocks[clock].enabled = false
                }
                let agents = try multiple ? DeskReviewSample.loadMultiple(store, folder: folder)
                                          : DeskReviewSample.load(store, folder: folder)
                func sampleEdit() -> LaterEdit? { store.desk.laterEdits.first { !multiple || $0.rerun != nil } }
                let end = Date().addingTimeInterval(2)
                while sampleEdit() == nil && Date() < end {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                }
                guard let edit = sampleEdit() else { return false }
                model.page = .signals
                if multiple { model.inspect(agents[2], focus: .rerun(edit)) }
                else if scene == "recheck" { model.inspect(agents[0], focus: .test(edit)) }
                else { model.inspect(agents[1], focus: .file(edit.file)) }
                let view = DeskView(store: store, model: model, choose: { _ in }, close: {})
                    .environmentObject(settings).environment(\.themeSnapshot, true)
                return host(view, size: NSSize(width: DeskView.splitWidth, height: 564), to: URL(fileURLWithPath: file))
            } catch { return false }
        }
        let folder = "/Projects/atlas/ios"
        let prompt = Loc.t("Let people download a map before a trip. Check that the route still opens in airplane mode.",
                           "Дай скачать карту до поездки. Проверь, что маршрут открывается и в авиарежиме.")
        let step = Loc.t("Test offline routing", "Проверить маршруты без сети")
        let rows: [[String: Any]] = [
            ["type": "user", "message": ["content": prompt]],
            ["type": "assistant", "cwd": folder, "message": ["content": [
                ["type": "tool_use", "name": "TodoWrite", "id": "plan",
                 "input": ["todos": [["content": Loc.t("Cache map tiles", "Сохранить карту на устройстве"), "status": "completed"],
                                     ["content": step, "status": "in_progress"]]]],
                ["type": "tool_use", "name": "Edit", "id": "edit",
                 "input": ["file_path": folder + "/Routes/OfflineStore.swift", "old_string": "nil", "new_string": "cache.route(id)"]]
            ]]]
        ]
        do {
            var data = Data()
            for row in rows { data.append(try JSONSerialization.data(withJSONObject: row)); data.append(10) }
            try data.write(to: log, options: .withoutOverwriting)
        } catch { return false }
        let agents = [
            Agent(id: "offline", vendor: .claude, title: Loc.t("Offline maps", "Карты без интернета"), model: "opus",
                  state: .working, project: "Atlas", cwd: folder, logPath: log.path, branch: "feat/offline"),
            Agent(id: "tiles", vendor: .codex, title: Loc.t("Tile cache", "Кэш карты"), state: .working, project: "Atlas"),
            Agent(id: "media", vendor: .claude, title: Loc.t("Video uploads", "Загрузка видео"), state: .working, project: "Studio"),
            Agent(id: "search", vendor: .codex, title: Loc.t("Place search", "Поиск мест"), state: .working, project: "Atlas"),
            Agent(id: "api", vendor: .codex, title: "GET /places", state: .error, project: "Atlas")
        ]
        var question = Fixtures.asks("question")[0]
        question.sessionId = "media"
        guard let edit = HookEvent(vendor: .claude, payload: [
            "session_id": "offline", "cwd": folder, "hook_event_name": "PermissionRequest",
            "tool_name": "Edit", "tool_use_id": "source",
            "tool_input": ["file_path": "Routes/OfflineStore.swift", "old_string": "return api.route(id)",
                           "new_string": "return cache[id] ?? api.route(id)"]
        ]) else { return false }
        let colliding = ["collision", "compare", "divide"].contains(scene)
        let patch = colliding
            ? "*** Begin Patch\n*** Update File: \(folder)/Routes/OfflineStore.swift\n@@\n-return api.route(id)\n+return tiles.cachedRoute(id)\n*** End Patch"
            : "*** Begin Patch\n*** Update File: Cache/TileStore.swift\n@@\n-let ttl = 60\n+let ttl = 3600\n*** End Patch"
        guard let codex = HookEvent(vendor: .codex, payload: [
            "session_id": "tiles", "cwd": folder, "hook_event_name": "PermissionRequest",
            "tool_name": "apply_patch", "call_id": "patch", "tool_input": ["command": patch]
        ]) else { return false }
        var asks = [
            HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: "offline", cwd: folder,
                      tool: "Bash", toolUseID: "build", detail: "swift build --target Maps"),
            HookEvent(vendor: .codex, name: "PermissionRequest", sessionId: "tiles", tool: "shell",
                      toolUseID: "clean", detail: "rm -rf .build/tiles"),
            scene == "patch" ? codex : edit,
            HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: "offline", cwd: folder,
                      tool: "Bash", toolUseID: "test", detail: "swift test --filter OfflineRouteTests"),
            question
        ]
        if colliding { asks[1] = codex }
        store.useFixture(agents, asks: scene == "day" ? [] : scene == "session" ? asks.filter { $0.sessionId != "offline" } : asks)
        model.query = DeskQuery.Filter.waiting.label
        var width = DeskView.splitWidth
        switch scene {
        case "privacy", "privacy-widget":
            settings.presentationMode = true
            if scene == "privacy-widget" {
                let view = DesktopWidgetView(store: store, model: WidgetModel()).environmentObject(settings)
                    .environmentObject(store.usage).environment(\.themeSnapshot, true)
                return host(view, to: URL(fileURLWithPath: file))
            }
            let view = PanelView(store: store).environmentObject(settings).environmentObject(store.usage)
                .environment(\.themeSnapshot, true)
            return host(view, to: URL(fileURLWithPath: file))
        case "day":
            let start = Date().addingTimeInterval(-3600)
            store.useFixture(agents)
            store.desk.sync(store.projects, settings: settings, now: start)
            var finished = agents
            for index in [0, 2, 1, 3] {
                finished[index].state = .done
                store.useFixture(finished)
                store.desk.sync(store.projects, settings: settings, now: start.addingTimeInterval(Double(finished.filter { $0.state == .done }.count * 750)))
            }
            width = DeskView.listWidth
            model.page = .day
        case "list": width = DeskView.listWidth
        case "session": model.query = "Atlas"; model.cursor = "s/offline"; model.inspect(agents[0])
        case "question", "request", "compact", "recap", "command", "risk", "patch", "collision", "denial", "compare", "divide":
            if scene == "compact" { width = DeskView.listWidth }
            if scene == "recap" { model.page = .recap }
            let index = ["question": 4, "command": 3, "risk": 1][scene] ?? 2
            let ask = store.hooks.pending[index]
            guard let owner = agents.first(where: { $0.id == ask.event.agentKey }) else { return false }
            model.cursor = "r/\(ask.ticket)"
            model.inspect(ask, agent: owner)
            model.explaining = scene == "denial" || scene == "divide"
        default: return false
        }
        let view = DeskView(store: store, model: model, choose: { _ in }, close: {})
            .environmentObject(settings).environment(\.themeSnapshot, true)
            .environment(\.snapshotComparison, scene == "compare" || scene == "divide")
        return host(view, size: NSSize(width: width, height: 564), to: URL(fileURLWithPath: file), settle: 0.7)
    }
}
