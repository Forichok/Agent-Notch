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

private struct WorkLog: Sendable {
    let agent: Agent
    let path: String
    let generation: UUID

    func matches(_ next: Agent, path: String) -> Bool {
        self.path == path && agent.startedAt == next.startedAt && agent.cwd == next.cwd
            && agent.vendor == next.vendor && agent.parentId == next.parentId && agent.project == next.project
    }
}

private struct RunSummary: Sendable {
    let completion: Workday.Completion
    let line: String
    let reading: WorkReading
}

private actor WorkReader {
    private struct Cache {
        let generation: UUID
        let file = FileReadCache<WorkReading>()
        var turn: Int
        var stamp: FileStamp?
    }

    private var turn = 0
    private var caches: [String: Cache] = [:]

    func schedule(_ logs: [String: WorkLog]) -> [WorkLog] {
        caches = caches.filter { logs[$0.key]?.generation == $0.value.generation }
        for (id, log) in logs where caches[id] == nil {
            caches[id] = Cache(generation: log.generation, turn: turn)
        }
        turn += 1
        let oldest = logs.values.sorted {
            (caches[$0.agent.id]?.turn ?? turn, $0.agent.id) < (caches[$1.agent.id]?.turn ?? turn, $1.agent.id)
        }
        // Check the oldest logs at least once every eight polls. Shorten the sweep for smaller lists.
        let count = max(5, (oldest.count + 7) / 8, min(16, (oldest.count + 3) / 4))
        var early: [WorkLog] = []
        for log in oldest.dropFirst(count) {
            guard !Task.isCancelled, early.count < 5 else { break }
            guard let stamp = caches[log.agent.id]?.stamp, FileStamp(path: log.path) != stamp else { continue }
            early.append(log)
        }
        return early + oldest.prefix(count)
    }

    func read(_ logs: [WorkLog], files: Bool, commands: Bool, context: Bool) -> [String: WorkReading] {
        var readings: [String: WorkReading] = [:]
        for log in logs where !Task.isCancelled {
            let agent = log.agent
            guard var cache = caches[agent.id] else { continue }
            cache.turn = turn
            cache.stamp = FileStamp(path: log.path)
            readings[agent.id] = cache.file.read(path: log.path) {
                let detail = files || commands ? DetailReader.activity(path: log.path, vendor: agent.vendor,
                    agentId: agent.parentId == nil ? nil : agent.id, cwd: agent.cwd) : nil
                var visible = detail ?? AgentDetail()
                if !files { visible.files = [] }
                if !commands { visible.commands = [] }
                return WorkReading(agent: agent, detail: visible,
                    context: context ? ContextFill.read(path: log.path, vendor: agent.vendor) : nil)
            }
            caches[agent.id] = cache
        }
        return readings
    }

    func summarize(_ completed: [Workday.Finish], files: Bool, commands: Bool, plan: Bool) -> [String: RunSummary] {
        var summaries: [String: RunSummary] = [:]
        for finish in completed where !Task.isCancelled {
            var filtered = files || commands || plan ? DetailReader.activity(for: finish) ?? AgentDetail() : AgentDetail()
            if !files { filtered.files = [] }
            if !commands { filtered.commands = [] }
            if !plan { filtered.plan = [] }
            summaries[finish.agent.id] = RunSummary(completion: finish.completion, line: FinishSummary.line(filtered),
                reading: WorkReading(agent: finish.agent, detail: filtered, context: nil))
        }
        return summaries
    }
}

@Observable @MainActor
final class WorkDesk {
    private static let scanInterval: TimeInterval = 60
    private static let timerTolerance: TimeInterval = 8

    private(set) var day = Workday(started: Date())
    private(set) var reviewed = Date()
    private var results: [String: RunSummary] = [:]
    private(set) var signals: [WorkSignal] = []
    private(set) var confirmedEdits: [Agent.ID: [String: Double]] = [:]
    private(set) var laterEdits: [LaterEdit] = []
    private(set) var estimates: [WorkLimitTrend.Estimate] = []
    private(set) var clock = Date()
    private(set) var favorites = Set<String>()
    private(set) var recents: [String] = []
    private(set) var changes: [Agent] = []
    var signalCount: Int { signals.count + Set(laterEdits.map(\.agentID)).count + estimates.count }

    @ObservationIgnored private var trend = WorkLimitTrend()
    @ObservationIgnored private var logs: [String: WorkLog] = [:]
    @ObservationIgnored private var readings: [String: WorkReading] = [:]
    @ObservationIgnored private var samples: [String: Date] = [:]
    @ObservationIgnored private var visibility: Visibility?
    @ObservationIgnored private var nextScan = Date.distantPast
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var absence = DeskAbsence()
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
        absence.observe(now: Date(), idle: DeskAbsence.idleTime())
        favoritesObserver = store.settings.$deskFavorites.sink { [weak self] in self?.favorites = Set($0) }
        timer = Timer.scheduledTimer(withTimeInterval: Self.scanInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let store = self.store else { return }
                self.clock = Date()
                self.absence.observe(now: self.clock, idle: DeskAbsence.idleTime())
                self.sync(store.projects, settings: store.settings, now: self.clock)
                self.limits(store.usage.limits)
            }
        }
        timer?.tolerance = Self.timerTolerance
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
            logs = [:]; readings = [:]; samples = [:]
            if rollover || visibility?.files != options.files || visibility?.commands != options.commands ||
                visibility?.plan != options.plan {
                results = [:]
            } else {
                results = results.filter { day.latest[$0.key]?.completion == $0.value.completion }
            }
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
        let visible = people.filter { !$0.interrupted && (options.children || $0.parentId == nil) }
        retainLogs(options.alerts ? visible : [], now: now)
        publish(visible, now: now)
        guard store != nil, monitor == nil else { return }
        let completed = pendingFinishes()
        if logs.isEmpty && inspectWasActive {
            reader = WorkReader()
            inspectWasActive = false
        }
        let inspect = options.alerts && (options.files || options.commands || options.context) && now >= nextScan && !logs.isEmpty
        guard inspect || !completed.isEmpty else { return }
        if inspect {
            inspectWasActive = true
            // A timer tick that fires late shortens the gap before the next tick.
            nextScan = now.addingTimeInterval(Self.scanInterval - Self.timerTolerance)
        }
        let reader = reader
        let logs = inspect ? logs : [:]
        monitor = Task(priority: .utility) { [weak self] in
            await self?.scan(reader, logs: logs, completed: completed, options: options, now: now)
        }
    }

    /// Only My Day asks for a historical result. Catch up always represents the current run.
    func summary(for agent: Agent, historical: Bool = false) -> String? {
        guard agent.state == .done, !agent.interrupted, let result = results[agent.id],
              day.latest[agent.id]?.completion == result.completion,
              historical || day.changed[agent.id] == result.completion.at else { return nil }
        if let edit = laterEdits.first(where: { $0.agentID == agent.id }) {
            return Loc.t("Edited after tests", "Правки после тестов") + " · " + (edit.file as NSString).lastPathComponent
        }
        return result.line
    }

    private func pendingFinishes() -> [Workday.Finish] {
        var pending: [Workday.Finish] = []
        var seen = Set<Agent.ID>()
        for item in day.completions.reversed() where seen.insert(item.agentID).inserted {
            guard results[item.agentID]?.completion != item, let finish = day.latest[item.agentID] else { continue }
            pending.append(finish)
            if pending.count == 5 { break }
        }
        return pending
    }

    private func retainLogs(_ people: [Agent], now: Date) {
        var current: [String: WorkLog] = [:]
        for agent in people where agent.state.isLive && current[agent.id] == nil {
            guard let path = agent.logPath else { continue }
            let generation = logs[agent.id].flatMap { $0.matches(agent, path: path) ? $0.generation : nil } ?? UUID()
            current[agent.id] = WorkLog(agent: agent, path: path, generation: generation)
        }
        samples = samples.filter { id, sampled in
            guard let log = current[id] else { return false }
            return log.generation == logs[id]?.generation && now.timeIntervalSince(sampled) <= 600
        }
        readings = readings.filter { samples[$0.key] != nil }
        logs = current
    }

    private func summarize(_ reader: WorkReader, completed: [Workday.Finish], options: Visibility) async {
        guard !completed.isEmpty, !Task.isCancelled, let settings = store?.settings, Visibility(settings) == options else { return }
        let result = await reader.summarize(completed, files: options.files, commands: options.commands, plan: options.plan)
        guard !Task.isCancelled, Visibility(settings) == options else { return }
        for item in completed where day.latest[item.agent.id]?.completion == item.completion {
            results[item.agent.id] = result[item.agent.id]
        }
    }

    private func scan(_ reader: WorkReader, logs: [String: WorkLog],
                      completed: [Workday.Finish], options: Visibility, now: Date) async {
        await summarize(reader, completed: completed, options: options)
        var scheduled: [WorkLog] = []
        if !Task.isCancelled, !logs.isEmpty, let store, Visibility(store.settings) == options {
            scheduled = await reader.schedule(logs)
        }
        var readings: [String: WorkReading] = [:]
        for start in stride(from: 0, to: scheduled.count, by: 5) {
            guard !Task.isCancelled else { return }
            guard let store else { break }
            if start > 0 {
                // Release the reader between small batches so new finishes can be summarized here.
                await summarize(reader, completed: pendingFinishes(), options: options)
            }
            guard !Task.isCancelled, Visibility(store.settings) == options else { break }
            let batch = scheduled[start..<min(start + 5, scheduled.count)].filter {
                self.logs[$0.agent.id]?.generation == $0.generation
            }
            let result = await reader.read(batch, files: options.files, commands: options.commands, context: options.context)
            readings.merge(result, uniquingKeysWith: { _, latest in latest })
        }
        guard !Task.isCancelled else { return }
        monitor = nil
        guard let store else { return }
        let currentOptions = Visibility(store.settings)
        let projects = store.deskProjects
        let publishedAt = max(now, Date())
        if currentOptions != options {
            sync(projects, settings: store.settings, now: publishedAt)
            return
        }
        let visible = PanelActivity.visible(projects, hideChildren: !options.children)
            .filter { !$0.interrupted && (options.children || $0.parentId == nil) }
        retainLogs(options.alerts ? visible : [], now: publishedAt)
        for (id, reading) in readings where self.logs[id] != nil && self.logs[id]?.generation == logs[id]?.generation {
            self.readings[id] = reading
            samples[id] = now
        }
        if !pendingFinishes().isEmpty {
            sync(projects, settings: store.settings, now: publishedAt)
        } else {
            publish(visible, now: publishedAt)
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
        // Only a finished run can need review. A live session can still be the later writer.
        var available: [Agent.ID: WorkReading] = [:]
        var completed = Set<Agent.ID>()
        if let options = visibility, options.alerts, options.files {
            available = readings
            if options.finished {
                for (id, result) in results where day.latest[id]?.completion == result.completion
                    && day.changed[id] == result.completion.at && day.archive[id]?.state == .done {
                    available[id] = result.reading
                    completed.insert(id)
                }
            }
        }
        let writes = available.mapValues(\.confirmedEdits).filter { !$0.value.isEmpty }
        if confirmedEdits != writes { confirmedEdits = writes }
        let later = completed.isEmpty || visibility?.commands != true ? []
            : LaterEdit.evaluate(readings: available, now: now.timeIntervalSince1970)
            .filter { completed.contains($0.agentID) }
        if later != laterEdits { laterEdits = later }
    }

    func archivedResult(_ id: String, settings: AppSettings) -> Agent? {
        guard settings.rows.showFinished, let a = day.archive[id], a.state == .done, a.parentId == nil,
              settings.listFilter.includes(vendor: a.vendor, project: a.project, cwd: a.cwd) else { return nil }
        return a
    }

    func returnSince(now: Date = Date()) -> Date? {
        let statuses = changes.compactMap { day.changed[$0.id] }
        let edits = laterEdits.map { Date(timeIntervalSince1970: $0.editedAt) }
        let requests = store.map { store in
            DeskAttention(store: store).requests.compactMap { item -> Date? in
                guard case let .request(ask, _) = item.route else { return nil }
                return Date(timeIntervalSince1970: ask.at)
            }
        } ?? []
        return absence.take(at: now, reviewed: reviewed, events: statuses + edits + requests)
    }

    func markRead() { reviewed = Date(); changes = [] }
    func save(_ id: String) {
        guard !id.hasPrefix("r/") else { return }
        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
        store?.settings.deskFavorites = favorites.sorted()
    }
    func used(_ id: String) {
        guard !id.hasPrefix("r/") else { return }
        recents = [id] + recents.filter { $0 != id }.prefix(11)
    }
}
