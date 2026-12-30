import AppKit
import Combine
import ServiceManagement
import SwiftUI
import NotchCore

/// Draws the wing left of the notch (or a menu bar item on a screen without one) and the list panel below it.
@MainActor
final class NotchController {
    private let store: Store
    private let wingPanel = NotchController.makePanel()
    private let listPanel = NotchController.makePanel()
    private let listActivity = SurfaceActivity()
    private let island = IslandPanel()
    private lazy var hover = NotchHover { [weak self] inside in
        self?.island.hover(inside) { [weak self] in self?.updatePreview() }
    }
    private var wingSignal = WingSignal()
    private lazy var cardPanel = CardPanel(store: store, list: listPanel) { [weak self] in self?.hideList() }
    private let wingHost: ClickHost
    private var statusItem: NSStatusItem?
    private var searching = false
    private var listHeight: CGFloat = 200
    private var outsideMonitor: Any?
    private var settingsShortcut: SettingsListShortcut?
    private var bag: Set<AnyCancellable> = []
    /// Opens the prompt picker; set by the app delegate.
    var onPrompts: () -> Void = {}
    var onDesk: (DeskPage, Date?) -> Void = { _, _ in }
    var onReminder: (AttentionReminder) -> Void = { _ in }

    init(store: Store) {
        self.store = store
        wingHost = ClickHost(rootView: AnyView(EmptyView()))
        wingHost.onClick = { [weak self] in self?.toggleList() }
        wingHost.onRightClick = { [weak self] event in self?.showMenu(event) }
        wingHost.onHover = { [weak self] inside in self?.hover.wingChanged(inside) }
        listPanel.hasShadow = true
        let actions = PanelActions(focusSearch: { [weak self] active in
            guard let self else { return }
            self.searching = active
            self.listPanel.wantsKey = active || self.store.hooks.pending.contains(where: \.needsTyping)
            if active { self.listPanel.makeKey() }
            else if !self.listPanel.wantsKey { self.listPanel.resignKey() }
        }, openSettings: { [weak self] section in
            self?.hideList()
            if let section { SettingsWindow.shared.open(section) }
            else { SettingsWindow.shared.show() }
        }, openPrompts: { [weak self] in
            self?.hideList()
            self?.onPrompts()
        }, openDesk: { [weak self] page in
            self?.openDesk(page)
        })
        let list = NSHostingView(rootView: ActiveSurface(activity: listActivity) {
            PanelView(store: store, actions: actions) { [weak self] h in self?.resizeList(h) }
                .environmentObject(store.settings).environmentObject(store.usage)
        })
        list.sizingOptions = [] // resizeList sizes the panel; see DesktopWidget.makePanel
        listPanel.contentView = list
        store.finisher.onNotice = { [weak self] n in self?.showToast(n) }
        store.onAttentionReminder = { [weak self] in self?.showReminder($0) ?? false }
        store.jumpScreen = { [weak self] in
            guard let self else { return nil }
            return self.notchScreen ?? self.statusItem?.button?.window?.screen ?? self.listPanel.screen
        }
        _ = cardPanel
        store.settings.$presentationMode.dropFirst().removeDuplicates().sink { [weak self] enabled in
            guard let self else { return }
            self.dismissIsland()
            self.cardPanel.close()
            self.searching = false
            self.store.showingShortcut(for: nil)
            self.store.listShownAt = enabled || !self.listPanel.isVisible ? nil : Date().timeIntervalSince1970
            if enabled { self.settingsShortcut = nil }
            else if self.listPanel.isVisible { self.settingsShortcut = SettingsListShortcut(panel: self.listPanel) }
        }.store(in: &bag)
        store.objectWillChange.merge(with: store.settings.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.render() }
            .store(in: &bag)
        store.$hooks.map(\.pending).removeDuplicates()
            .sink { [weak self] pending in
                guard let self, let color = self.wingSignal.update(pending), !self.store.settings.presentationMode else { return }
                self.wingHost.pulse(color)
            }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                self?.dismissIsland()
                self?.hover.track(.disabled)
                self?.render()
            }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .sink { [weak self] _ in self?.dismissIsland() }
            .store(in: &bag)
        render()
    }

    // MARK: geometry

    /// The built-in screen with a camera housing, if any.
    var notchScreen: NSScreen? {
        NSScreen.screens.first { $0.auxiliaryTopLeftArea != nil && $0.auxiliaryTopRightArea != nil && $0.safeAreaInsets.top > 0 }
    }

    var notchAnchor: NotchAnchor? {
        guard let s = notchScreen, let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea else { return nil }
        return NotchAnchor(screen: s.frame, leftArea: left, rightArea: right, height: s.safeAreaInsets.top)
    }

    private func render() {
        let projects = store.projects
        store.activity.update(projects, settings: store.settings)
        store.desk.sync(projects, settings: store.settings)
        let layout = Wing.configuredLayout(projects, cramped: store.forceCramped || store.menuCramped, prefs: store.settings.wingDisplay)
        let masked = store.settings.presentationMode
        let view = Group {
            if masked { PrivateWing(counts: PrivacyCounts(store)) }
            else { WingView(layout: layout) }
        }.environmentObject(store.settings)
        let preview = !masked && store.settings.islandPreview && !layout.groups.isEmpty
        if let a = notchAnchor {
            if statusItem != nil { wingHost.removeFromSuperview() }
            statusItem.map { NSStatusBar.system.removeStatusItem($0) }
            statusItem = nil
            let frame = wingHost.fitWing(view, to: a)
            if wingPanel.contentView !== wingHost { wingPanel.contentView = wingHost }
            wingPanel.setFrame(frame, display: true)
            wingPanel.orderFrontRegardless()
            hover.track(preview ? .notch(wing: wingPanel.frame, rightEdge: a.right) : .disabled)
        } else {
            hover.track(preview ? .statusItem : .disabled)
            wingPanel.orderOut(nil)
            if wingPanel.contentView === wingHost { wingPanel.contentView = nil }
            if statusItem == nil { statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) }
            wingHost.fitStatusItem(view)
            let w = wingHost.fittingSize.width
            statusItem?.length = w
            if let button = statusItem?.button, wingHost.superview !== button {
                wingHost.removeFromSuperview()
                button.addSubview(wingHost)
            }
            wingHost.frame = NSRect(x: 0, y: 0, width: w, height: 22)
        }
        listPanel.wantsKey = !masked && (searching || store.hooks.pending.contains(where: \.needsTyping))
        if listPanel.isVisible { placeList() }
        if island.isPreviewing { updatePreview() }
        if !store.settings.finishToast && island.isFinishing { dismissIsland() }
        if let reminder = island.reminder, reminder.resolve(in: store) == nil { dismissIsland() }
    }

    func dismissIsland() {
        island.dismiss()
    }

    private var islandAnchor: IslandAnchor? {
        guard !store.settings.presentationMode, !listPanel.isVisible, !JumpToast.isShowing,
              !NSApp.windows.contains(where: { $0.isVisible && $0 is KeyPanel && $0.level > wingPanel.level }) else { return nil }
        if let a = notchAnchor {
            let left = wingPanel.frame.minX
            return IslandAnchor(screen: a.screen, top: wingPanel.frame.minY,
                                center: (left + a.right) / 2, bridge: a.right - left - 30)
        }
        guard let button = statusItem?.button, let window = button.window, let screen = window.screen else { return nil }
        let item = window.convertToScreen(button.convert(button.bounds, to: nil))
        return IslandAnchor(screen: screen.frame, top: item.minY - 5, center: item.midX, bridge: 0)
    }

    private func updatePreview() {
        guard hover.checkPointer() else { return }
        guard store.settings.islandPreview, let anchor = islandAnchor,
              let summary = IslandSummary(agents: PanelActivity.visible(store.deskProjects, hideChildren: store.settings.rows.subagentTree == .hidden),
                                          useBranch: store.settings.rows.titleSource == .branch && store.settings.rowPartShown(.branch))
        else { dismissIsland(); return }
        island.preview(summary, at: anchor, settings: store.settings)
    }

    private func showToast(_ n: FinishNotice) {
        guard store.settings.finishToast, !store.settings.presentationMode else { return }
        wingHost.pulse(.systemMint)
        guard let anchor = islandAnchor else { return }
        island.report(n, at: anchor, settings: store.settings) { [weak self] in
            self?.showList()
            if n.count == 1 { self?.store.select(n.agent) }
        }
    }

    private func showReminder(_ id: AttentionReminder) -> Bool {
        guard !island.isReporting, let anchor = islandAnchor,
              let agent = id.resolve(in: store)?.agent else { return false }
        let shown = island.remind(id, agent: agent, at: anchor, settings: store.settings) { [weak self] in
            guard let self, id.resolve(in: self.store) != nil else { return }
            self.onReminder(id)
        }
        if shown { wingHost.pulse(.systemOrange) }
        return shown
    }

    /// Where the wing's left edge would sit if it were drawn in full: MenuWatcher keeps the menu clear of it.
    var fullWingLeft: CGFloat? {
        guard let a = notchAnchor else { return nil }
        return a.x - CGFloat(Wing.configuredWidth(store.fullLayout.groups, prefs: store.settings.wingDisplay)) - 26
    }

    // MARK: list panel

    func openDesk(_ page: DeskPage, awaySince: Date? = nil) {
        guard !store.settings.presentationMode else { showList(); return }
        dismissIsland()
        hideList()
        onDesk(page, awaySince)
    }

    func visit(_ destination: DeskDestination) {
        showList()
        guard !store.settings.presentationMode else { return }
        store.destination = destination
    }

    func toggleList() {
        listPanel.isVisible ? hideList() : showList()
    }

    func showList() {
        dismissIsland()
        store.listJump &+= 1
        if listPanel.isVisible { return }
        KeepAwakeModel.shared.refresh()
        placeList()
        listActivity.setActive(true)
        listPanel.orderFrontRegardless()
        SoundPlayer.shared.play(.listOpened, settings: store.settings)
        if !store.settings.presentationMode {
            settingsShortcut = SettingsListShortcut(panel: listPanel)
            store.listShownAt = Date().timeIntervalSince1970
        }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideList() }
        }
    }

    private func hideList() {
        guard listPanel.isVisible else { return }
        listPanel.orderOut(nil)
        listActivity.setActive(false)
        SoundPlayer.shared.play(.listClosed, settings: store.settings)
        cardPanel.close()
        store.selected = nil
        settingsShortcut = nil
        store.listShownAt = nil
        if let m = outsideMonitor { NSEvent.removeMonitor(m) }
        outsideMonitor = nil
    }

    private func resizeList(_ contentHeight: CGFloat) {
        listHeight = min(max(contentHeight, 40), 650)
        if listPanel.isVisible { placeList() }
    }

    private func placeList() {
        let width = PanelView.width
        let anchor: NSRect = {
            if let a = notchAnchor { return NSRect(x: a.x, y: a.top - a.height, width: 0, height: a.height) }
            if let b = statusItem?.button, let w = b.window { return w.convertToScreen(b.convert(b.bounds, to: nil)) }
            return NSRect(x: 400, y: 800, width: 0, height: 0)
        }()
        let screen = NSScreen.screens.first { $0.frame.contains(anchor.origin) } ?? NSScreen.main
        var x = anchor.maxX - width + 40
        if let f = screen?.visibleFrame { x = min(max(x, f.minX + 8), f.maxX - width - 8) }
        let available = screen.map { anchor.minY - $0.visibleFrame.minY - 14 } ?? listHeight
        let height = min(listHeight, max(40, available))
        listPanel.setFrame(NSRect(x: x, y: anchor.minY - 6 - height, width: width, height: height), display: true)
        cardPanel.place(nextTo: listPanel)
    }

    // MARK: menu

    private func showMenu(_ event: NSEvent) {
        dismissIsland()
        let menu = NSMenu()
        let actions = AppActions.shared
        func item(_ title: String, _ action: Selector, on: Bool? = nil, enabled: Bool = true, tag: Int = 0) {
            let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            i.target = actions
            i.tag = tag
            i.isEnabled = enabled
            if let on { i.state = on ? .on : .off }
        }
        let masked = store.settings.presentationMode
        let privacy = menu.addItem(withTitle: masked ? ScreenPrivacy.reveal : ScreenPrivacy.enable,
                                   action: #selector(MenuAction.run), keyEquivalent: "")
        let toggle = MenuAction { [weak self] in self?.store.settings.presentationMode.toggle() }
        privacy.image = NSImage(systemSymbolName: masked ? "eye" : "eye.slash", accessibilityDescription: nil)
        privacy.target = toggle
        privacy.representedObject = toggle
        menu.addItem(.separator())
        if masked {
            menu.addItem(withTitle: Loc.t("Quit", "Выйти"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            NSMenu.popUpContextMenu(menu, with: event, for: wingHost)
            return
        }
        let settingsItem = menu.addItem(withTitle: SettingsText.window, action: #selector(SettingsWindow.show), keyEquivalent: ",")
        settingsItem.target = SettingsWindow.shared
        settingsItem.keyEquivalentModifierMask = .command
        let prompts = NSMenuItem(title: PromptText.menu + "  " + store.settings.shortcuts.vault.display, action: #selector(MenuAction.run), keyEquivalent: "")
        let run = MenuAction { [weak self] in self?.onPrompts() }
        prompts.target = run
        prompts.representedObject = run
        menu.addItem(prompts)
        let commands = NSMenuItem(title: SettingsText.name("commands.key") + "  " + store.settings.shortcuts.commands.display,
                                  action: #selector(MenuAction.run), keyEquivalent: "")
        let go = MenuAction { [weak self] in self?.openDesk(.search) }
        commands.target = go
        commands.representedObject = go
        menu.addItem(commands)
        let updateItem = menu.addItem(withTitle: UpdateText.check, action: #selector(AppUpdates.checkForUpdates(_:)), keyEquivalent: "")
        updateItem.target = AppUpdates.shared
        let inst = HookInstaller()
        item(inst.isInstalled(.claude) ? Loc.t("Claude Code hooks installed — remove", "Хуки Claude Code установлены — удалить")
             : Loc.t("Install Claude Code hooks", "Установить хуки Claude Code"),
             #selector(AppActions.toggleHooks(_:)), tag: 0)
        item(inst.isInstalled(.codex) ? Loc.t("Codex hooks installed — remove", "Хуки Codex установлены — удалить")
             : Loc.t("Install Codex hooks", "Установить хуки Codex"),
             #selector(AppActions.toggleHooks(_:)), tag: 1)
        // ZCode is not on every Mac: the item appears once it is.
        if inst.zcodeInstalled() {
            item(inst.isInstalled(.glm) ? Loc.t("ZCode hooks installed — remove", "Хуки ZCode установлены — удалить")
                 : Loc.t("Install ZCode hooks", "Установить хуки ZCode"),
                 #selector(AppActions.toggleHooks(_:)), tag: 2)
        }
        item(Loc.t("Answer requests from the notch", "Решать запросы из чёлки"), #selector(AppActions.toggleAnswer), on: AppSettings.shared.answerFromNotch)
        item(Loc.t("Event sounds", "Звуки событий"), #selector(AppActions.toggleSounds), on: AppSettings.shared.sounds)
        item(ToastText.menu, #selector(AppActions.toggleFinishToast), on: AppSettings.shared.finishToast)
        item(Loc.t("Agents' house on the desktop", "Дом агентов на рабочем столе"), #selector(AppActions.toggleRoom), on: AppSettings.shared.roomWallpaper)
        let widgetItem = NSMenuItem(title: WidgetMenuText.title, action: #selector(MenuAction.run), keyEquivalent: "")
        let toggleWidget = MenuAction { AppSettings.shared.widget.enabled.toggle() }
        widgetItem.target = toggleWidget
        widgetItem.representedObject = toggleWidget
        widgetItem.state = AppSettings.shared.widget.enabled ? .on : .off
        menu.addItem(widgetItem)
        menu.addItem(.separator())
        item(Loc.t("Open at login", "Открывать при входе в систему"), #selector(AppActions.toggleLogin), on: SMAppService.mainApp.status == .enabled)
        item(AXIsProcessTrusted() ? Loc.t("Shrinking for menus is on", "Сжатие по меню включено")
             : Loc.t("Shrink when the menu reaches the notch…", "Сжимать, когда меню доходит до чёлки…"),
             #selector(AppActions.askAccessibility), enabled: !AXIsProcessTrusted())
        menu.addItem(.separator())
        menu.addItem(withTitle: Loc.t("Quit", "Выйти"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSMenu.popUpContextMenu(menu, with: event, for: wingHost)
    }

    private static func makePanel() -> KeyPanel {
        let p = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        return p
    }
}

/// A hosting view that takes every click itself instead of passing it to SwiftUI.
final class ClickHost: NSHostingView<AnyView> {
    private var camera: NotchAnchor?

    /// One mouse target from the first mark to the far side of the camera.
    func fitWing(_ wing: some View, to notch: NotchAnchor) -> NSRect {
        camera = notch
        // The wing already has a trailing margin. Let six points of it tuck under the camera.
        let padding = max(0, notch.panelRight - notch.x.rounded(.down) - 6)
        rootView = AnyView(wing
            .padding(.trailing, padding)
            .frame(height: notch.height)
            .background(UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
                .fill(.black).padding(.trailing, notch.rightInset)))
        let width = fittingSize.width
        return NSRect(x: notch.panelRight - width, y: notch.top - notch.height, width: width, height: notch.height)
    }

    func fitStatusItem(_ wing: some View) {
        camera = nil
        rootView = AnyView(wing.frame(height: 22))
    }

    var visibleWingWidth: CGFloat {
        guard let camera else { return bounds.width }
        return max(0, bounds.width - (camera.panelRight - camera.x))
    }

    var onHover: (Bool) -> Void = { _ in }
    private lazy var hoverArea = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                                owner: self, userInfo: nil)

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(hoverArea) { addTrackingArea(hoverArea) }
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === hoverArea { onHover(true) } else { super.mouseEntered(with: event) }
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === hoverArea { onHover(false) } else { super.mouseExited(with: event) }
    }

    var onClick: () -> Void = {}
    var onRightClick: (NSEvent) -> Void = { _ in }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let camera else { return frame.contains(point) ? self : nil }
        let edge = frame.maxX - camera.rightInset
        return point.x >= frame.minX && point.x < edge && point.y >= frame.minY && point.y <= frame.maxY ? self : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        event.modifierFlags.contains(.control) ? onRightClick(event) : onClick()
    }
    override func rightMouseDown(with event: NSEvent) { onRightClick(event) }
}

@MainActor
final class AppActions: NSObject {
    static let shared = AppActions()

    @objc func askAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Straight to Privacy & Security → Accessibility: the place to fix a switch that is on for an older build.
    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func toggleHooks(_ sender: NSMenuItem) {
        // The menu tags are the vendors' order; anything else is Claude's item.
        let vendor = Vendor.allCases.indices.contains(sender.tag) ? Vendor.allCases[sender.tag] : .claude
        let inst = HookInstaller()
        do {
            if inst.isInstalled(vendor) {
                try inst.uninstall(vendor)
                SoundPlayer.shared.play(.disconnected)
            } else {
                try inst.placeHelper(from: Self.bundledHelper, app: Self.appExecutable)
                try inst.install(vendor)
                SoundPlayer.shared.play(.connected)
                if vendor == .codex {
                    let path = CardFormat.path(inst.file(vendor).path, cwd: nil, home: inst.home.path)
                    Self.say(Loc.t("Codex hooks written to \(path)", "Хуки Codex записаны в \(path)"), Self.codexTrustNote)
                }
                if vendor == .glm {
                    let path = CardFormat.path(inst.file(vendor).path, cwd: nil, home: inst.home.path)
                    Self.say(Loc.t("ZCode hooks written to \(path)", "Хуки ZCode записаны в \(path)"), Self.zcodeHooksNote)
                }
            }
        } catch {
            SoundPlayer.shared.play(.operationFailed)
            Self.say(Loc.t("Could not change the hooks", "Не получилось изменить хуки"), error.localizedDescription)
        }
    }

    @objc func toggleAnswer() { AppSettings.shared.answerFromNotch.toggle() }
    @objc func toggleSounds() { AppSettings.shared.sounds.toggle() }

    @objc func toggleRoom() { AppSettings.shared.roomWallpaper.toggle() }

    @objc func toggleLogin() {
        let s = SMAppService.mainApp
        do {
            if s.status == .enabled { try s.unregister() } else { try s.register() }
        } catch {
            SoundPlayer.shared.play(.operationFailed)
            Self.say(Loc.t("Could not turn on open at login", "Не получилось включить автозапуск"), error.localizedDescription)
        }
    }

    static var zcodeHooksNote: String {
        Loc.t("ZCode runs the hooks in this file only while \"hooks.enabled\" is on. Agent Notch turned it on, so your own hooks there run from now on too. ZCode keeps asking in its own window at the same time; answer wherever you are.",
              "ZCode запускает хуки из этого файла, только пока включён \"hooks.enabled\". Agent Notch его включил, поэтому и ваши собственные хуки там теперь тоже работают. ZCode продолжает спрашивать и в своём окне одновременно — отвечайте, где удобнее.")
    }

    static var codexTrustNote: String {
        Loc.t("Codex runs new hooks only after a review. Open Codex, type /hooks and mark the notch-hook hooks as trusted.",
              "Codex запускает новые хуки только после проверки. Откройте Codex, введите /hooks и отметьте хуки notch-hook как доверенные.")
    }

    /// The running app's own binary: the only process the helper will take a decision from.
    static var appExecutable: String { Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? CommandLine.arguments[0] }

    static var bundledHelper: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/notch-hook")
    }

    static func say(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}

/// A closure as a menu target; the item keeps it alive through `representedObject`.
@MainActor
final class MenuAction: NSObject {
    let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    @objc func run() { body() }
}
