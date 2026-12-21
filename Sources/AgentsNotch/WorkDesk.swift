import AppKit
import Combine
import NotchCore

enum DeskPage: Int, CaseIterable {
    case search, recap, signals, day
    var title: String {
        switch self {
        case .search: Loc.t("Search", "Поиск")
        case .recap: Loc.t("Catch up", "Сводка")
        case .signals: Loc.t("Alerts", "Сигналы")
        case .day: Loc.t("My day", "Мой день")
        }
    }
    var icon: String {
        switch self {
        case .search: "magnifyingglass"
        case .recap: "tray.full"
        case .signals: "waveform.path.ecg"
        case .day: "sun.horizon"
        }
    }
}

struct DeskDestination: Equatable {
    let token = UUID()
    var project: String?
    var scope = PanelScope.all
    var limits: Vendor?
}

private actor WorkReader {
    private var cursor = 0
    private struct Source: Equatable {
        let started: Double
        let cwd: String?
        let path: String
        let vendor: Vendor
        let child: Bool
    }
    private var caches: [String: (Source, FileReadCache<WorkReading>)] = [:]

    struct Batch: Sendable {
        var readings: [String: WorkReading] = [:]
        var summaries: [String: String] = [:]
    }

    /// The detail reader consumes a bounded tail. Limit the number of tails per minute as well.
    func read(_ agents: [Agent], completed: [Workday.Completion], files: Bool, commands: Bool,
              context: Bool, plan: Bool, inspect: Bool) -> Batch {
        var batch = Batch()
        let live = agents.filter { $0.state.isLive && $0.logPath != nil }.sorted { $0.id < $1.id }
        let book = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = Set(live.map(\.id))
        caches = caches.filter { ids.contains($0.key) }
        if inspect && !live.isEmpty {
            let count = min(5, live.count)
            for i in 0..<count where !Task.isCancelled {
                let agent = live[(cursor + i) % live.count]
                guard let path = agent.logPath else { continue }
                let source = Source(started: agent.startedAt, cwd: agent.cwd, path: path,
                                    vendor: agent.vendor, child: agent.parentId != nil)
                if caches[agent.id]?.0 != source { caches[agent.id] = (source, FileReadCache()) }
                batch.readings[agent.id] = caches[agent.id]?.1.read(path: path) {
                    let detail = files || commands ? DetailReader.activity(path: path, vendor: agent.vendor,
                        agentId: agent.parentId == nil ? nil : agent.id) : nil
                    let visible = AgentDetail(files: files ? detail?.files ?? [] : [],
                                              commands: commands ? detail?.commands ?? [] : [])
                    return WorkReading(agent: agent, detail: visible,
                        context: context ? ContextFill.read(path: path, vendor: agent.vendor) : nil)
                }
            }
            cursor = (cursor + count) % live.count
        }
        for item in completed.prefix(5) where !Task.isCancelled {
            guard let agent = book[item.agentID] else { continue }
            let detail = agent.logPath.flatMap { DetailReader.activity(path: $0, vendor: agent.vendor) }
            let filtered = AgentDetail(plan: plan ? detail?.plan ?? [] : [], files: files ? detail?.files ?? [] : [],
                                       commands: commands ? detail?.commands ?? [] : [])
            batch.summaries[agent.id] = FinishSummary.line(filtered, since: item.since.timeIntervalSince1970)
        }
        return batch
    }
}

@Observable @MainActor
final class WorkDesk {
    private(set) var day = Workday(started: Date())
    private(set) var reviewed = Date()
    private(set) var summaries: [String: String] = [:]
    private(set) var signals: [WorkSignal] = []
    private(set) var estimates: [WorkLimitTrend.Estimate] = []
    private(set) var clock = Date()
    private(set) var favorites = Set<String>()
    private(set) var recents: [String] = []
    private(set) var changes: [Agent] = []
    var signalCount: Int { signals.count + estimates.count }

    @ObservationIgnored private var trend = WorkLimitTrend()
    @ObservationIgnored private var readings: [String: WorkReading] = [:]
    @ObservationIgnored private var samples: [String: Date] = [:]
    @ObservationIgnored private var detailsAt: [String: Date] = [:]
    @ObservationIgnored private var visibility: Visibility?
    @ObservationIgnored private var nextScan = Date.distantPast
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var inspectWasActive = false
    @ObservationIgnored private var reader = WorkReader()
    @ObservationIgnored private weak var store: Store?
    @ObservationIgnored private var favoritesObserver: AnyCancellable?
    @ObservationIgnored private var limitsObserver: AnyCancellable?

    private struct Visibility: Equatable {
        let vendors: [Bool]
        let hidden: [String]
        let children, finished, files, commands, context, plan, alerts: Bool
        @MainActor init(_ settings: AppSettings) {
            vendors = Vendor.allCases.map(settings.listFilter.shows)
            hidden = settings.listFilter.hiddenProjects
            children = settings.rows.subagentTree != .hidden
            finished = settings.rows.showFinished
            files = settings.cardBlockShown(.files)
            commands = settings.cardBlockShown(.commands) && settings.cardBlockShown(.log)
            context = settings.cardBlockShown(.contextCost) || settings.rowPartShown(.context)
            plan = settings.cardBlockShown(.remaining) || settings.cardBlockShown(.done)
            alerts = settings.workAlerts
        }
    }

    func start(_ store: Store) {
        guard self.store == nil else { return }
        self.store = store
        favoritesObserver = store.settings.$deskFavorites.sink { [weak self] in self?.favorites = Set($0) }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let store = self.store else { return }
                self.clock = Date()
                self.sync(store.projects, settings: store.settings, now: self.clock)
                self.limits(store.usage.limits)
            }
        }
        timer?.tolerance = 8
        limitsObserver = store.usage.$limits.combineLatest(store.settings.$limits)
            .receive(on: RunLoop.main)
            .sink { [weak self] source, _ in self?.limits(source) }
    }

    func sync(_ projects: [ProjectNode], settings: AppSettings, now: Date = Date()) {
        let options = Visibility(settings)
        let changed = visibility != nil && visibility != options
        let people = settings.listFilter.apply(PanelActivity.visible(projects, hideChildren: !options.children))
        let rollover = !Calendar.current.isDate(day.started, inSameDayAs: now) || day.started > now
        if changed || rollover {
            monitor?.cancel()
            monitor = nil
            reader = WorkReader()
            let filter = settings.listFilter
            day.remove { !filter.includes(vendor: $0.vendor, project: $0.project, cwd: $0.cwd)
                || (!options.finished && $0.state == .done) || (!options.children && $0.parentId != nil) }
            readings = [:]; samples = [:]; detailsAt = [:]; summaries = [:]
            nextScan = .distantPast
            estimates = []; trend = WorkLimitTrend()
            if rollover { reviewed = now; recents = []; started = false }
        }
        visibility = options
        guard started || !people.isEmpty || rollover else { return }
        if !started {
            started = !people.isEmpty
            day = Workday(started: now)
            reviewed = now
            clock = now
        }
        day.observe(people, at: now, synchronizing: changed)
        let current = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = day.changes(since: reviewed).compactMap { current[$0.id] ?? archivedResult($0.id, settings: settings) }
        if changes != rows { changes = rows }
        let liveIDs = Set(people.filter(\.state.isLive).map(\.id))
        samples = samples.filter { liveIDs.contains($0.key) && now.timeIntervalSince($0.value) <= 600 }
        readings = readings.filter { samples[$0.key] != nil }
        publish(people, now: now)
        guard store != nil, monitor == nil else { return }
        var completedIDs = Set<String>()
        let completed = day.completions.reversed().filter {
            completedIDs.insert($0.agentID).inserted && detailsAt[$0.agentID] != $0.at
        }
        if liveIDs.isEmpty && inspectWasActive {
            reader = WorkReader()
            inspectWasActive = false
        }
        let inspect = options.alerts && now >= nextScan && !liveIDs.isEmpty
        guard inspect || !completed.isEmpty else { return }
        if inspect { inspectWasActive = true; nextScan = now.addingTimeInterval(60) }
        let archive = Array(day.archive.values.filter { !liveIDs.contains($0.id) && completedIDs.contains($0.id) })
        let reader = reader
        let lastFinish = day.completions.last
        monitor = Task { [weak self] in
            let result = await reader.read(people + archive, completed: completed, files: options.files,
                               commands: options.commands, context: options.context, plan: options.plan, inspect: inspect)
            guard !Task.isCancelled, let self else { return }
            self.monitor = nil
            for (id, reading) in result.readings {
                self.readings[id] = reading
                self.samples[id] = now
            }
            for item in completed where result.summaries[item.agentID] != nil {
                self.summaries[item.agentID] = result.summaries[item.agentID]
                self.detailsAt[item.agentID] = item.at
            }
            if let store = self.store {
                // Pick up finishes that arrived during the scan, including the rest of a large batch.
                if lastFinish != self.day.completions.last || completed.count > 5 {
                    self.sync(store.deskProjects, settings: store.settings)
                } else {
                    self.publish(PanelActivity.visible(store.deskProjects, hideChildren: !options.children), now: Date())
                }
            }
        }
    }

    private func limits(_ source: [VendorLimits]) {
        guard let settings = store?.settings, settings.workAlerts else { estimates = []; return }
        let filtered = source.filter { settings.listFilter.shows($0.vendor) }.compactMap(settings.displayedLimits)
        let next = trend.observe(filtered, at: Date())
        if estimates != next { estimates = next }
    }

    private func publish(_ agents: [Agent], now: Date) {
        let next = visibility?.alerts == true ? WorkSignal.evaluate(agents: agents, readings: readings, now: now) : []
        if signals != next { signals = next }
    }

    func archivedResult(_ id: String, settings: AppSettings) -> Agent? {
        guard settings.rows.showFinished, let a = day.archive[id], a.state == .done, a.parentId == nil,
              settings.listFilter.includes(vendor: a.vendor, project: a.project, cwd: a.cwd) else { return nil }
        return a
    }

    func markRead() { reviewed = Date(); changes = [] }
    func save(_ id: String) {
        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
        store?.settings.deskFavorites = favorites.sorted()
    }
    func used(_ id: String) {
        recents = [id] + recents.filter { $0 != id }.prefix(11)
    }
}
