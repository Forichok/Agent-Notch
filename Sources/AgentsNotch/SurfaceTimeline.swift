import SwiftUI

extension EnvironmentValues {
    @Entry var surfaceActive = true
}

/// Keep a hidden panel mounted without leaving its periodic updates running.
@MainActor
final class SurfaceActivity: ObservableObject {
    @Published private(set) var active = false

    func setActive(_ value: Bool) {
        if active != value { active = value }
    }
}

struct ActiveSurface<Content: View>: View {
    @ObservedObject var activity: SurfaceActivity
    let content: Content

    init(activity: SurfaceActivity, @ViewBuilder content: () -> Content) {
        self.activity = activity
        self.content = content()
    }

    var body: some View {
        content.environment(\.surfaceActive, activity.active)
    }
}

/// Marks on one cadence share a wall-clock boundary. A late wake skips missed frames.
struct SurfaceSchedule: Equatable {
    let interval: TimeInterval
    let active: Bool

    func next(after date: Date) -> Date? {
        guard active, interval > 0 else { return nil }
        let seconds = date.timeIntervalSinceReferenceDate
        let tick = (seconds / interval).rounded(.down) + 1
        // At a fractional boundary, rounding can put the candidate back on the same instant.
        let next = tick * interval
        return Date(timeIntervalSinceReferenceDate: next > seconds ? next : (tick + 1) * interval)
    }
}

/// Keep view state mounted while paused. A sleeping task lets AppKit idle between
/// sparse frames even on a hidden window with no display refreshes.
struct SurfaceTimeline<Content: View>: View {
    private let interval: TimeInterval
    private let enabled: Bool
    private let content: (Date) -> Content
    @Environment(\.surfaceActive) private var active
    @State private var date = Date()

    init(every interval: TimeInterval, active: Bool = true, @ViewBuilder content: @escaping (Date) -> Content) {
        self.interval = interval
        self.enabled = active
        self.content = content
    }

    var body: some View {
        let schedule = SurfaceSchedule(interval: interval, active: active && enabled)
        // A countdown starts out empty. Its task needs a host even before the label appears.
        ZStack { content(date) }.task(id: schedule) {
            var now = Date()
            while !Task.isCancelled, let next = schedule.next(after: now) {
                date = now
                do {
                    try await Task.sleep(for: .seconds(next.timeIntervalSince(now)), tolerance: .milliseconds(3))
                } catch { return }
                now = Date()
            }
        }
    }
}
