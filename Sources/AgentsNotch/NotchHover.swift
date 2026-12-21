import AppKit

struct NotchAnchor {
    let screen: NSRect
    let x, right, height: CGFloat
    var top: CGFloat { screen.maxY }
    // Panel frames have whole-point edges. The camera can end on a half point.
    var panelRight: CGFloat { right.rounded(.up) }
    var rightInset: CGFloat { panelRight - right }

    init(screen: NSRect, leftArea: NSRect, rightArea: NSRect, height: CGFloat) {
        self.screen = screen
        self.height = height
        // The two visible strips abut the edges of this display, even when its origin is negative.
        x = screen.minX + leftArea.width
        right = screen.maxX - rightArea.width
    }
}

/// The pointer can enter the camera without a tracking event. Confirm its position during dwell.
@MainActor
final class NotchHover {
    enum Target: Equatable {
        case disabled
        case statusItem
        case notch(wing: NSRect, rightEdge: CGFloat)
    }

    private let pointer: @MainActor () -> NSPoint
    private let onChange: (Bool) -> Void
    private var target = Target.disabled
    private var timer: Timer?
    private var lastPoint: NSPoint?
    private(set) var inside = false

    init(pointer: @escaping @MainActor () -> NSPoint = { NSEvent.mouseLocation }, onChange: @escaping (Bool) -> Void) {
        self.pointer = pointer
        self.onChange = onChange
    }

    deinit { timer?.invalidate() }

    func track(_ next: Target) {
        guard target != next else { return }
        let previous = target
        target = next
        if case .notch = next {
            if case .statusItem = previous { setInside(false) }
            checkPointer()
            if timer == nil { schedule() }
        } else {
            timer?.invalidate()
            timer = nil
            lastPoint = nil
            setInside(false)
        }
    }

    func wingChanged(_ entered: Bool) {
        switch target {
        case .disabled: break
        case .statusItem: setInside(entered)
        case .notch: checkPointer()
        }
    }

    /// Check again at the dwell deadline, in case the pointer just left between samples.
    @discardableResult
    func checkPointer() -> Bool {
        if case let .notch(wing, rightEdge) = target {
            let p = pointer()
            // The wing may grow under a stationary pointer when the menu shrinks.
            guard inside || p != lastPoint else { return false }
            lastPoint = p
            setInside(p.x >= wing.minX && p.x < rightEdge && p.y >= wing.minY && p.y <= wing.maxY)
        }
        return inside
    }

    private func setInside(_ value: Bool) {
        guard value != inside else { return }
        inside = value
        if case .notch = target { schedule() }
        onChange(value)
    }

    private func schedule() {
        timer?.invalidate()
        // A slower sample can start a dwell. Keep exits responsive once it starts.
        let interval = inside ? 0.032 : 0.12
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.checkPointer() }
        }
        timer?.tolerance = interval / 5
    }
}
