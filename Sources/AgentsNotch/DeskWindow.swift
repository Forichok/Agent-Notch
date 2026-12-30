import AppKit
import SwiftUI
import NotchCore

@Observable @MainActor final class DeskState {
    var page: DeskPage = .search
    var awaySince: Date?
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            cursor = nil
            if page == .search && inspection != nil { back() }
        }
    }
    var cursor: String?
    @ObservationIgnored var editingSearch = false
    var launching = false
    var receipt: DeskReceipt?
    var inspectingRequest: Bool {
        if case .request = inspection { return true }
        return false
    }
    var explaining = false
    private(set) var inspection: DeskInspection? {
        didSet { if oldValue != inspection { explaining = false } }
    }

    func inspect(_ ask: PendingAsk, agent: Agent) {
        guard ask.event.agentKey == agent.id, ask.event.vendor == agent.vendor else { return }
        let next = DeskInspection.request(DeskRequestID(ask))
        if inspection != next { receipt = nil }
        inspection = next
    }

    func inspect(_ agent: Agent, focus: CardFocus? = nil) {
        receipt = nil
        inspection = .session(agent.id, focus: focus)
    }

    /// Arrow navigation may preview an item. Only Return or a click may invoke an action.
    func preview(_ route: DeskItem.Route) {
        switch route {
        case .request(let ask, let agent): inspect(ask, agent: agent)
        case .session(let agent, let focus): inspect(agent, focus: focus)
        default: back()
        }
    }

    func move(_ step: Int, in store: Store) {
        let items = DeskItem.results(DeskQuery(query), projects: store.deskProjects,
                                    settings: store.settings, desk: store.desk,
                                    limits: store.usage.limits, pending: store.hooks.pending).items
        guard !items.isEmpty else { return }
        let next: Int
        if let index = items.firstIndex(where: { $0.id == cursor }) {
            next = (index + step + items.count) % items.count
        } else if cursor == nil {
            next = (step + items.count) % items.count
        } else {
            next = step > 0 ? 0 : items.count - 1
        }
        cursor = items[next].id
        if inspection != nil { preview(items[next].route) }
    }

    /// The compact inspector covers and disables the field that normally receives arrow keys.
    func handleNavigation(_ event: NSEvent, panel: NSPanel, store: Store, close: () -> Void) -> Bool {
        let editor = panel.firstResponder as? NSTextView
        guard editor?.hasMarkedText() != true else { return false }
        if event.keyCode == 53 {
            if explaining, case let .request(id) = inspection,
               id.resolve(in: store.hooks.pending)?.delivery == .waiting {
                explaining = false
                return true
            }
            if !event.isARepeat, !back() { close() }
            return true
        }
        guard !explaining, page == .search, inspection != nil, panel.frame.width < DeskView.splitWidth,
              event.keyCode == 125 || event.keyCode == 126,
              event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
              editor == nil || editingSearch else { return false }
        move(event.keyCode == 125 ? 1 : -1, in: store)
        return true
    }

    /// Closing a detail never discards the search or selects a replacement request.
    @discardableResult
    func back() -> Bool {
        if inspection != nil { inspection = nil; receipt = nil; return true }
        if launching { launching = false; return true }
        return false
    }

    func select(_ page: DeskPage) {
        back()
        launching = false
        awaySince = nil
        self.page = page
    }
}

@MainActor final class DeskWindow {
    private let store: Store
    private weak var notch: NotchController?
    private let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
    private var model = DeskState()
    private var outside: Any?
    private var local: Any?
    var isVisible: Bool { panel.isVisible }
    var inspectingRequest: Bool { isVisible && model.inspectingRequest }

    static func frame(in bounds: NSRect, inspecting: Bool) -> NSRect {
        let available = max(1, bounds.width - 24)
        let width = min(available, inspecting && available >= DeskView.splitWidth ? DeskView.splitWidth : DeskView.listWidth)
        let height = max(1, min(564, bounds.height - 24))
        // Keep the search field and the row under the pointer in place when there is room on the right.
        let left = bounds.midX - min(available, DeskView.listWidth) / 2
        let limit = bounds.maxX - width - 12
        return NSRect(x: min(left, limit).rounded(),
                      y: (bounds.maxY - height - min(56, (bounds.height - height) / 4)).rounded(),
                      width: width, height: height)
    }

    init(store: Store, notch: NotchController) {
        self.store = store
        self.notch = notch
        panel.wantsKey = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.title = "Agent Notch"
        panel.isReleasedWhenClosed = false
    }

    func show(_ page: DeskPage, awaySince: Date? = nil) {
        guard !store.settings.presentationMode else { notch?.showList(); return }
        guard let screen = store.jumpScreen() ?? NSScreen.main else { return }
        guard !isVisible else { model.select(page); return }
        model = DeskState()
        model.page = page
        model.awaySince = awaySince
        let view = DeskView(store: store, model: model, choose: { [weak self] in self?.choose($0) },
                            close: { [weak self] in self?.close() }, resize: { [weak self] inspecting in
            guard let self, self.isVisible, let screen = self.panel.screen ?? NSScreen.main else { return }
            self.panel.setFrame(Self.frame(in: screen.visibleFrame, inspecting: inspecting), display: true)
        }).environmentObject(store.settings)
        let rect = Self.frame(in: screen.visibleFrame, inspecting: false)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        panel.setFrame(rect, display: false)
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        let click: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outside = NSEvent.addGlobalMonitorForEvents(matching: click) { [weak self] _ in self?.close() }
        local = NSEvent.addLocalMonitorForEvents(matching: [click, .keyDown]) { [weak self] event in
            guard let self, self.panel.attachedSheet == nil else { return event }
            guard event.type == .keyDown else {
                if event.window != self.panel && event.window?.parent != self.panel &&
                    !self.model.launching { self.close() }
                return event
            }
            guard event.window == self.panel else { return event }
            if self.model.handleNavigation(event, panel: self.panel, store: self.store, close: self.close) { return nil }
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
                if event.keyCode == 43 { self.choose(.settings); return nil }
                if let key = Int(event.charactersIgnoringModifiers ?? ""), let target = DeskPage(rawValue: key - 1) {
                    self.model.select(target)
                    return nil
                }
            }
            return event
        }
    }

    func close() {
        guard panel.attachedSheet == nil else { return }
        if let local { NSEvent.removeMonitor(local); self.local = nil }
        if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        // A sheet may have covered an approval that arrived while this panel was open.
        if panel.isVisible, store.listShownAt != nil { store.listShownAt = Date().timeIntervalSince1970 }
        panel.orderOut(nil)
        panel.contentView = nil
        model = DeskState()
    }

    func inspectReminder(_ id: AttentionReminder) {
        guard let route = id.resolve(in: store)?.target else { return }
        show(.recap)
        model.preview(route)
        if let screen = panel.screen {
            panel.setFrame(Self.frame(in: screen.visibleFrame, inspecting: true), display: true)
        }
    }

    func conceal() {
        if let sheet = panel.attachedSheet { panel.endSheet(sheet, returnCode: .cancel) }
        close()
    }

    private func choose(_ route: DeskItem.Route) {
        guard !store.settings.presentationMode else { return }
        switch route {
        case .page(let page): model.select(page)
        case .launch: model.back(); model.launching = true
        case .project(let id): close(); notch?.visit(DeskDestination(project: id))
        case .request, .session: model.preview(route)
        case .list(let scope): close(); notch?.visit(DeskDestination(scope: scope))
        case .limits(let vendor): close(); notch?.visit(DeskDestination(limits: vendor))
        case .settings: close(); SettingsWindow.shared.show()
        case .prompts: close(); notch?.onPrompts()
        }
    }
}

struct DeskView: View {
    static let listWidth: CGFloat = 620
    static let splitWidth: CGFloat = 1012
    @ObservedObject var store: Store
    let model: DeskState
    let choose: (DeskItem.Route) -> Void
    let close: () -> Void
    var resize: (Bool) -> Void = { _ in }
    @EnvironmentObject private var settings: AppSettings
    private var theme: Theme { settings.currentTheme }

    var body: some View {
        if settings.presentationMode {
            PrivateSummary(counts: PrivacyCounts(store), theme: theme)
                .frame(width: PanelView.width)
        } else {
            details
        }
    }

    @ViewBuilder private var details: some View {
        let toolbarTheme = DeskInk.theme(theme.id, on: .search)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(DeskPage.allCases, id: \.self) { page in
                    let selected = model.page == page
                    let count = page == .recap ? DeskAttention(store: store).count : page == .signals ? store.desk.signalCount : 0
                    Button { model.select(page) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: page.icon)
                            Text(page.title).fontWeight(.semibold)
                            if count > 0 {
                                Text(String(count))
                                    .font(.system(size: 11, weight: .bold)).monospacedDigit()
                                    .foregroundStyle(Ink.waiting).padding(.horizontal, 4)
                                    .frame(minWidth: 18, minHeight: 18)
                                    .background(Ink.waitingBg, in: RoundedRectangle(cornerRadius: min(theme.pillRadius, 7)))
                            }
                        }
                        .padding(.horizontal, 12).frame(height: 32)
                        .foregroundStyle(selected ? Ink.accent : Ink.secondary)
                        .background(selected ? toolbarTheme.color(.optionOn) : .clear,
                                    in: RoundedRectangle(cornerRadius: min(theme.radius, 8)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(page.title + "  ⌘\(page.rawValue + 1)")
                    .accessibilityLabel(page.title)
                    .accessibilityValue(count == 0 ? "" : String(count))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer(minLength: 0)
                PanelTool(icon: "eye.slash", title: ScreenPrivacy.enable) { settings.presentationMode = true }
                PanelTool(icon: "xmark", title: Loc.t("Close window", "Закрыть окно"), action: close)
            }
            .padding(.horizontal, 15).frame(height: 54)
            .environment(\.theme, toolbarTheme)
            Rectangle().fill(Ink.rule).frame(height: 1)
            GeometryReader { area in
                let split = area.size.width >= Self.splitWidth
                let covered = model.inspection != nil && !split
                HStack(spacing: 0) {
                    primary
                        .frame(width: split ? Self.listWidth : area.size.width, height: area.size.height, alignment: .top)
                        .opacity(covered ? 0 : 1)
                        .disabled(covered)
                        .accessibilityHidden(covered)
                        .frame(width: covered ? 0 : nil)
                        .clipped()
                    if let inspection = model.inspection {
                        if split { Rectangle().fill(Ink.rule).frame(width: 1) }
                        DeskInspector(store: store, model: model, target: inspection, close: close)
                            .id(inspection)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .background(Ink.inset)
                    }
                }
            }
        }
        .onChange(of: model.inspection != nil) { _, visible in resize(visible) }
        .onReceive(store.deskReceipts) { receipt in
            if model.inspection == .request(receipt.id) {
                model.explaining = false
                model.receipt = receipt
            }
        }
        .font(.system(size: 13, design: theme.design))
        .foregroundStyle(Ink.text)
        .background(DeskInk.surfaceWash(theme.id))
        .themeSurface(theme).themed(theme)
    }
    @ViewBuilder private var primary: some View {
        if model.launching {
            GeometryReader { area in
                ScrollView {
                    DeskLaunch(projects: store.deskProjects, back: { model.back() }, close: close)
                        .frame(minHeight: area.size.height)
                }
            }
        } else if model.page == .search {
            DeskSearch(store: store, usage: store.usage, model: model, choose: choose)
        } else {
            DeskReport(store: store, page: model.page, inspection: model.inspection, awaySince: model.awaySince, choose: choose).id(model.page)
        }
    }

}

struct DeskEmpty: View {
    let icon, title, hint: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 26, weight: .light)).foregroundStyle(Ink.accent)
            Text(title).font(.headline).foregroundStyle(Ink.strong)
            Text(hint).foregroundStyle(Ink.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 350).fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 54).frame(maxWidth: .infinity)
    }
}
