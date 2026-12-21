import AppKit
import SwiftUI
import NotchCore

@Observable @MainActor final class DeskState {
    var page: DeskPage = .search
    var query = ""
    var cursor: String?
    var launching = false

    func select(_ page: DeskPage) {
        launching = false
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

    func show(_ page: DeskPage) {
        guard let screen = store.jumpScreen() ?? NSScreen.main else { return }
        guard !isVisible else { model.select(page); return }
        model = DeskState()
        model.page = page
        let view = DeskView(store: store, model: model, choose: { [weak self] in self?.choose($0) },
                            close: { [weak self] in self?.close() }).environmentObject(store.settings)
        let bounds = screen.visibleFrame
        let height = min(564, bounds.height - 24)
        let rect = NSRect(x: (bounds.midX - 310).rounded(), y: (bounds.maxY - height - min(56, (bounds.height - height) / 4)).rounded(),
                          width: 620, height: height)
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
            if event.keyCode == 53 {
                if self.model.launching { self.model.launching = false } else { self.close() }
                return nil
            }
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
    }

    private func choose(_ route: DeskItem.Route) {
        switch route {
        case .page(let page): model.select(page)
        case .launch: model.launching = true
        case .project(let id): close(); notch?.visit(DeskDestination(project: id))
        case .session(let agent):
            close()
            if store.hooks.pending.contains(where: { $0.event.agentKey == agent.id }) {
                notch?.visit(DeskDestination(scope: .attention))
            } else {
                notch?.visit(DeskDestination())
                store.select(agent)
            }
        case .list(let scope): close(); notch?.visit(DeskDestination(scope: scope))
        case .limits(let vendor): close(); notch?.visit(DeskDestination(limits: vendor))
        case .settings: close(); SettingsWindow.shared.show()
        case .prompts: close(); notch?.onPrompts()
        }
    }
}

struct DeskView: View {
    @ObservedObject var store: Store
    let model: DeskState
    let choose: (DeskItem.Route) -> Void
    let close: () -> Void
    @EnvironmentObject private var settings: AppSettings
    private var theme: Theme { settings.currentTheme }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(DeskPage.allCases, id: \.self) { page in
                    let selected = model.page == page
                    Button { model.select(page) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: page.icon)
                            Text(page.title).fontWeight(.semibold)
                            if page == .signals, store.desk.signalCount > 0 {
                                Text(String(store.desk.signalCount)).foregroundStyle(Ink.waiting).monospacedDigit()
                            }
                        }
                        .padding(.horizontal, 12).frame(height: 32)
                        .foregroundStyle(selected ? Ink.accent : Ink.secondary)
                        .background(selected ? theme.color(.optionOn) : .clear,
                                    in: RoundedRectangle(cornerRadius: min(theme.radius, 8)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(page.title + "  ⌘\(page.rawValue + 1)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer(minLength: 0)
                PanelTool(icon: "xmark", title: Loc.t("Close", "Закрыть") + "  Esc", action: close)
            }
            .padding(.horizontal, 15).frame(height: 54)
            Rectangle().fill(Ink.rule).frame(height: 1)
            Group {
                if model.launching {
                    GeometryReader { area in
                        ScrollView {
                            DeskLaunch(projects: store.deskProjects, back: { model.launching = false }, close: close)
                                .frame(minHeight: area.size.height)
                        }
                    }
                } else if model.page == .search {
                    DeskSearch(store: store, usage: store.usage, model: model, choose: choose)
                } else {
                    DeskReport(store: store, page: model.page, choose: choose).id(model.page)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .font(.system(size: 13, design: theme.design))
        .foregroundStyle(Ink.text)
        .themeSurface(theme).themed(theme)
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
