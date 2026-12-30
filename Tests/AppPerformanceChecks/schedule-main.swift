import AppKit
import SwiftUI

@main struct SchedulePerformanceChecks {
    @MainActor static func main() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for interval in [0.12, 0.25, 0.5, 1, 60] {
            let paused = SurfaceSchedule(interval: interval, active: false)
            guard paused.next(after: start) == nil else { print("FAIL hidden surface keeps ticking"); exit(1) }
            let resumed = SurfaceSchedule(interval: interval, active: true)
            let boundary = ((start.timeIntervalSinceReferenceDate / interval).rounded(.down) + 1) * interval
            guard let first = resumed.next(after: start), let second = resumed.next(after: first),
                  first > start, abs(first.timeIntervalSinceReferenceDate - boundary) < 0.000001,
                  abs(second.timeIntervalSince(first) - interval) < 0.000001 else {
                print("FAIL visible cadence changed: \(interval)"); exit(1)
            }
        }
        checkAlignedPhase()
        checkMountedReactivation()
        print("OK hidden schedules stop and mounted timelines resume without resetting state")
    }
    /// Marks mounted at different moments must tick together, or each one wakes the window on its own.
    static func checkAlignedPhase() {
        for interval in [0.12, 0.25, 0.5, 1] {
            let schedule = SurfaceSchedule(interval: interval, active: true)
            let a = schedule.next(after: Date(timeIntervalSinceReferenceDate: 1_000.013))
            let b = schedule.next(after: Date(timeIntervalSinceReferenceDate: 1_000.071))
            guard let a, a == b, let next = schedule.next(after: a), next > a,
                  abs(next.timeIntervalSince(a) - interval) < 0.000001 else {
                print("FAIL timelines mounted apart tick on their own phase: \(interval)"); exit(1)
            }
        }
    }
    @MainActor static func checkMountedReactivation() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let activity = SurfaceActivity()
        let frames = Frames()
        let window = NSWindow(contentRect: NSRect(x: -1000, y: -1000, width: 64, height: 64), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ActiveSurface(activity: activity) { MountedProbe(frames: frames) })
        window.orderFrontRegardless()
        func settle(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        settle(0.3)
        let initiallyPaused = frames.dates.count
        settle(0.3)
        guard frames.dates.count == initiallyPaused else { print("FAIL initially hidden surface ticks"); exit(1) }
        activity.setActive(true)
        // A correct number of frames can still hide a continuously busy display link.
        // Give this tiny, offscreen probe ample headroom on a loaded test Mac.
        let start = ProcessInfo.processInfo.systemUptime
        let cpu = cpuSeconds()
        settle(0.6)
        let fraction = (cpuSeconds() - cpu) / (ProcessInfo.processInfo.systemUptime - start)
        guard fraction < 0.35 else {
            print("FAIL the mounted clock kept a core busy between frames: \(fraction)"); exit(1)
        }
        guard frames.dates.count >= initiallyPaused + 2 else { print("FAIL mounted timeline did not start"); exit(1) }
        activity.setActive(false)
        settle(0.2)
        let paused = frames.dates.count
        settle(0.4)
        guard frames.dates.count == paused else { print("FAIL hidden mounted timeline keeps ticking"); exit(1) }
        activity.setActive(true)
        settle(0.6)
        guard frames.dates.count >= paused + 2, frames.identities.count == 1 else {
            print("FAIL reopening did not resume the same mounted state"); exit(1)
        }
        // A request row has no timer label until its last 30 seconds. No parent update
        // is guaranteed between opening the row and entering that interval.
        let countdown = Frames()
        window.contentView = NSHostingView(rootView: DelayedProbe(frames: countdown,
                                                                  revealAt: Date().addingTimeInterval(0.25)))
        settle(0.8)
        guard countdown.dates.count >= 2 else {
            print("FAIL initially empty countdown never appeared without a parent update"); exit(1)
        }
        window.close()
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }
}

@MainActor private final class Frames {
    var dates = Set<Date>()
    var identities = Set<UUID>()
    func record(_ date: Date, identity: UUID) {
        dates.insert(date); identities.insert(identity)
    }
}

private struct MountedProbe: View {
    let frames: Frames
    @State private var identity = UUID()
    var body: some View {
        SurfaceTimeline(every: 0.05) { date in
            let _ = frames.record(date, identity: identity)
            Color.clear.frame(width: 32, height: 32)
        }
    }
}

private struct DelayedProbe: View {
    let frames: Frames
    let revealAt: Date
    @State private var identity = UUID()
    var body: some View {
        HStack {
            SurfaceTimeline(every: 0.05) { date in
                if date >= revealAt {
                    Text("30").onChange(of: date, initial: true) { _, value in
                        frames.record(value, identity: identity)
                    }
                }
            }
            Text("Bash")
        }
    }
}
