import AppKit
import SwiftUI

/// Synthetic AppKit screen coordinates. No cursor movement or permission prompts.
@MainActor
func checkNotchHover() async throws {
    func expect(_ test: Bool, _ message: String) throws {
        if !test { throw NSError(domain: "NotchHover", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }

    for offset: CGFloat in [-1512, 0, 1920] {
        let frame = NSRect(x: offset, y: -70, width: 1512, height: 982)
        let anchor = NotchAnchor(screen: frame,
            leftArea: NSRect(x: offset, y: 880, width: 666, height: 32),
            rightArea: NSRect(x: offset + 846, y: 880, width: 666, height: 32), height: 32)
        try expect(anchor.x == offset + 666 && anchor.right == offset + 846 && anchor.top == 912,
                   "Camera edges shifted on a display at \(offset)")
    }

    try checkNotchClicks()

    var pointer = NSPoint(x: -610, y: 680)
    var transitions: [Bool] = []
    var samples = 0
    let hover = NotchHover(pointer: {
        samples += 1
        return pointer
    }) { transitions.append($0) }
    let wing = NSRect(x: -800, y: 680, width: 110, height: 32)
    let target = NotchHover.Target.notch(wing: wing, rightEdge: -510)
    hover.track(target)
    try expect(transitions == [true], "Camera center missed on a shifted display")
    pointer = NSPoint(x: -800, y: 712)
    hover.wingChanged(true)
    try expect(hover.inside, "The wing's top left corner must be included")
    pointer.x = -509.9
    hover.wingChanged(false)
    try expect(transitions == [true, false], "Incorrect left, right or top boundary")

    pointer = NSPoint(x: -610, y: 712)
    for _ in 0..<30 where !hover.inside { try await Task.sleep(for: .milliseconds(20)) }
    try expect(transitions == [true, false, true], "No direct camera entry without AppKit tracking events")
    pointer.x = -770
    hover.wingChanged(true)
    pointer.x = -510.1
    hover.wingChanged(false)
    hover.track(.notch(wing: NSRect(x: -760, y: 680, width: 70, height: 32), rightEdge: -510))
    hover.wingChanged(true)
    try expect(transitions == [true, false, true], "Crossing the seam or relayout restarted dwell")

    pointer.y = 679.9
    try expect(!hover.checkPointer(), "Dwell accepted a pointer that had already left")
    try expect(transitions.last == false, "Lost exit below the camera")
    for p in [NSPoint(x: -800.1, y: 690), NSPoint(x: -510, y: 690), NSPoint(x: -610, y: 712.1)] {
        pointer = p
        hover.track(target)
        hover.wingChanged(true)
        try expect(!hover.inside, "Neighboring menu item or display triggered a preview")
    }

    pointer = NSPoint(x: -790, y: 690)
    hover.wingChanged(true)
    hover.track(.notch(wing: NSRect(x: -760, y: 680, width: 70, height: 32), rightEdge: -510))
    try expect(!hover.inside, "Shrinking the wing left a hover over a neighboring item")
    hover.track(target)
    hover.wingChanged(true)
    try expect(!hover.inside, "Expanding the wing under a stationary pointer started a new preview")
    pointer = NSPoint(x: -610, y: 690)
    hover.wingChanged(false)
    try expect(hover.inside, "Moving back after a resize did not restart hover")
    hover.track(.statusItem)
    try expect(!hover.inside, "Switching to status item kept the camera active")
    let beforeStatus = samples
    hover.wingChanged(true)
    hover.track(.statusItem)
    try await Task.sleep(for: .milliseconds(200))
    try expect(samples == beforeStatus, "Status item kept polling the pointer")
    try expect(hover.inside, "Status item lost its own hover on render")
    hover.wingChanged(false)
    try expect(!hover.inside, "Status item failed to exit")
    hover.track(target)
    hover.track(.disabled)
    let beforeDisabled = samples
    hover.wingChanged(true)
    try await Task.sleep(for: .milliseconds(200))
    try expect(!hover.inside && samples == beforeDisabled, "Disabled preview kept tracking the notch")
}

/// Use the actual host, including Retina half-point edges, without moving the system pointer.
@MainActor
private func checkNotchClicks() throws {
    let host = ClickHost(rootView: AnyView(EmptyView()))
    let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.contentView = host
    var clicks = 0, menus = 0
    host.onClick = { clicks += 1 }
    host.onRightClick = { _ in menus += 1 }
    let notch = NotchAnchor(screen: NSRect(x: 0, y: 0, width: 1728, height: 1117),
                            leftArea: NSRect(x: 0, y: 1085, width: 771.5, height: 32),
                            rightArea: NSRect(x: 956.5, y: 1085, width: 771.5, height: 32), height: 32)
    func hit(_ x: CGFloat, _ y: CGFloat = 1101) -> Bool {
        host.hitTest(panel.convertPoint(fromScreen: NSPoint(x: x, y: y))) === host
    }
    for width: CGFloat in [24, 92, 136] {
        let frame = host.fitWing(Color.black.frame(width: width), to: notch)
        panel.setFrame(frame, display: false)
        host.layoutSubtreeIfNeeded()
        guard hit(766), hit(771.5), hit(864), hit(956), hit(864, 1117),
              !hit(956.5), !hit(frame.minX - 0.5), !hit(864, 1084.5),
              host.visibleWingWidth == notch.x - panel.frame.minX else {
            throw NSError(domain: "NotchClick", code: 1, userInfo: [NSLocalizedDescriptionKey: "Incorrect camera hit area or pulse width"])
        }
    }
    // Resolve the synthetic camera point before AppKit constrains the window to the real screen.
    let point = panel.convertPoint(fromScreen: NSPoint(x: 864, y: 1101))
    panel.setFrameOrigin(NSPoint(x: 20, y: 20))
    panel.alphaValue = 0.02
    panel.ignoresMouseEvents = true
    panel.orderBack(nil)
    defer { panel.orderOut(nil) }
    for (type, flags) in [(NSEvent.EventType.leftMouseDown, NSEvent.ModifierFlags()),
                          (.leftMouseDown, .control), (.rightMouseDown, [])] {
        let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        panel.sendEvent(event)
    }
    host.fitStatusItem(Color.black.frame(width: 48))
    host.frame = NSRect(x: 0, y: 0, width: 48, height: 22)
    guard clicks == 1, menus == 2, host.visibleWingWidth == 48,
          host.hitTest(NSPoint(x: 47.75, y: 10)) === host, host.hitTest(NSPoint(x: 48, y: 10)) == nil else {
        throw NSError(domain: "NotchClick", code: 2, userInfo: [NSLocalizedDescriptionKey: "Incorrect click routing or status item bounds"])
    }
}
