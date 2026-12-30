import AppKit
import NotchCore
import SwiftUI

@MainActor
func checkResourceMonitor() async throws {
    func expect(_ good: @autoclosure () -> Bool, _ why: String) throws {
        if !good() { throw NSError(domain: "ResourceMonitor", code: 1, userInfo: [NSLocalizedDescriptionKey: why]) }
    }
    guard let suite = ScratchDefaults("resource-monitor") else { fatalError("Missing defaults suite") }
    defer { suite.remove() }
    let settings = AppSettings(defaults: suite.defaults)
    try expect(settings.showProcessLoad, "Missing default CPU/RAM column")
    settings.showProcessLoad = false
    try expect(!AppSettings(defaults: suite.defaults).showProcessLoad, "Column choice did not survive relaunch")
    try expect(SettingsSection.list.searchTerms.joined().contains("CPU"), "CPU missing from settings search")
    let legacy = Data(#"{"enabled":true,"size":"large","style":"pixel"}"#.utf8)
    suite.defaults.set(legacy, forKey: "widget")
    settings.widget = AppSettings(defaults: suite.defaults).widget
    try expect(!WidgetPrefs().showProcessLoad &&
               settings.widget == WidgetPrefs(enabled: true, size: .large, style: .pixel), "Lost saved widget settings")
    settings.widget.showProcessLoad = true
    let saved = AppSettings(defaults: suite.defaults)
    try expect(saved.widget.showProcessLoad && !saved.showProcessLoad, "Widget meter shares the list preference")
    settings.widget.showProcessLoad = false

    let a = Agent(id: "a", vendor: .codex, title: "Test", state: .working, project: "P", logPath: "/sample-a")
    let b = Agent(id: "b", vendor: .codex, title: "Test", state: .waiting, project: "P", logPath: "/sample-b")
    let row = CGRect(x: 0, y: 8, width: 200, height: 24)
    var areas = ProcessViewport(viewport: CGRect(x: 0, y: 0, width: 200, height: 80))
    areas.add(a, in: row)
    areas.add(a, in: row)
    areas.add(b, in: row.offsetBy(dx: 0, dy: 88))
    try expect(areas.visible.map(\.id) == [a.id], "Duplicate or clipped rows trigger sampling")
    areas.add(b, in: row.offsetBy(dx: 0, dy: 43))
    try expect(Set(areas.visible.map(\.id)) == ["a","b"], "Attention row not measured")
    var done = a
    done.state = .done
    try expect(ProcessReading.Source(done, enabled: true) == nil, "Done agent has a live process")
    var ended = b
    ended.turnEnded = true
    try expect(ProcessReading.Source(ended, enabled: true) == nil, "Stale turn inherits a CPU history")
    var gone = a
    gone.interrupted = true
    try expect(ProcessReading.Source(gone, enabled: true) == nil, "Aborted session has a live process")

    @MainActor final class Calls { var values: [[Agent.ID]] = [] }
    let calls = Calls()
    let monitor = ListResourceMonitor { agents in
        await MainActor.run { calls.values.append(agents.map(\.id)) }
        let reading = SessionResources.example(scope: .sharedCodexProcess, cpuPercent: 136.5,
                                               residentBytes: 512 << 20, processNumber: 1)
        return Dictionary(uniqueKeysWithValues: agents.map { ($0.id, reading) })
    }
    let another = UUID()
    monitor.observe([a])
    monitor.observe(areas.visible, from: another)
    for _ in 0..<90 where monitor.trend(for: a) == nil { try await Task.sleep(for: .milliseconds(10)) }
    try expect(calls.values.count == 1 && Set(calls.values[0]) == ["a","b"], "One visible batch per cycle")
    try expect(monitor.trend(for: a)?.history == [136.5], "CPU was capped at a single core")
    try expect(monitor.trend(for: b)?.shared == true, "Shared process passed off as its own session")
    monitor.observe(areas.visible)
    monitor.observe(nil, from: another)
    try expect(monitor.trend(for: b)?.number == 1, "Peer reset the shared measurement")
    var replaced = a
    replaced.logPath = "/different"
    try expect(monitor.trend(for: replaced) == nil, "Reused identifier still displays old readings")
    monitor.observe([replaced], from: another)
    try expect(monitor.trend(for: a) == nil && monitor.trend(for: replaced) == nil,
               "Old source retained during a viewport handoff")
    monitor.observe(nil, from: another)
    let distinct = SessionResources.example(scope: .sharedCodexProcess, cpuPercent: 0.02,
                                           residentBytes: 1234 << 20, processNumber: 8)
    let other = SessionResources.example(scope: .sharedCodexProcess, cpuPercent: 21,
                                        residentBytes: 522 << 20, processNumber: 1)
    for _ in 0..<12 {
        monitor.update(from: [a,b], visible: [a,b], batch: ["a": other, "b": other])
    }
    try expect(monitor.trend(for: a)?.history.count == 10, "Unbounded process history")
    try expect(monitor.trend(for: a)!.number == monitor.trend(for: b)?.number &&
               monitor.trend(for: a)?.history == monitor.trend(for: b)?.history, "Shared history diverged")
    monitor.update(from: [a,b], visible: [a,b], batch: ["a": other, "b": distinct])
    try expect(monitor.trend(for: a)?.number != monitor.trend(for: b)?.number &&
               monitor.trend(for: b)?.history == [0.02], "New process inherited its predecessor’s history")
    let locale = Locale(identifier: "ru_RU")
    try expect(ProcessMeter.percent(0.02, locale: locale) == "<0,1%", "Small CPU load rounded to zero")
    try expect(ProcessMeter.percent(147.1, locale: locale) == "147%", "Multi-core CPU load truncated")
    try expect(ProcessMeter.memory(1376 << 20, locale: locale).hasPrefix("1,34 "), "Resident bytes conversion")
    monitor.observe([b])
    try expect(monitor.trend(for: a) == nil && monitor.trend(for: b) != nil, "Clipped session not forgotten")
    monitor.observe([])
    try expect(!monitor.running && monitor.trend(for: b) == nil, "Empty viewport kept a task or readings")
    monitor.observe([b])
    monitor.update(from: [b], visible: [b], batch: ["b": distinct])
    try expect(monitor.trend(for: b)?.number == 2, "Scrolling past finished rows recycled a process number")
    monitor.observe([])
    monitor.observe(nil)
    monitor.observe([b])
    monitor.update(from: [b], visible: [b], batch: ["b": distinct])
    try expect(monitor.trend(for: b)?.number == 1, "Closed panel kept process numbers across visits")
    monitor.observe(nil)

    // Two mounted viewports may overlap while SwiftUI replaces a subtree.
    // Removing the old one must leave the other visible sample and task alive.
    let shared = ListResourceMonitor { _ in [:] }
    shared.observe([b])
    let peer = NSPanel(contentRect: NSRect(x: 12, y: 30, width: 120, height: 40),
                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    peer.alphaValue = 0.01
    peer.ignoresMouseEvents = true
    peer.hidesOnDeactivate = false
    peer.contentView = NSHostingView(rootView: AgentProcessColumn(agent: a)
        .environment(\.listMonitor, shared).modifier(ObserveVisibleProcesses(model: shared, enabled: true)))
    peer.orderBack(nil)
    defer { peer.orderOut(nil) }
    for _ in 0..<120 where !shared.unavailable(a) { try await Task.sleep(for: .milliseconds(32)) }
    try expect(shared.unavailable(a), "Peer never measured its row")
    try expect(shared.unavailable(b), "Peer displaced the original viewport")
    peer.contentView = nil
    for _ in 0..<120 where shared.unavailable(a) { try await Task.sleep(for: .milliseconds(32)) }
    try expect(!shared.unavailable(a) && shared.unavailable(b) && shared.running, "Unmount stopped another viewport")
    shared.observe(nil)
    try expect(!shared.running, "Detached host leaked its observation")

    for query in ["CPU", "RAM", Loc.t("widget CPU", "виджет CPU")] {
        let result = SettingsMatch.results(for: query).first { $0.section == .appearance }
        try expect(result.map { AppearanceTarget.matching($0.detail) == .widget } == true, "Missing widget search for \(query)")
    }

    // A child in a small widget can have just 197 pt left after the tree and
    // Kintsugi's margins. Only the last digit changes between each pair.
    let narrow = ListResourceMonitor { _ in [:] }
    let stage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: stage) }
    var badges: [Int: Data] = [:]
    for number in 1...113 {
        let reading = SessionResources.example(scope: .sharedCodexProcess, cpuPercent: 1234.5,
                                               residentBytes: 127796 << 20, processNumber: number)
        narrow.update(from: [a], visible: [a], batch: [a.id: reading])
        guard [12, 13, 112, 113].contains(number) else { continue }
        let meter = ProcessMeter(agent: a, monitor: narrow, inline: true)
            .themed(Theme.of(.kintsugi))
        let width = WidgetSize.small.width - 2 * (14 + Theme.of(.kintsugi).rowInset) - 19
        let image = Snapshot.host(meter, size: NSSize(width: width, height: 16), to: stage, settle: 0.06)
        try expect(image, "Could not render a narrow process badge")
        let data = try Data(contentsOf: stage)
        guard let raster = NSBitmapImageRep(data: data)?.cgImage, let pixels = raster.dataProvider?.data else {
            throw NSError(domain: "ResourceMonitor", code: 2)
        }
        badges[number] = pixels as Data
    }
    try expect(badges[112] != badges[113], "Narrow widget lost the last of three process digits")
    try expect(badges[12] != badges[13], "Narrow widget lost the second process digit")

    let late = ListResourceMonitor { list in
        try? await Task.sleep(for: .milliseconds(80))
        return ["a": SessionResources.example(scope: .sharedCodexProcess, cpuPercent: 5, residentBytes: 1, processNumber: 3)]
    }
    late.observe([a])
    try await Task.sleep(for: .milliseconds(8))
    late.observe([])
    try await Task.sleep(for: .milliseconds(110))
    try expect(late.trend(for: a) == nil && !late.running, "Cancelled samples resurfaced")

    let panelRows = (0..<18).map { n in
        Agent(id: "ms-\(n)", vendor: .codex, title: "Test \(n)", state: .working,
              project: "Project", startedAt: Double(n), logPath: "/sample-\(n).jsonl")
    }
    settings.sounds = false
    settings.showProcessLoad = true
    settings.showPanorama = false
    let store = Store(settings: settings)
    let activity = SurfaceActivity()
    store.useFixture(panelRows)
    let checks = store.listResources
    let panel = NSPanel(contentRect: NSRect(x: 12, y: 30, width: PanelView.width, height: 276),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let view = NSHostingView(rootView: ActiveSurface(activity: activity) {
        PanelView(store: store).environmentObject(settings).environmentObject(store.usage)
    })
    view.sizingOptions = []
    panel.contentView = view
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.alphaValue = 0.01
    panel.ignoresMouseEvents = true
    panel.orderBack(nil)
    defer { panel.orderOut(nil) }
    func waitFor(_ reason: String, _ condition: () -> Bool) async throws {
        for _ in 0..<120 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(32))
        }
        try expect(condition(), reason)
    }
    func sampled() -> Set<String> { Set(panelRows.filter(checks.unavailable).map(\.id)) }
    func scrolling(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView,
           let document = scroll.documentView, document.frame.height > scroll.contentSize.height { return scroll }
        for child in view.subviews {
            if let scroll = scrolling(child) { return scroll }
        }
        return nil
    }
    try await Task.sleep(for: .milliseconds(150))
    try expect(!checks.running, "Inactive mounted list started a monitor")
    activity.setActive(true)
    try await waitFor("Visible rows never measured") { checks.running && !sampled().isEmpty }
    let first = sampled()
    try expect(first.count < panelRows.count/2, "Offscreen rows measured before scrolling")
    guard let scroll = scrolling(view), let document = scroll.documentView else {
        try expect(false, "Missing vertical list")
        return
    }
    let bottom = document.isFlipped ? document.frame.height - scroll.contentSize.height : 0
    scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
    scroll.reflectScrolledClipView(scroll.contentView)
    try await waitFor("List did not drop old samples on scroll") {
        !sampled().isEmpty && sampled().isDisjoint(with: first)
    }
    settings.showProcessLoad = false
    try await waitFor("Hiding the column left samples") { !checks.running && sampled().isEmpty }
    settings.showProcessLoad = true
    try await waitFor("Restoring the column did not restart") { checks.running }
    settings.presentationMode = true
    try await waitFor("Private summary left samples") { !checks.running && sampled().isEmpty }
    settings.presentationMode = false
    try await waitFor("Returning from the summary did not restart") { checks.running }
    panel.orderOut(nil)
    activity.setActive(false)
    try await waitFor("Closed list kept sampling") { !checks.running && sampled().isEmpty }
    activity.setActive(true)
    panel.orderBack(nil)
    try await waitFor("Reopened list has no samples") { checks.running && !sampled().isEmpty }
    activity.setActive(false)
    try await waitFor("Inactive list did not pause") { !checks.running }
    let widgetActivity = SurfaceActivity()
    let widget = WidgetModel()
    widget.maxListHeight = 99
    let desktop = NSPanel(contentRect: NSRect(x: 12, y: 30, width: settings.widget.size.width, height: 440),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    desktop.alphaValue = 0.01
    desktop.ignoresMouseEvents = true
    desktop.hidesOnDeactivate = false
    defer { desktop.orderOut(nil) }
    func host(live: Bool) -> NSView {
        let host = NSHostingView(rootView: ActiveSurface(activity: widgetActivity) {
            DesktopWidgetView(store: store, model: widget, observeProcesses: live)
                .environmentObject(settings).environmentObject(store.usage)
        })
        host.sizingOptions = []
        return host
    }
    desktop.contentView = host(live: true)
    desktop.orderBack(nil)
    widgetActivity.setActive(true)
    try await Task.sleep(for: .milliseconds(200))
    try expect(!checks.running, "Widget sampled with its switch off")
    settings.widget.showProcessLoad = true
    try await waitFor("Visible widget did not sample") { checks.running && !sampled().isEmpty }
    let top = sampled()
    try expect(top.count < panelRows.count/2, "Widget sampled clipped rows")
    guard let widgetScroll = desktop.contentView.flatMap(scrolling), let doc = widgetScroll.documentView else {
        try expect(false, "Missing widget scroll view")
        return
    }
    doc.scroll(NSPoint(x: 0, y: doc.isFlipped ? doc.bounds.maxY - widgetScroll.documentVisibleRect.height : 0))
    try await waitFor("Widget kept samples after scrolling") { !sampled().isEmpty && sampled().isDisjoint(with: top) }
    let tail = sampled()
    activity.setActive(true)
    try await waitFor("List displaced widget") { tail.isSubset(of: sampled()) && !sampled().isDisjoint(with: first) }
    settings.showProcessLoad = false
    try await waitFor("Closing list stopped widget") { checks.running && sampled() == tail }
    settings.widget.enabled = false
    try await waitFor("Disabled widget kept sampling") { !checks.running }
    settings.widget.enabled = true
    try await waitFor("Re-enabled widget did not restart") { checks.running }
    widgetActivity.setActive(false)
    try await waitFor("Covered widget kept sampling") { !checks.running && sampled().isEmpty }
    widgetActivity.setActive(true)
    try await waitFor("Widget did not resume") { checks.running }
    settings.presentationMode = true
    try await waitFor("Widget leaked private samples") { !checks.running }
    settings.presentationMode = false
    try await waitFor("Widget did not leave privacy mode") { checks.running }
    settings.widget.showProcessLoad = false
    try await waitFor("Hidden widget meters kept running") { !checks.running }
    settings.widget.showProcessLoad = true
    var helper = panelRows[1]
    helper.parentId = panelRows[0].id
    var attention = panelRows[2]
    attention.state = .waiting
    widget.maxListHeight = 340
    settings.widget.size = .small
    settings.rows.subagentTree = .expanded
    store.useFixture([panelRows[0], helper, attention])
    try await waitFor("Missing root, child or request meter") { sampled() == Set(panelRows.prefix(3).map(\.id)) }
    store.useFixture([])
    try await waitFor("Empty widget kept sampling") { !checks.running }
    desktop.contentView = host(live: false)
    store.useFixture(panelRows)
    try await Task.sleep(for: .milliseconds(200))
    try expect(!checks.running, "Preview started a live observation")
}
