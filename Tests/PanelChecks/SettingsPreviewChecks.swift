import AppKit
import SwiftUI

/// A grouped form keeps previews mounted after the user scrolls past them.
@MainActor private final class PreviewPosition {
    var running: Bool?
}

private struct ObservedPreview: View {
    let position: PreviewPosition
    @Environment(\.surfaceActive) private var running
    var body: some View {
        Color.clear.frame(height: 32)
            .onChange(of: running, initial: true) { _, value in position.running = value }
    }
}

@MainActor
func checkSettingsPreview() async throws {
    guard #available(macOS 15, *) else { return }
    let position = PreviewPosition()
    let activity = SurfaceActivity()
    let panel = NSPanel(contentRect: NSRect(x: 12, y: 12, width: 280, height: 190),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.alphaValue = 0.02
    panel.hidesOnDeactivate = false
    panel.ignoresMouseEvents = true
    let host = NSHostingView(rootView: ActiveSurface(activity: activity) {
        Form {
            ObservedPreview(position: position).modifier(SettingsPreviewActivity())
            Color.clear.frame(height: 600)
        }.formStyle(.grouped)
    })
    host.sizingOptions = []
    panel.contentView = host
    panel.orderBack(nil)
    defer { panel.orderOut(nil) }

    func expect(_ running: Bool, _ why: String) async throws {
        for _ in 0..<80 {
            if position.running == running { return }
            try await Task.sleep(for: .milliseconds(15))
        }
        throw NSError(domain: "PreviewChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: why])
    }
    activity.setActive(true)
    try await expect(true, "Visible preview was paused")
    func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = scrollView(in: child) { return scroll }
        }
        return nil
    }
    guard let scroll = scrollView(in: host), let document = scroll.documentView else {
        throw NSError(domain: "PreviewChecks", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing form scroll view"])
    }
    let top = scroll.documentVisibleRect.origin
    document.scroll(NSPoint(x: top.x, y: document.bounds.maxY - scroll.documentVisibleRect.height))
    try await expect(false, "Offscreen preview kept ticking")
    document.scroll(top)
    try await expect(true, "Scrolling back did not resume the preview")
    activity.setActive(false)
    try await expect(false, "Visible preview ignored window occlusion")
}
