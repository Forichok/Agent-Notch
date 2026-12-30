import AppKit
import Combine
import NotchCore

/// Nothing is started at launch. Only the switch in Settings starts listening,
/// on one explicit private interface, until the switch or this app turns off.
@MainActor
final class MobileSharing: ObservableObject {
    static let shared = MobileSharing()
    private static let port: UInt16 = 47836
    private let directory = URL.applicationSupportDirectory.appending(path: "AgentsNotch/Mobile")
    private weak var store: Store?
    private var listener: MobileListener?
    private var collector: MobileCollection?
    private var day: LogScanner?
    private var sending: Task<Data, Error>?
    private var revision = UUID()
    private var removedComputers = Set<String>()

    @Published private(set) var busy = false
    @Published private(set) var active = false
    @Published private(set) var issue: String?
    @Published private(set) var networks: [MobilePublish.Interface] = []
    @Published private(set) var devices: [MobilePairedDevice] = []
    @Published private(set) var choices: [MobileOrca.PairedEnvironment] = []
    @Published private(set) var selected: Set<String> = []
    @Published private(set) var finding = false
    @Published private(set) var searched = false
    @Published private(set) var invitation: MobileInvitation?
    @Published private(set) var picker: MobilePublish.OneTimeScope?
    @Published private(set) var committing = false
    @Published var address = ""

    static func settingsPreview() -> MobileSharing {
        let model = MobileSharing()
        model.networks = [MobilePublish.Interface(name: "Wi-Fi", address: "192.168.1.12")]
        model.address = "192.168.1.12"
        return model
    }

    func attach(_ store: Store) { self.store = store }

    func loadSettings() {
        if !active && !busy {
            networks = MobilePublish.interfaces()
            let old = UserDefaults.standard.string(forKey: "mobileLastInterface")
            address = networks.first { $0.address == old }?.address ?? networks.first?.address ?? ""
            do { devices = try MobileListener.savedDevices(in: directory) }
            catch { failed(error) }
        }
        checkStatus()
    }

    func checkStatus() {
        guard active && !busy else { return }
        guard let listener, listener.endpoint != nil else {
            stop()
            failed(MobileTransportError.unavailable)
            return
        }
        if devices != listener.pairedDevices { devices = listener.pairedDevices }
        if let invitation, !listener.isPending(invitation) { closeCode() }
    }

    func start() async {
        guard !active && !busy, picker == nil, let store, !store.settings.presentationMode,
              MobilePublish.interfaces().contains(where: { $0.address == address }) else { return }
        busy = true
        issue = nil
        defer { busy = false }
        do {
            let service = try MobileListener(host: address, port: Self.port, directory: directory) { [weak self] in
                guard let self else { throw MobileTransportError.unavailable }
                return try await self.snapshot()
            }
            listener = service
            day = LogScanner()
            collector = MobileCollection(orca: MobilePublish.orca())
            try await service.start()
            guard listener === service else { service.stop(); return }
            devices = service.pairedDevices
            UserDefaults.standard.set(address, forKey: "mobileLastInterface")
            active = true
        } catch {
            stop()
            if !(error is CancellationError) { failed(error) }
        }
    }

    func stop() {
        closeSettings()
        active = false
        listener?.stop()
        listener = nil
        invalidate()
        day = nil
        collector = nil
        removedComputers.removeAll()
    }

    private func invalidate() {
        revision = UUID()
        sending?.cancel()
        sending = nil
    }

    func showCode(_ label: String) {
        guard active, store?.settings.presentationMode == false else { return }
        closeCode()
        do {
            invitation = try listener?.makeInvitation(label: label)
            issue = nil
        } catch { failed(error) }
    }

    func closeCode() {
        listener?.discardInvitations()
        if invitation != nil { invitation = nil }
    }

    func closeSettings() {
        closeCode()
        closePicker()
    }

    func chooseDevice() {
        guard !active, !busy, !finding, picker == nil, let store, !store.settings.presentationMode else { return }
        picker = MobilePublish.OneTimeScope(revision: revision, filter: store.settings.listFilter)
    }

    func closePicker() {
        guard picker != nil else { return }
        picker = nil
        invalidate()
    }

    private func allowed(_ scope: MobilePublish.OneTimeScope) -> Bool {
        guard let settings = store?.settings, !Task.isCancelled else { return false }
        return scope.permits(session: picker?.id, revision: revision, filter: settings.listFilter,
                             privateScreen: settings.presentationMode, listening: active, finding: finding)
    }

    private func beginCopy(_ scope: MobilePublish.OneTimeScope) -> Bool {
        guard allowed(scope) else { return false }
        committing = true
        return true
    }

    func sendOnce(to device: MobileDeviceTransfer.Device, scope: MobilePublish.OneTimeScope)
        async throws -> MobileDeviceTransfer.Receipt {
        let failure = MobileDeviceTransfer.Failure.interrupted
        guard let store, !busy, allowed(scope) else { throw failure }
        busy = true
        defer { committing = false; busy = false }
        let bridge = MobileDeviceTransfer()
        // A locked phone shouldn't cause a scan or an Orca request. The bridge
        // checks again after collection in case the device went to sleep.
        try await bridge.preflight(device)
        guard allowed(scope) else { throw failure }
        let environments = choices.filter { selected.contains($0.id) }
        guard environments.count == selected.count else { throw failure }
        let once = MobileCollection(orca: MobilePublish.orca(), purpose: .oneTimeSnapshot)
        let task = makeSnapshot(store, LogScanner(), once, scope.filter, environments, [])
        sending = task
        defer { sending = nil }
        let bytes = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
        guard allowed(scope) else { throw failure }
        let snapshot = try MobileSnapshot.decode(bytes)
        return try await bridge.send(snapshot, to: device) { [weak self] in
            await self?.beginCopy(scope) == true
        }
    }

    func remove(_ device: MobilePairedDevice) {
        guard !busy else { return }
        do {
            if let listener {
                try listener.revoke(id: device.id)
                devices = listener.pairedDevices
            } else {
                try MobileListener.forget(id: device.id, directory: directory)
                devices = try MobileListener.savedDevices(in: directory)
            }
            issue = nil
        } catch { failed(error) }
    }

    /// Reading the local directory of paired environments is a distinct action
    /// from fetching a status list from any of them.
    func findComputers() async {
        guard !finding, picker == nil else { return }
        finding = true
        issue = nil
        defer { finding = false }
        do {
            guard let orca = MobilePublish.orca() else { throw MobileOrca.ReadError.unavailable }
            let saved = try await orca.listEnvironments()
            guard !Task.isCancelled else { return }
            choices = saved
            let current = Set(saved.map(\.id))
            removedComputers.formUnion(selected.subtracting(current))
            selected.formIntersection(current)
            searched = true
            invalidate()
        } catch {
            issue = Loc.t("Couldn’t read this Mac’s list of paired Orca computers.",
                          "Не удалось прочитать список машин, связанных с Orca на этом Mac.")
        }
    }

    func setComputer(_ id: String, on: Bool) {
        guard choices.contains(where: { $0.id == id }) else { return }
        if on {
            guard selected.count + 1 < MobileSnapshot.maxHosts else { return }
            selected.insert(id)
        } else {
            selected.remove(id)
            removedComputers.insert(id)
        }
        invalidate()
    }

    private func snapshot() async throws -> Data {
        guard active, let store, let day, let collector else { throw MobileTransportError.unavailable }
        let epoch = revision
        let filter = store.settings.listFilter
        let ownsTask = sending == nil
        if sending == nil {
            let environments = choices.filter { selected.contains($0.id) }
            let forgotten = removedComputers
            removedComputers.removeAll()
            sending = makeSnapshot(store, day, collector, filter, environments, forgotten)
        }
        guard let task = sending else { throw MobileTransportError.unavailable }
        defer { if ownsTask && epoch == revision { sending = nil } }
        let bytes = try await task.value
        let current = store.settings.listFilter
        guard active, revision == epoch, filter.claude == current.claude, filter.codex == current.codex,
              filter.glm == current.glm, filter.hiddenProjects == current.hiddenProjects else {
            throw MobileTransportError.unavailable
        }
        return bytes
    }

    private func makeSnapshot(_ store: Store, _ day: LogScanner, _ collector: MobileCollection, _ filter: ListFilter,
                              _ environments: [MobileOrca.PairedEnvironment], _ forgotten: Set<String>) -> Task<Data, Error> {
        let id = MobilePublish.identity
        return Task { @MainActor () throws -> Data in
            await collector.forget(forgotten)
            try Task.checkCancellation()
            let now = Date()
            let source = await Task.detached(priority: .utility) {
                day.poll(now: now, finishedRetention: 86_400)
            }.value
            try Task.checkCancellation()
            guard let source else { throw MobileTransportError.unavailable }
            let people = store.mobileAgents(source, now: now.timeIntervalSince1970)
            let frame = try await collector.collect(agents: people, localName: MobilePublish.computer,
                filter: filter, selected: environments, now: now.timeIntervalSince1970, redacted: false)
            try Task.checkCancellation()
            let current = store.settings.listFilter
            guard filter.claude == current.claude, filter.codex == current.codex,
                  filter.glm == current.glm, filter.hiddenProjects == current.hiddenProjects else {
                throw MobileTransportError.unavailable
            }
            return try MobilePublish.scope(frame, to: id).encoded()
        }
    }

    private func failed(_ error: Error) {
        switch error as? MobileTransportError {
        case .capacity:
            issue = Loc.t("Remove an unused device before adding another.", "Чтобы добавить устройство, удалите одно из старых.")
        case .invalidInvitation:
            issue = Loc.t("Choose a short name that isn’t already in use.", "Укажите короткое имя, которого ещё нет в списке.")
        case .identityExpired:
            issue = Loc.t("Turn access off, turn it on again and reconnect your devices.",
                          "Выключите доступ, включите снова и заново привяжите устройства.")
        case .storage:
            issue = Loc.t("Can’t read or save the pairing keys on this Mac.",
                          "Не удалось прочитать или сохранить ключи на этом Mac.")
        default:
            issue = Loc.t("Connection stopped. Check the selected network and try again.",
                          "Доступ выключен. Проверьте выбранную сеть и повторите попытку.")
        }
    }
}
