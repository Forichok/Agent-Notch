import AppKit
import NotchCore
import SwiftUI

@MainActor
func checkPresentationMode() async throws {
    guard let scratch = ScratchDefaults("presentation-checks") else { fatalError("Missing defaults suite") }
    defer { scratch.remove() }
    func expect(_ success: Bool, _ message: String) throws {
        guard success else {
            throw NSError(domain: "Presentation", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
    let settings = AppSettings(defaults: scratch.defaults)
    try expect(!settings.presentationMode, "Screen privacy must be opt-in")
    settings.sounds = false
    settings.presentationMode = true
    let reopened = AppSettings(defaults: scratch.defaults)
    try expect(reopened.presentationMode, "Screen privacy must survive a relaunch")
    reopened.resetAll()
    try expect(reopened.presentationMode, "Resetting display preferences must not unmask private details")
    reopened.presentationMode = false
    try expect(!AppSettings(defaults: scratch.defaults).presentationMode, "Manual exit must survive a relaunch")

    settings.presentationMode = false
    settings.apply(.everything)
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: home) }
    let store = Store(settings: settings, hookInstaller: HookInstaller(home: home, environment: [:]))
    let owner = Agent(id: "PRIVATE-ID", vendor: .claude, title: "PRIVATE-TITLE", state: .working,
                      project: "PRIVATE-PROJECT", cwd: "/PRIVATE-LOCATION", branch: "PRIVATE-BRANCH")
    let request = HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: owner.id,
                            tool: "Bash", toolUseID: "PRIVATE-REQUEST", detail: "ls PRIVATE-COMMAND")
    store.useFixture([owner], asks: [request])
    let ask = store.hooks.pending[0]
    let model = DeskState()
    model.inspect(ask, agent: owner)
    let panel = KeyPanel(contentRect: .init(x: 0, y: 0, width: 1012, height: 564),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.alphaValue = 0.02
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.orderBack(nil)
    defer { panel.orderOut(nil); panel.contentView = nil }
    let widget = WidgetModel()
    let views = [
        AnyView(DeskView(store: store, model: model, choose: { _ in }, close: {})),
        AnyView(PanelView(store: store, scrolls: false)),
        AnyView(DesktopWidgetView(store: store, model: widget))
    ]
    let privateTitle = Loc.t("Screen privacy", "Защита экрана")
    let allow = SettingsListText.allow(hint: false, shortcut: settings.shortcuts.allow)
    for (index, view) in views.enumerated() {
        let host = NSHostingView(rootView: view.environmentObject(settings).environmentObject(store.usage))
        host.sizingOptions = []
        panel.contentView = host
        func wait(_ test: ([String]) -> Bool) async -> Bool {
            for _ in 0..<45 {
                if test(deskLabels(host)) { return true }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return false
        }
        func press(_ label: String) throws {
            let control = deskElements(host).first { $0.role == .button && $0.labels.contains(label) }
            try expect(control != nil, "Missing privacy action on surface \(index)")
            _ = control?.object.accessibilityPerformPress?()
        }
        try expect(await wait { $0.joined().contains("PRIVATE-") }, "Missing unmasked control on surface \(index)")
        if index == 0 { try press(ScreenPrivacy.enable) }
        else { settings.presentationMode = true }
        try expect(await wait { $0.contains(privateTitle) && !$0.joined().contains("PRIVATE-") && !$0.contains(allow) },
                   "Screen privacy left names, commands or approval controls on surface \(index)")
        store.select(owner)
        store.decide(ask, .allow)
        try expect(store.selected == nil && store.hooks.pending == [ask], "Private mode opened an agent or answered a request")
        if index != 2 { try press(ScreenPrivacy.reveal) }
        else { settings.presentationMode = false }
        try expect(await wait { $0.joined().contains("PRIVATE-") }, "Manual exit failed to restore surface \(index)")
    }
}
