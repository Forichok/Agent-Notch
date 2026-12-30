import AppKit
import Combine
import NotchCore

/// Live agents read straight from the Claude Code and Codex session logs and ZCode's session store on this Mac, plus what the hooks report.
@MainActor
final class Store: ObservableObject {
    let settings: AppSettings
    private let hookInstaller: HookInstaller
    init(settings: AppSettings? = nil, hookInstaller: HookInstaller = HookInstaller()) {
        self.settings = settings ?? .shared
        self.hookInstaller = hookInstaller
        usage.readsCost = { [weak self] in self?.settings.rowPartShown(.cost) ?? false }
        usage.limitThreshold = { [weak self] in self?.settings.limits.warningPercent ?? 80 }
        usage.onSound = { [weak self] event in self?.play(event) }
        retentionChanges = self.settings.$appearance.map(\.finishedMinutes).removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.publishHookExpiry() }
        finisher.wantsNoticeFor = { [weak self] agent in
            guard let self else { return false }
            return self.settings.finishToast && !self.settings.presentationMode && self.includesForAttention(agent)
        }
        finisher.wantsSoundFor = { [weak self] agent in
            guard let self else { return false }
            return self.settings.sounds && !self.settings.presentationMode && self.includesForAttention(agent)
                && !self.settings.soundEvents[.agentFinished].isEmpty && self.settings.soundEvents.volume > 0
        }
        finisher.onSound = { [weak self] in self?.play(.agentFinished) }
        finishToastChanges = self.settings.$finishToast.dropFirst().sink { [weak self] enabled in
            if !enabled { self?.finisher.cancelNotices() }
        }
        automaticSoundChanges = self.settings.$sounds.dropFirst().sink { [weak self] enabled in
            if !enabled { self?.finisher.cancelSounds() }
        }
        presentationChanges = self.settings.$presentationMode.dropFirst().sink { [weak self] enabled in
            guard let self, enabled else { return }
            self.finisher.cancel()
            self.checkingEdits.removeAll()
            let now = Date().timeIntervalSince1970
            self.refreshAttentionReminders(self.hookOutput(now: now).agents, now: now, presenting: true)
        }
    }

    @Published private(set) var agents: [Agent] = [] {
        didSet { rememberHookOutput() }
    }
    @Published var selected: Agent.ID?
    @Published private(set) var hooks = HookState() {
        didSet {
            let first = hooks.pending.first(where: { $0.delivery == .waiting })?.ticket
            if first != hinted?.ticket { hinted = nil }
            rememberHookOutput()
        }
    }
    /// The request the hotkeys answer and since when it has been the one shown with them.
    private var hinted: (ticket: Int, since: Double)?
    @Published var listJump = 0
    /// A mounted row may be scrolled out of the viewport. Restart the grace period when it reappears.
    func showingShortcut(for ticket: Int?) {
        guard ticket != hinted?.ticket else { return }
        hinted = ticket.map { ($0, Date().timeIntervalSince1970) }
    }

    /// When the list panel was last opened; nil while it is closed. Set by NotchController.
    var listShownAt: Double?
    /// Set by MenuWatcher when the frontmost app's menu reaches the wing.
    @Published var menuCramped = false
    var forceCramped = false
    /// Called when something new starts waiting for you.
    var onNewAsk: (() -> Void)?
    var onAttentionReminder: ((AttentionReminder) -> Bool)?
    @Published private(set) var requestsOnlySessions: Set<Agent.ID> = []

    /// Announces agents that finish; NotchController shows its notices as a toast.
    let finisher = FinishNotifier()
    private var route = AnswerRoute()
    let usage = UsageModel()
    let listResources = ListResourceMonitor()
    let activity = PanelActivity()
    let desk = WorkDesk()
    /// A receipt belongs to a single ticket, never to the session's next request.
    let deskReceipts = PassthroughSubject<DeskReceipt, Never>()
    @Published var destination: DeskDestination?
    private let scanner = LogScanner()
    private let names = ProjectNames()
    private let queue = DispatchQueue(label: "agents-notch.scan", qos: .utility)
    private var polling = false
    private var pollCompletions: [() -> Void] = []
    private var timer: Timer?
    private var livenessTimer: Timer?
    private var retentionTimer: Timer?
    private var retentionExpiry: Date?
    private var hookPublication = HookOutputPublication()
    private var hookExpiryTimer: Timer?
    private var retentionChanges: AnyCancellable?
    private var finishToastChanges: AnyCancellable?
    private var automaticSoundChanges: AnyCancellable?
    private var presentationChanges: AnyCancellable?
    private var watcher: FileWatcher?
    private var processWatcher: ProcessWatcher?
    private var watchedPaths: [String] = []
    private var watchedRoots: [String] = []
    private var pendingChanges: FileChanges?
    private var server: HookServer?
    private(set) var editTargets = EditOverlap.Targets()
    @Published private(set) var editIdentities = EditOverlap.Identities()
    private var editLookup: Task<Void, Never>?
    private var checkingEdits: [Int: UUID] = [:]
    private var deliverySounds: [Int: SoundEvent] = [:]
    private var deliveryAudit: [Int: (HookEvent, HookDecision)] = [:]
    // HookServer issues positive tickets. Negative ones exist only in snapshots and UI tests.
    private var fakeTicket = Int.min
    private var soundWatcher = SoundAgentWatcher()
    private var sessionSounds = SessionSoundPolicy()
    private var silentFinishes = Set<Agent.ID>()
    private var requestInspection = RequestInspectionSound()
    private var reminderSchedule = AttentionReminderSchedule()

    private func play(_ event: SoundEvent, for id: Agent.ID? = nil, request: DeskRequestID? = nil) {
        guard !settings.presentationMode,
              id.map({ sessionSounds.allows(event, for: $0) }) ?? true,
              !event.isAttentionRequest || !requestInspection.suppresses(request) else { return }
        SoundPlayer.shared.play(event, settings: settings)
    }

    func setRequestsOnly(_ enabled: Bool, for id: Agent.ID) {
        if enabled {
            let now = Date().timeIntervalSince1970
            guard let agent = hookOutput(now: now).agents.first(where: { $0.id == id }) else { return }
            sessionSounds.enable(for: agent, now: now)
        } else {
            sessionSounds.disable(for: id)
        }
        publishRequestsOnly()
    }

    private func publishRequestsOnly() {
        let next = sessionSounds.active
        if next != requestsOnlySessions { requestsOnlySessions = next }
    }

    func showRequestInInspector(_ id: DeskRequestID) {
        guard id.resolve(in: hooks.pending)?.delivery == .waiting else { return }
        requestInspection.show(id)
        markRequestSeen(id)
    }

    func hideRequestInInspector(_ id: DeskRequestID) {
        requestInspection.hide(id)
    }

    func markRequestSeen(_ id: DeskRequestID) {
        guard id.resolve(in: hooks.pending)?.delivery == .waiting else { return }
        reminderSchedule.markSeen(.hook(id.ticket))
    }

    func markWaitingSessionSeen(_ id: Agent.ID) {
        guard let agent = shown.first(where: { $0.id == id && $0.state == .waiting && $0.hasPendingAsk }),
              !hooks.pending.contains(where: { $0.event.agentKey == id }) else { return }
        reminderSchedule.markSeen(AttentionReminderSchedule.Candidate(waiting: agent, eligible: true, hooks: hooks).id)
    }

    private func includesForAttention(_ agent: Agent) -> Bool {
        settings.listFilter.includes(vendor: agent.vendor, project: agent.project, cwd: agent.cwd)
    }

    func refreshAttentionReminders(_ rows: [Agent], now: Double, deliver: Bool = false, presenting: Bool? = nil) {
        let quiet = presenting ?? settings.presentationMode
        let held = Set(hooks.pending.map(\.event.agentKey))
        let owners = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let requests = hooks.pending.filter { $0.delivery == .waiting && !$0.event.answeredElsewhere }
        let filter = settings.listFilter
        let hooked = requests.map { ask in
            let owner = owners[ask.event.agentKey]
            let visible = !filter.shouldPass(ask.event, project: names.name(for: ask.event.cwd),
                                             answerFromNotch: settings.answerFromNotch, owner: owner)
            return AttentionReminderSchedule.Candidate(id: .hook(ask.ticket), requestedAt: ask.at,
                                                        expiresAt: ask.at + Double(HookInstaller.wait), eligible: visible && !quiet)
        }
        let native = rows.filter { $0.state == .waiting && $0.hasPendingAsk && !held.contains($0.id) }.map { agent in
            AttentionReminderSchedule.Candidate(waiting: agent, eligible: !quiet &&
                !soundWatcher.hasResolvedRequest(for: agent.id) && includesForAttention(agent), hooks: hooks)
        }
        let due = reminderSchedule.update(hooked + native, now: now, deliver: deliver)
        for id in due {
            let reminder: AttentionReminder
            switch id {
            case .hook(let ticket):
                guard let ask = requests.first(where: { $0.ticket == ticket }) else { continue }
                reminder = .request(DeskRequestID(ask))
            case .waiting:
                reminder = .session(id)
            }
            if onAttentionReminder?(reminder) == true { reminderSchedule.markSeen(id) }
        }
    }

    private func updateSessionSounds(_ rows: [Agent], now: Double) {
        let sounds = soundWatcher.updateAttributed(settings.visibleAgents(rows, store: self))
        let finishingPolicy = sessionSounds
        sessionSounds.update(rows)
        publishRequestsOnly()
        let suppressed = silentFinishes
        silentFinishes.removeAll()
        var finishes: [Agent] = []
        var played = Set<SoundEvent>()
        for sound in sounds {
            let id = sound.agent.id
            let event = sound.event
            if event == .agentFinished {
                if !suppressed.contains(id), finishingPolicy.allows(event, for: id) { finishes.append(sound.agent) }
                continue
            }
            guard sessionSounds.allows(event, for: id) else { continue }
            if event.isAttentionRequest,
               let ask = hooks.pending.first(where: { $0.event.agentKey == id && $0.delivery == .waiting }),
               requestInspection.suppresses(DeskRequestID(ask)) { continue }
            if played.insert(event).inserted { play(event) }
        }
        finisher.check(settings.listFilter.apply(rows), sounds: finishes, now: now)
    }

    func visibilityChanged() {
        passHiddenRequests()
        soundWatcher.seed(shown)
        let now = Date().timeIntervalSince1970
        refreshAttentionReminders(hookOutput(now: now).agents, now: now)
    }

    /// Agents as drawn: the logs with open requests and on-screen prompts laid over.
    var shown: [Agent] { settings.visibleAgents(hooks.apply(to: agents, now: Date().timeIntervalSince1970, finishedRetention: Double(settings.appearance.finishedMinutes) * 60, project: names.name(for:)), store: self) }

    /// Applying hooks here has no approval or read side effects.
    func mobileAgents(_ daily: [Agent], now: Double) -> [Agent] {
        hooks.apply(to: daily, now: now, finishedRetention: 86_400, project: names.name(for:))
    }

    /// Pending delivery failures stay in the approval list only, never in the daily archive or launch menu.
    var deskProjects: [ProjectNode] { settings.projects(from: settings.listFilter.apply(shown)) }
    var projects: [ProjectNode] { settings.projects(from: shown) }
    var layout: WingLayout { Wing.configuredLayout(projects, cramped: forceCramped || menuCramped, prefs: settings.wingDisplay) }
    /// The layout as it would be drawn with room to spare: the width MenuWatcher has to keep clear.
    var fullLayout: WingLayout { Wing.configuredLayout(projects, cramped: false, prefs: settings.wingDisplay) }

    func useFixture(_ fixture: [Agent], asks: [HookEvent] = [], askAge: Double = 0, delivery: AnswerDelivery = .waiting, deliveries: [AnswerDelivery] = []) {
        agents = fixture
        var tickets: [Int] = []
        for e in asks {
            let now = Date().timeIntervalSince1970 - askAge
            if e.isPromptShown {
                _ = hooks.receive(e, ticket: nil, now: now)
                continue
            }
            fakeTicket += 1
            _ = hooks.receive(e, ticket: fakeTicket, now: now)
            tickets.append(fakeTicket)
        }
        for (index, ticket) in tickets.enumerated() {
            let status = deliveries.indices.contains(index) ? deliveries[index] : delivery
            if status != .waiting, let ask = hooks.pending.first(where: { $0.ticket == ticket }) {
                _ = hooks.send(ask)
                hooks.delivery(ticket, status)
            }
        }
    }

    func start() {
        usage.start()
        processWatcher = ProcessWatcher { [weak self] in
            Task { @MainActor in self?.poll(changes: .processes) }
        }
        watch(scanner.watchPaths)
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.watcher?.isWatching == false { self?.watchedPaths = [] }
                self?.processWatcher?.repair()
                self?.poll()
            }
        }
        do {
            try startHooks()
        } catch {
            NSLog("agents-notch: hook socket failed: \(error)")
            play(.operationFailed)
        }
    }

    /// One scan now; the callback runs on the main actor after the agents are published.
    private func watch(_ paths: [String]) {
        let targets = FileWatcher.roots(for: paths, shallowPaths: scanner.watchRootPaths)
        guard paths != watchedPaths || targets != watchedRoots || watcher?.hasReplacedDirectory == true else { return }
        watchedPaths = paths
        watchedRoots = targets
        watcher = FileWatcher(paths: paths, shallowPaths: scanner.watchRootPaths,
                              sqliteDatabasePath: scanner.watchDatabasePath) { [weak self] changes in
            Task { @MainActor in self?.poll(changes: changes) }
        }
    }

    private func hookOutput(now: Double) -> (agents: [Agent], nextExpiry: Double?) {
        hooks.output(for: agents, now: now, finishedRetention: Double(settings.appearance.finishedMinutes) * 60,
                     project: names.name(for:))
    }

    private func rememberHookOutput() {
        let now = Date().timeIntervalSince1970
        let output = hookOutput(now: now)
        prepareEditTargets(output.agents)
        _ = hookPublication.update(output.agents)
        scheduleHookExpiry(output.nextExpiry)
        refreshAttentionReminders(output.agents, now: now)
    }

    /// A scan can leave both stored properties unchanged while a hook-ended turn or shown prompt expires.
    private func publishHookExpiry() {
        let now = Date().timeIntervalSince1970
        let output = hookOutput(now: now)
        if hookPublication.update(output.agents) { objectWillChange.send() }
        scheduleHookExpiry(output.nextExpiry)
        refreshAttentionReminders(output.agents, now: now)
    }

    private func scheduleHookExpiry(_ expiry: Double?) {
        if let expiry, let timer = hookExpiryTimer, timer.isValid,
           timer.fireDate == Date(timeIntervalSince1970: expiry) { return }
        hookExpiryTimer?.invalidate()
        hookExpiryTimer = nil
        guard let expiry else { return }
        let timer = Timer(fire: Date(timeIntervalSince1970: expiry), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishHookExpiry() }
        }
        hookExpiryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func updateLivenessTimer() {
        // A standalone hook listener has no scanner or process watcher running.
        guard timer != nil else { return }
        let live = agents.contains { $0.state != .done } || !hooks.pending.isEmpty || watcher?.isWatching != true
        let interval = watcher?.isWatching == true ? FileChanges.activeLogInterval : 1.5
        if live, livenessTimer?.timeInterval != interval {
            livenessTimer?.invalidate()
            livenessTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.poll(changes: self.watcher?.isWatching == true ? .activeLogs : .full)
                }
            }
        } else if !live {
            livenessTimer?.invalidate()
            livenessTimer = nil
        }
        retentionTimer?.invalidate()
        retentionTimer = nil
        if !live, let expiry = retentionExpiry {
            let timer = Timer(fire: max(expiry, Date().addingTimeInterval(0.001)), interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll(changes: .paths([])) }
            }
            retentionTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func poll(then done: (() -> Void)? = nil, changes: FileChanges = .full) {
        if let done { pollCompletions.append(done) }
        if polling {
            pendingChanges = pendingChanges.map { $0.merging(changes) } ?? changes
            return
        }
        polling = true
        let scanner = scanner
        let retention = Double(settings.appearance.finishedMinutes) * 60
        queue.async {
            let next = scanner.poll(finishedRetention: retention, changes: changes)
            let paths = changes == .paths([]) || changes == .activeLogs ? nil : scanner.watchPaths
            let expiry = scanner.nextRetentionExpiry
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.polling = false
                if let next {
                    if next.sorted(by: { $0.id < $1.id }) != self.agents.sorted(by: { $0.id < $1.id }) { self.agents = next }
                }
                // Age failed requests even when the scanner has no changed snapshot.
                // Expire on a copy: writing `hooks` back unchanged would redraw every surface on each scan.
                var hooks = self.hooks
                let stale = hooks.expire(agents: self.agents, now: Date().timeIntervalSince1970)
                if !stale.isEmpty { self.hooks = hooks }
                for ticket in stale { self.deliverySounds[ticket] = nil }
                if let timer = self.hookExpiryTimer, timer.fireDate <= Date() { self.publishHookExpiry() }
                let now = Date().timeIntervalSince1970
                let rows = self.hookOutput(now: now).agents
                if next != nil { self.updateSessionSounds(rows, now: now) }
                self.refreshAttentionReminders(rows, now: now, deliver: true)
                if let paths { self.watch(paths) }
                self.retentionExpiry = expiry
                self.updateLivenessTimer()
                if let pending = self.pendingChanges {
                    self.pendingChanges = nil
                    self.poll(changes: pending)
                    return
                }
                let completions = self.pollCompletions
                self.pollCompletions.removeAll()
                for completion in completions { completion() }
            }
        }
    }

    // MARK: hooks

    /// Permissions can concern a slow or disconnected volume. Keep metadata lookup off the UI thread.
    private func prepareEditTargets(_ rows: [Agent]) {
        let next = hooks.pending.isEmpty ? EditOverlap.Targets() : EditOverlap.Targets(pending: hooks.pending, agents: rows)
        guard next != editTargets else { return }
        editLookup?.cancel()
        checkingEdits.removeAll()
        editTargets = next
        editIdentities = EditOverlap.Identities()
        guard next.needsLookup else { return }
        editLookup = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { next.lookup() }.value
            guard !Task.isCancelled, self?.editTargets == next else { return }
            self?.editIdentities = result
        }
    }

    @discardableResult
    func startHooks() throws -> HookServer {
        let server = HookServer(path: ConnectionReport.socketPath(hookInstaller))
        server.onEvent = { [weak self] e, ticket in
            Task { @MainActor in self?.receive(e, ticket: ticket) }
        }
        server.onDelivery = { [weak self] ticket, status in
            Task { @MainActor in self?.receivedDelivery(ticket, status) }
        }
        server.onGone = { [weak self] ticket in
            Task { @MainActor in
                guard let self, let ask = self.hooks.pending.first(where: { $0.ticket == ticket }),
                      ask.delivery == .waiting else { return }
                self.hooks.resolve(ticket)
                self.soundWatcher.resolve(ask.event.agentKey)
            }
        }
        try server.start()
        self.server = server
        return server
    }

    private func receivedDelivery(_ ticket: Int, _ status: AnswerDelivery) {
        let ask = hooks.pending.first { $0.ticket == ticket }
        hooks.delivery(ticket, status)
        guard status == .delivered || status == .notDelivered else { return }
        if let (event, decision) = deliveryAudit.removeValue(forKey: ticket) {
            Audit.record(event, decision, delivery: status, home: hookInstaller.home)
        }
        if let ask { soundWatcher.resolve(ask.event.agentKey) }
        let sound = deliverySounds.removeValue(forKey: ticket)
        if ask?.delivery == .sent {
            if status == .delivered, let ask {
                deskReceipts.send(DeskReceipt(id: DeskRequestID(ask), result: .delivered))
            }
            if status == .notDelivered { play(.operationFailed, for: ask?.event.agentKey) }
            else if let sound { play(sound, for: ask?.event.agentKey) }
        }
    }

    private func receive(_ e: HookEvent, ticket: Int?) {
        try? ConnectionReceipt(installer: hookInstaller).record(e.vendor)
        let receivedTicket = ticket
        var ticket = ticket
        let now = Date().timeIntervalSince1970
        let handedBack = ticket != nil && route.isHandedBack(e, now: now)
        // A question already sent back to the agent's window must not come back through its PermissionRequest.
        if let t = ticket, handedBack { server?.handBack(t); ticket = nil }
        else if ticket != nil { route.noteRouted(e, now: now) }
        if let t = ticket, settings.listFilter.shouldPass(e, project: names.name(for: e.cwd), answerFromNotch: settings.answerFromNotch,
                                                         owner: agents.first { $0.id == e.agentKey }) {
            server?.handBack(t)
            ticket = nil
        }
        if e.name == "SubagentStop", e.agentId == nil { return }
        var next = hooks
        let stale = next.receive(e, ticket: ticket, now: now)
        let accepted = next != hooks
        if accepted { hooks = next }
        for ticket in stale { server?.handBack(ticket) }
        if e.name == "UserPromptSubmit", accepted {
            soundWatcher.resume(e.agentKey)
            sessionSounds.disable(for: e.agentKey)
            silentFinishes.remove(e.agentKey)
            publishRequestsOnly()
        } else if accepted, ["Stop", "SessionEnd", "SubagentStop"].contains(e.name) {
            soundWatcher.resolve(e.agentKey)
            let previous = sessionSounds.active
            sessionSounds.update(hookOutput(now: now).agents)
            // The next scan supplies the final transcript boundary for the finish notice.
            silentFinishes.formUnion(previous.subtracting(sessionSounds.active))
            publishRequestsOnly()
        } else if !stale.isEmpty {
            soundWatcher.resolve(e.agentKey)
        }
        if e.name == "PostToolUse", !hooks.pending.contains(where: { $0.event.agentKey == e.agentKey }) {
            soundWatcher.finishedTool(e)
        }
        updateLivenessTimer()
        let owner = agents.first { $0.id == e.agentKey }
        let visible = owner.map { settings.listFilter.includes(vendor: $0.vendor, project: $0.project, cwd: $0.cwd) }
            ?? settings.listFilter.includes(vendor: e.vendor, project: names.name(for: e.cwd), cwd: e.cwd)
        // A fresh permission handled in the agent's window still starts a new waiting event.
        // The permission after handing back a question/plan is the same request.
        if e.isPermission, ticket == nil, !handedBack, visible {
            if let event = soundWatcher.request(e, ticket: receivedTicket) { play(event, for: e.agentKey) }
        }
        // A held request always has a row; a prompt shown elsewhere only matters for agents in the list.
        let held = ticket.flatMap { ticket in hooks.pending.first { $0.ticket == ticket && $0.delivery == .waiting } }
        if held != nil
            || (e.isPromptShown && settings.listFilter.includes(vendor: e.vendor, project: names.name(for: e.cwd), cwd: e.cwd)) {
            if let event = soundWatcher.request(e, ticket: receivedTicket) {
                play(event, for: e.agentKey, request: held.map(DeskRequestID.init))
            }
            onNewAsk?()
        }
    }

    /// The next queued request can move under the pointer before the second mouse-up.
    private var repeatedClick: Bool {
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown else { return false }
        return event.clickCount > 1
    }

    /// The human's answer from the notch. `.pass` hands the question back to the agent's own window.
    func decide(_ p: PendingAsk, _ d: HookDecision, compared: EditComparisonKey? = nil) {
        guard !repeatedClick else { return }
        if d == .allow, p.event.proposedChange != nil, editTargets.needsLookup {
            // A link may have changed since the preview. Revalidate before sending this exact answer.
            guard checkingEdits[p.ticket] == nil, editReviewPlan(for: p).permits(compared) else { return }
            let token = UUID(), start = ContinuousClock.now, targets = editTargets
            checkingEdits[p.ticket] = token
            Task { [weak self] in
                let result = await Task.detached(priority: .userInitiated) { targets.lookup() }.value
                guard let self, self.checkingEdits[p.ticket] == token, self.editTargets == targets else { return }
                self.checkingEdits[p.ticket] = nil
                self.editLookup?.cancel()
                if self.editIdentities != result { self.editIdentities = result }
                guard start.duration(to: .now) < .seconds(1) else { return }
                self.submit(p, d, compared: compared)
            }
            return
        }
        submit(p, d, compared: compared)
    }

    private func submit(_ p: PendingAsk, _ d: HookDecision, compared: EditComparisonKey?) {
        guard d == .pass || (settings.answerFromNotch && !settings.presentationMode),
              DeskRequestID(p).resolve(in: hooks.pending) == p, p.delivery == .waiting else { return }
        if p.event.proposedChange != nil {
            switch d {
            case .allow:
                guard editReviewPlan(for: p).permits(compared) else { return }
            case .allowAlways, .allowWith: return
            case .pass, .deny, .denyWith: break
            }
        }
        if case .denyWith(let text) = d, !p.event.isPlan {
            guard p.event.denial(with: text) == d else { return }
        } else {
            guard p.event.canAllowFromNotch || d == .deny || d == .pass else { return }
        }
        guard hooks.send(p) else { return }
        if p.ticket < 0 {
            if d == .pass { hooks.resolve(p.ticket) }
            else { hooks.delivery(p.ticket, .notDelivered) }
            return
        }
        // Hand-back prints no decision and needs no stdout receipt.
        if d == .pass {
            hooks.resolve(p.ticket)
            soundWatcher.resolve(p.event.agentKey)
            Audit.record(p.event, d, home: hookInstaller.home)
            server?.handBack(p.ticket)
            deskReceipts.send(DeskReceipt(id: DeskRequestID(p), result: .handedBack))
            play(.handedBack, for: p.event.agentKey)
            return
        }
        deliverySounds[p.ticket] = SoundEvent.decision(d, for: p.event)
        deliveryAudit[p.ticket] = (p.event.withoutPreview, d.name == "deny" ? .deny : d)
        if let server { server.answer(p.ticket, d, toolUseID: p.toolUseID) }
        else { receivedDelivery(p.ticket, .notDelivered) }
    }

    /// "Всегда": allow and keep the rule. Claude gets it in the reply; for Codex the app writes the rule file and the reply is a plain allow.
    func decideAlways(_ p: PendingAsk) {
        guard p.ticket > 0, settings.answerFromNotch, !settings.presentationMode,
              DeskRequestID(p).resolve(in: hooks.pending) == p else { return }
        guard !repeatedClick, hooks.pending.contains(where: { $0.ticket == p.ticket && $0.toolUseID == p.toolUseID && $0.delivery == .waiting }), !p.event.needsClick, let rule = AlwaysRule.suggest(for: p.event) else { return }
        if p.event.vendor == .codex {
            if let prefix = rule.prefix {
                do { try CodexRules.add(prefix: prefix, home: hookInstaller.home) }
                catch { NSLog("agents-notch: codex rule failed: \(error)"); play(.operationFailed, for: p.event.agentKey); return }
            }
            guard hooks.send(p) else { return }
            deliveryAudit[p.ticket] = (p.event.withoutPreview, .allowAlways(rule))
            deliverySounds[p.ticket] = .alwaysAllowed
            if let server { server.answer(p.ticket, .allow, toolUseID: p.toolUseID) }
            else { receivedDelivery(p.ticket, .notDelivered) }
        } else {
            decide(p, .allowAlways(rule))
        }
    }

    /// The chosen answers of a question, sent as the allow that carries them.
    func answer(_ p: PendingAsk, _ answers: [String: String]) {
        guard let d = HookDecision.answer(p.event, answers) else { return }
        decide(p, d)
    }

    func approvePlan(_ p: PendingAsk) {
        guard let d = HookDecision.approvePlan(p.event) else { return }
        decide(p, d)
    }

    func returnPlan(_ p: PendingAsk, feedback: String) {
        decide(p, HookDecision.returnPlan(feedback: feedback))
    }

    /// The hotkeys answer only the request the open list has shown with the hint for at least half a second,
    /// so a keypress never lands on a request that just appeared or one nobody has seen. Never allows a click-only request.
    func decideByHotkey(_ d: HookDecision) -> Bool {
        guard !settings.presentationMode, settings.answerFromNotch else { return false }
        let now = Date().timeIntervalSince1970
        guard let shownAt = listShownAt, let p = hooks.pending.first(where: { $0.delivery == .waiting }), let h = hinted, h.ticket == p.ticket,
              now - max(shownAt, h.since) >= 0.5, !p.event.isQuestion, !p.event.isPlan, d != .allow || !p.event.needsClick else { return false }
        decide(p, d)
        return true
    }

    func dismiss(_ ask: PendingAsk) {
        guard hooks.pending.contains(where: { $0.ticket == ask.ticket && $0.delivery == .notDelivered }) else { return }
        hooks.resolve(ask.ticket)
        deliverySounds[ask.ticket] = nil
    }

    // MARK: chat

    func select(_ agent: Agent) {
        guard !settings.presentationMode else { return }
        selected = agent.id
    }

    var jumpScreen: () -> NSScreen? = { nil }
    private let jumpToast = JumpToast()

    func open(_ agent: Agent) {
        guard !settings.presentationMode else { return }
        play(.agentOpened, for: agent.id)
        let screen = NSApp.currentEvent?.window?.screen ?? jumpScreen()
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        Opener.open(agent: JumpResolver.owner(of: agent, in: shown)) { [weak self] command, terminalOrigin in
            MainActor.assumeIsolated {
                guard let self, let screen, !self.settings.presentationMode else { return }
                self.jumpToast.show(command: command, terminalOrigin: terminalOrigin, screen: screen, settings: self.settings)
            }
        }
    }
}

/// Every decision made in the notch, one JSON line each, in ~/Library/Application Support/AgentsNotch/decisions.jsonl.
enum Audit {
    private static let lock = NSLock()
    private static let maxBytes = 1_048_576

    static func record(_ e: HookEvent, _ d: HookDecision, delivery: AnswerDelivery? = nil,
                       home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let url = home.appendingPathComponent("Library/Application Support/AgentsNotch/decisions.jsonl")
        var row: [String: Any] = ["at": ISO8601DateFormatter().string(from: Date()), "decision": d.name,
                                  "vendor": e.vendor.rawValue, "session": e.agentKey, "tool": e.tool ?? "", "detail": e.detail ?? "",
                                  "cwd": e.cwd ?? "", "tool_use_id": e.toolUseID ?? ""]
        row["delivery"] = delivery?.rawValue
        guard var line = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return }
        line.append(0x0A)
        guard line.count <= maxBytes else { return }
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Keep the lock on a separate inode: rotation replaces the log itself.
            let fd = open(url.appendingPathExtension("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            guard fd >= 0 else { return }
            defer { close(fd) }
            guard flock(fd, LOCK_EX) == 0 else { return }
            defer { flock(fd, LOCK_UN) }
            if fm.fileExists(atPath: url.path) {
                let h = try FileHandle(forWritingTo: url)
                defer { try? h.close() }
                let size = try h.seekToEnd()
                if size <= UInt64(maxBytes - line.count) {
                    try h.write(contentsOf: line)
                    return
                }
                try h.close()
                let backup = url.appendingPathExtension("1")
                if fm.fileExists(atPath: backup.path) { try fm.removeItem(at: backup) }
                try fm.moveItem(at: url, to: backup)
            }
            try line.write(to: url, options: .atomic)
        } catch {
            // Logging must not prevent the decision from reaching the agent.
        }
    }
}

/// Only effective row changes publish. Ordering from a scanner is not a visible hook change.
struct HookOutputPublication {
    private var rows: [Agent] = []

    mutating func update(_ next: [Agent]) -> Bool {
        let next = next.sorted { $0.id < $1.id }
        guard next != rows else { return false }
        rows = next
        return true
    }
}
