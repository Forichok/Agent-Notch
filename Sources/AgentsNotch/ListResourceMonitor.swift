import Combine
import Foundation
import NotchCore

/// One sampling task serves every active viewport. A sample is shared by all its process's rows.
@MainActor
final class ListResourceMonitor: ObservableObject {
    typealias Source = ProcessReading.Source
    typealias Samples = [Agent.ID: SessionResources.Reading]
    typealias Sampler = @Sendable ([Agent]) async -> Samples

    struct Trend: Equatable {
        let source: Source
        let reading: SessionResources.Reading
        let number: Int?
        let time: Date
        let history: [Double]
        var shared: Bool { reading.measurement.scope == .sharedCodexProcess }
    }

    private struct Result: Equatable {
        let source: Source
        let trend: Trend?
    }

    private let sampler: Sampler
    private var task: Task<Void, Never>?
    private let defaultObserver = UUID()
    private var viewports: [UUID: [Agent]] = [:]
    private var agents: [Agent] = []
    private var sharedNumbers: [SessionResources.ProcessKey: Int] = [:]
    private var samples: [SessionResources.ProcessKey: [Double]] = [:]
    @Published private var results: [Agent.ID: Result] = [:]
    var running: Bool { task != nil }

    init(sampler: @escaping Sampler = { await SessionResources.sample(for: $0) }) {
        self.sampler = sampler
    }

    deinit { task?.cancel() }

    func trend(for agent: Agent) -> Trend? {
        guard let entry = results[agent.id], entry.source == Source(agent, enabled: true) else { return nil }
        return entry.trend
    }

    func unavailable(_ agent: Agent) -> Bool {
        guard let entry = results[agent.id], entry.source == Source(agent, enabled: true) else { return false }
        return entry.trend == nil
    }

    func observe(_ visible: [Agent]?) {
        observe(visible, from: defaultObserver)
    }

    /// An empty viewport stays in the visit. The last departing view ends it.
    func observe(_ visible: [Agent]?, from observer: UUID) {
        guard visible != nil || viewports[observer] != nil else { return }
        viewports[observer] = visible
        if viewports.isEmpty { sharedNumbers.removeAll() }
        // A replacement row can arrive before another view releases its old source.
        // Prefer the latest submission. Results still have to match the full source.
        let rows = (visible ?? []) + viewports.filter { $0.key != observer }.values.joined()
        var seen = Set<Agent.ID>()
        agents = rows.filter { Source($0, enabled: true) != nil && seen.insert($0.id).inserted }
        guard !agents.isEmpty else {
            task?.cancel()
            task = nil
            if !results.isEmpty { results = [:] }
            samples.removeAll()
            return
        }
        let current = Dictionary(uniqueKeysWithValues: agents.map { ($0.id, $0) })
        let retained = results.filter { id, entry in
            guard let agent = current[id] else { return false }
            return entry.source == Source(agent, enabled: true)
        }
        if results != retained { results = retained }
        guard task == nil else { return }
        task = Task { [weak self, sampler] in
            while !Task.isCancelled, let rows = self?.agents, !rows.isEmpty {
                let next = ContinuousClock.now.advanced(by: .seconds(2))
                let batch = await sampler(rows)
                guard !Task.isCancelled, let current = self?.agents else { return }
                self?.update(from: rows, visible: current, batch: batch)
                do { try await Task.sleep(until: next, clock: .continuous) }
                catch { return }
            }
        }
    }

    /// Keep a small, process-keyed history. The same number always denotes the
    /// same process during this visit, even after scrolling past its other sessions.
    func update(from batchAgents: [Agent], visible: [Agent], batch: Samples, at time: Date = .now) {
        let current = Dictionary(visible.map { ($0.id, Source($0, enabled: true)) }, uniquingKeysWith: { first, _ in first })
        var next = [Agent.ID: Result]()
        var histories = [SessionResources.ProcessKey: [Double]]()
        for row in batchAgents {
            guard let source = Source(row, enabled: true), current[row.id] == source else { continue }
            let trend = batch[row.id].map { reading -> Trend in
                let process = reading.process
                let value = reading.measurement
                let history = histories[process] ?? (Array((samples[process] ?? []).suffix(9)) + [value.cpuPercent])
                histories[process] = history
                if value.scope == .sharedCodexProcess && sharedNumbers[process] == nil {
                    sharedNumbers[process] = sharedNumbers.count + 1
                }
                return Trend(source: source, reading: reading, number: sharedNumbers[process], time: time, history: history)
            }
            next[row.id] = Result(source: source, trend: trend)
        }
        samples = histories
        if results != next { results = next }
    }
}
