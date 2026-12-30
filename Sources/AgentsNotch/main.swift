import AppKit
import Combine
import NotchCore

/// Flags: `--fixture <scene>` shows a made-up scene instead of the real logs, `--cramped` forces the one-summary wing,
/// `--snapshot-card <png> [--card-tab prompts] [--card-log <jsonl>]` draws the agent card on one tab, from a real log if given, `--open-list` opens the list on start, `--open-prompts` the prompt picker, `--snapshot <dir>` writes PNGs of every scene and quits,
/// `--install-hooks` / `--uninstall-hooks` edit the Claude Code, Codex and ZCode hook files and quit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    var notch: NotchController?
    var watcher: MenuWatcher?
    var keys: HotKeys?
    var picker: PromptPicker?
    var deskWindow: DeskWindow?
    var room: RoomWallpaper?
    var saverFeed: RoomSaverFeed?
    private var roomSub: AnyCancellable?
    private var privacySub: AnyCancellable?
    var widget: DesktopWidget?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--export-mobile-snapshot") {
            guard args.count == 3, i == 1, args[2].hasPrefix("/") else { exit(64) }
            let file = URL(fileURLWithPath: args[2])
            Task {
                do {
                    try await MobilePublish.exportLocal(to: file, filter: store.settings.listFilter)
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("Unable to export a local snapshot.\n".utf8))
                    exit(1)
                }
            }
            return
        }
        if let i = args.firstIndex(of: "--snapshot-honest-done"), i + 1 < args.count {
            exit(Snapshot.runHonestDone(into: args[i + 1]) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--snapshot-toast"), i + 1 < args.count {
            exit(Snapshot.runToast(into: args[i + 1]) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--snapshot-delivery"), i + 1 < args.count {
            exit(Snapshot.runDelivery(into: args[i + 1]) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--snapshot-themes"), i + 1 < args.count {
            exit(Snapshot.runThemes(into: args[i + 1]) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--snapshot-widget"), i + 1 < args.count {
            exit(Snapshot.runWidget(into: args[i + 1]) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--snapshot-desk"), i + 1 < args.count {
            func option(_ flag: String) -> String? {
                args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
            }
            guard let theme = ThemeID(rawValue: option("--theme") ?? "terminal") else { exit(1) }
            exit(Snapshot.runDesk(to: args[i + 1], theme: theme, scene: option("--desk-scene") ?? "request") ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--snapshot-card"), i + 1 < args.count {
            let tab = args.firstIndex(of: "--card-tab").flatMap { $0 + 1 < args.count ? CardTab(rawValue: args[$0 + 1]) : nil }
            let log = args.firstIndex(of: "--card-log").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
            exit(Snapshot.runCard(to: args[i + 1], tab: tab ?? .done, log: log) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--snapshot-usage"), i + 1 < args.count {
            exit(Snapshot.runUsage(to: args[i + 1]) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--snapshot-settings"), i + 1 < args.count {
            exit(Snapshot.runSettings(to: args[i + 1]) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--snapshot-prompts"), i + 1 < args.count {
            exit(Snapshot.runPrompts(to: args[i + 1]) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--snapshot-marks"), i + 1 < args.count {
            exit(Snapshot.runMarks(to: args[i + 1]) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--snapshot-live"), i + 1 < args.count {
            Task { await Snapshot.runLive(to: args[i + 1]); NSApp.terminate(nil) }
            return
        }
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            Snapshot.run(into: args[i + 1])
            NSApp.terminate(nil)
            return
        }
        if args.contains("--install-hooks") || args.contains("--uninstall-hooks") {
            exit(Self.editHooks(install: args.contains("--install-hooks")))
        }
        let inst = HookInstaller()
        if Vendor.allCases.contains(where: { inst.hasManagedHook($0) }) {
            try? inst.placeHelper(from: AppActions.bundledHelper, app: AppActions.appExecutable)
        }
        if let i = args.firstIndex(of: "--fixture"), i + 1 < args.count, let scene = Fixtures.agents(args[i + 1]) {
            store.useFixture(scene, asks: Fixtures.asks(args[i + 1]))
        } else {
            store.start()
            store.desk.start(store)
            MobileSharing.shared.attach(store)
        }
        store.forceCramped = args.contains("--cramped")
        if UpdateLaunchPolicy.shouldStart(arguments: args) {
            AppUpdates.shared.start()
        }
        KeepAwakeModel.shared.startMonitoring()
        let notch = NotchController(store: store)
        self.notch = notch
        widget = DesktopWidget(store: store)
        store.onNewAsk = { [weak self, weak notch] in
            // The recap badge shows new requests without interrupting an answer or clearing a search.
            if !AppSettings.shared.presentationMode, AppSettings.shared.behavior.openOnRequest, self?.deskWindow?.isVisible != true {
                self?.picker?.close()
                notch?.showList()
            }
        }
        // A hotkey that cannot answer yet opens the list, so the request gets seen first.
        let answer: @MainActor (HookDecision) -> Void = { [weak self, weak notch] d in
            guard let self, !self.store.settings.presentationMode, !self.store.hooks.pending.isEmpty else { return }
            // The search inspector has explicit controls. Never route a shortcut to a different FIFO ticket.
            if self.deskWindow?.inspectingRequest == true { return }
            if self.deskWindow?.isVisible == true || self.picker?.isVisible == true {
                self.deskWindow?.close()
                self.picker?.close()
            } else if self.store.decideByHotkey(d) { return }
            notch?.showList()
        }
        SkillStore.shared.projects = { [store] in store.agents.compactMap(\.cwd) }
        let picker = PromptPicker()
        self.picker = picker
        picker.onClose = { [weak store] in
            // Count time from when the request becomes visible again, including dismissal with Esc.
            if store?.listShownAt != nil { store?.listShownAt = Date().timeIntervalSince1970 }
        }
        notch.onPrompts = { [weak picker] in picker?.show() }
        let deskWindow = DeskWindow(store: store, notch: notch)
        self.deskWindow = deskWindow
        notch.onReminder = { [weak deskWindow, weak picker] id in
            picker?.close()
            deskWindow?.inspectReminder(id)
        }
        notch.onDesk = { [weak deskWindow, weak picker] page, awaySince in
            picker?.close()
            deskWindow?.show(page, awaySince: awaySince)
        }
        keys = HotKeys(allow: { answer(.allow) }, deny: { answer(.deny) }, list: { [weak notch, weak deskWindow] in
            deskWindow?.close()
            notch?.toggleList()
        }, vault: { [weak picker, weak deskWindow] in
            guard !AppSettings.shared.presentationMode else { return }
            deskWindow?.close()
            picker?.toggle()
        }, commands: { [weak store, weak notch, weak deskWindow] in
            guard deskWindow?.isVisible != true else { deskWindow?.close(); return }
            guard let store, !store.settings.presentationMode else { notch?.toggleList(); return }
            let since = store.desk.returnSince()
            notch?.openDesk(since == nil ? .search : .recap, awaySince: since)
        })
        watcher = MenuWatcher(store: store) { [weak notch] in notch?.fullWingLeft }
        if args.contains("--open-list") { notch.showList() }
        if args.contains("--open-prompts") { picker.show() }
        RoomProjects.shared.source = { [store] in store.shown.map(\.project) }
        let room = RoomWallpaper(store: store)
        self.room = room
        let saverFeed = RoomSaverFeed(store: store)
        self.saverFeed = saverFeed
        privacySub = store.settings.$presentationMode.removeDuplicates().sink { [weak self] enabled in
            guard let self else { return }
            if enabled {
                MobileSharing.shared.closeSettings()
                self.deskWindow?.conceal()
                self.picker?.close()
                SettingsWindow.shared.conceal()
                JumpToast.conceal()
                self.room?.stop()
                self.saverFeed?.stop()
            } else {
                self.saverFeed?.start()
            }
        }
        roomSub = store.settings.$roomWallpaper.combineLatest(store.settings.$presentationMode)
            .receive(on: RunLoop.main).sink { on, masked in
                if !masked && (on || args.contains("--room")) { room.start() } else { room.stop() }
            }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MobileSharing.shared.stop()
        PromptStore.shared.flush()
        saverFeed?.stop()
    }

    private static func editHooks(install: Bool) -> Int32 {
        let inst = HookInstaller()
        do {
            if install { try inst.placeHelper(from: AppActions.bundledHelper, app: AppActions.appExecutable) }
            let status = inst.editHooks(install: install)
            if install && status == 0 { print(AppActions.codexTrustNote) }
            return status
        } catch {
            FileHandle.standardError.write(Data("hooks: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
