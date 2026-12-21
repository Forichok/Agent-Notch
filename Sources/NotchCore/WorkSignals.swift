import Foundation

/// Minimal facts retained after a log read. No command bodies, prompts or response text.
public struct WorkReading: Sendable {
    public let contextPercent: Int?
    let failures: Int
    let failedAt: Double?
    let files: [String: Double]

    public init(agent: Agent, detail: AgentDetail?, context: ContextUsage?) {
        if let context, context.windowTokens > 0, context.usedTokens >= 0 {
            contextPercent = Int(min(context.percent, 100))
        } else { contextPercent = nil }
        let last = detail?.commands.last
        if let last, last.ok == false, !last.command.isEmpty, let detail {
            let matching = detail.commands.reversed().prefix {
                $0.ok == false && $0.command == last.command && ($0.at ?? 0) >= max(agent.startedAt, (last.at ?? 0) - 900)
            }
            failures = matching.count
            failedAt = last.at
        } else {
            failures = 0
            failedAt = nil
        }
        var times = [String: Double]()
        for file in detail?.files ?? [] {
            guard let stamp = file.at, stamp >= agent.startedAt, !file.path.isEmpty else { continue }
            let path: String
            if file.path.hasPrefix("/") { path = file.path }
            else if let cwd = agent.cwd, cwd.hasPrefix("/") { path = cwd + "/" + file.path }
            else { continue }
            let key = URL(fileURLWithPath: path).standardizedFileURL.path
            times[key] = max(stamp, times[key] ?? 0)
        }
        files = times
    }
}

public struct WorkSignal: Equatable, Identifiable, Sendable {
    public enum Kind: String, Sendable { case repeated, overlap, context, quiet }
    public let kind: Kind
    public let agentIDs: [String]
    public let amount: Int
    public let file: String?
    public var id: String { kind.rawValue + "-" + agentIDs.joined(separator: "/") + "-" + (file ?? "") }

    public static func evaluate(agents: [Agent], readings: [String: WorkReading], now: Date) -> [Self] {
        let t = now.timeIntervalSince1970
        var result: [Self] = []
        var owners: [String: Set<String>] = [:]
        for a in agents where a.state.isLive {
            let elapsed = t - max(a.lastAt, a.startedAt)
            if a.state == .working, a.helperCount == 0, max(a.lastAt, a.startedAt) > 0, elapsed >= 900 {
                result.append(Self(kind: .quiet, agentIDs: [a.id], amount: Int(min(elapsed / 60, 100000)), file: nil))
            }
            guard let r = readings[a.id] else { continue }
            if let p = r.contextPercent, p >= 85 {
                result.append(Self(kind: .context, agentIDs: [a.id], amount: p, file: nil))
            }
            if r.failures >= 3, let at = r.failedAt, (0...900).contains(t - at) {
                result.append(Self(kind: .repeated, agentIDs: [a.id], amount: r.failures, file: nil))
            }
            for (file, at) in r.files where (0...600).contains(t - at) {
                owners[file, default: []].insert(a.id)
            }
        }
        for (file, ids) in owners where ids.count > 1 {
            result.append(Self(kind: .overlap, agentIDs: ids.sorted(), amount: ids.count, file: file))
        }
        let rank: [Kind: Int] = [.overlap: 0, .repeated: 1, .context: 2, .quiet: 3]
        return result.sorted { (rank[$0.kind]!, $0.id) < (rank[$1.kind]!, $1.id) }
    }
}

public struct WorkLimitTrend: Sendable {
    public struct Estimate: Sendable, Equatable {
        public let vendor: Vendor
        public let window: String
        public let minutes: Int
    }
    private struct Sample: Sendable {
        let time: Date
        let used: Double
        let reset: Date
    }
    private var samples: [String: [Sample]] = [:]
    public init() {}

    /// Only extrapolate measured usage within one reset window. Discard old, flat or stale samples.
    public mutating func observe(_ limits: [VendorLimits], at now: Date) -> [Estimate] {
        var estimates: [Estimate] = []
        var fresh: [String: [Sample]] = [:]
        for source in limits where (0...900).contains(now.timeIntervalSince(source.updatedAt)) {
            for w in source.windows {
                guard let reset = w.resetsAt, reset > now, (0...100).contains(w.usedPercent) else { continue }
                let key = source.vendor.rawValue + "/" + w.label
                var series = (samples[key] ?? []).filter {
                    abs($0.reset.timeIntervalSince(reset)) < 60 && (0...3600).contains(now.timeIntervalSince($0.time))
                }
                if let p = series.last, p.used > w.usedPercent { series = [] }
                if series.last?.time != source.updatedAt {
                    series.append(Sample(time: source.updatedAt, used: w.usedPercent, reset: reset))
                }
                fresh[key] = series
                guard let base = series.first, w.usedPercent >= 60, w.usedPercent < 100 else { continue }
                let elapsed = source.updatedAt.timeIntervalSince(base.time)
                let delta = w.usedPercent - base.used
                guard elapsed >= 120, delta >= 1 else { continue }
                let remaining = (100 - w.usedPercent) * elapsed / delta
                let deadline = source.updatedAt.addingTimeInterval(remaining)
                let left = deadline.timeIntervalSince(now)
                guard left > 0, left <= 5400, deadline < reset else { continue }
                estimates.append(Estimate(vendor: source.vendor, window: w.label, minutes: max(1, Int(ceil(left / 60)))))
            }
        }
        samples = fresh
        return estimates
    }
}
