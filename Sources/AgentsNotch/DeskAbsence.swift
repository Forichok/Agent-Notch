import AppKit
import NotchCore

/// Sample only elapsed idle time on the desk's existing timer. No keyboard or mouse event is retained.
struct DeskAbsence {
    private var lastInput: Date?
    private var pending: ClosedRange<Date>?
    private static let threshold: TimeInterval = 30 * 60

    static func idleTime() -> TimeInterval {
        guard let anyInput = CGEventType(rawValue: UInt32.max) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    mutating func observe(now: Date, idle: TimeInterval) {
        guard idle.isFinite, idle >= 0 else { return }
        let input = now.addingTimeInterval(-idle)
        if let prior = lastInput {
            if prior > now { pending = nil }
            else if input.timeIntervalSince(prior) >= Self.threshold { pending = prior...input }
        }
        lastInput = input
    }

    /// The shortcut is itself user input. This also covers a wake or a return between two samples.
    mutating func take(at now: Date, reviewed: Date, events: [Date]) -> Date? {
        observe(now: now, idle: 0)
        defer { pending = nil }
        guard let pending else { return nil }
        let since = max(pending.lowerBound, reviewed)
        return events.contains { $0 > since && $0 <= pending.upperBound } ? since : nil
    }
}
