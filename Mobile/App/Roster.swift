import Foundation
import Observation
import WidgetKit

@MainActor @Observable
final class Roster {
    var feed = Feed.empty
    var board = Board(nil)
    var path: [MobileRoute] = []
    var machine: String?
    var scope = Scope.everything
    var search = ""
    var settings = false
    var issue: String?
    var ready = false
    var updating = false
    var pairing = false
    private var queued: MobileRoute?
    private var generation = 0
    private let visits = Visits()
    private let pocket = Pocket.shared
    private let incoming = Incoming()
    private var accepting = false
    private var demoAdvanced = false

    var fullBoard: Board { machine == nil ? board : Board(feed.snapshot) }
    var rows: [AgentRow] { board.rows(for: scope, query: search) }
    var allMachines: [MobileHost] { feed.snapshot?.hosts ?? [] }
    var chosenMachine: MobileHost? { allMachines.first { $0.id == machine } }

    func choose(_ id: String?) {
        machine = id
        board = Board(feed.snapshot, machine: id)
    }

    private func show(_ next: Feed) async {
        let changed = next != feed
        if next.id != feed.id {
            if ready {
                path = []
                choose(nil)
                scope = .everything
                search = ""
            }
            if next.mode == .empty || next.mode == .revoked || next.redacted {
                try? await visits.clear()
            }
        }
        feed = next
        board = Board(feed.snapshot, machine: machine)
        ready = true
        if let route = queued {
            queued = nil
            open(route)
        }
        if changed { WidgetCenter.shared.reloadTimelines(ofKind: "AgentNotch.Roster") }
    }

    func open(_ route: MobileRoute) {
        guard ready else { queued = route; return }
        settings = false
        path = []
        search = ""
        scope = .everything
        choose(nil)
        switch route {
        case .agent: path = [route]
        case let .host(id): choose(id)
        case let .hostAttention(id): choose(id); scope = .attention
        case .attention: scope = .attention
        case .overview: break
        }
    }

    func active() async {
        guard !pairing, !accepting else { return }
        accepting = true
        defer { accepting = false }
        let expected = generation
        #if DEBUG && targetEnvironment(simulator)
        if !ready { await seedSimulator() }
        #endif
        do {
            let previous = try await pocket.load()
            guard expected == generation else { return }
            if let frame = try incoming.take(), !previous.paired {
                let imported = try await pocket.install(frame)
                guard expected == generation else { return }
                await show(imported)
            } else {
                await show(previous)
            }
        } catch {
            if !ready { await show((try? await pocket.load()) ?? .empty) }
            issue = tr("Couldn’t open the saved snapshot. Unlock this device and try again.",
                       "Не удалось открыть снимок. Разблокируйте устройство и попробуйте ещё раз.")
        }
        if feed.paired { await update() }
    }

    func confirmImport() async {
        let displayed = feed
        guard displayed.mode == .saved, let stored = try? await pocket.load(), feed == displayed else { return }
        try? incoming.confirm(displayed: displayed, stored: stored, visible: fullBoard.visible.count)
    }

    func update() async {
        guard feed.paired, !updating, !pairing else { return }
        updating = true
        let expected = generation
        defer { if expected == generation { updating = false } }
        do {
            let next = try await pocket.refresh()
            guard expected == generation else { return }
            await show(next)
        } catch is CancellationError {
            return
        } catch {
            guard expected == generation else { return }
            issue = tr("Couldn’t save the update on this device.", "Не удалось сохранить сводку на устройстве.")
        }
    }

    func connect(_ invitation: MobileInvitation) async {
        guard !pairing else { return }
        generation += 1
        pairing = true
        updating = false
        do {
            let credential = try await MobileTransport.pair(invitation)
            let next = try await pocket.connect(credential)
            await show(next)
            settings = false
            pairing = false
            await update()
        } catch {
            pairing = false
            if (error as? MobileTransportError) == .invalidInvitation {
                issue = tr("That code has expired or was already used. Show a new code on the Mac.",
                           "Код устарел или уже использован. Покажите новый код на Mac.")
            } else if (error as? MobileTransportError) == .storage {
                issue = tr("Couldn’t save the pairing key. Check your signing settings.",
                           "Не удалось сохранить ключ. Проверьте настройки подписи в Xcode.")
            } else {
                issue = tr("Mac unreachable. Check the private network and allow Local Network access in Settings.",
                           "Mac недоступен. Проверьте частную сеть и доступ к локальной сети в настройках iOS.")
            }
        }
    }

    func clear() async {
        guard !pairing else { return }
        generation += 1
        updating = false
        do {
            let cleared = try await pocket.disconnect()
            await show(cleared)
            settings = false
            try incoming.discard()
        } catch {
            issue = tr("Couldn’t remove the saved data. Try again.", "Не удалось удалить данные. Попробуйте ещё раз.")
        }
    }

    func demo(next: Bool = false) async {
        guard feed.mode == .empty || feed.mode == .revoked || feed.mode == .demo else { return }
        demoAdvanced = next ? !demoAdvanced : false
        guard let snapshot = HarborSample.feed(advanced: demoAdvanced).snapshot else { return }
        do {
            await show(try await pocket.install(snapshot, demo: true))
            settings = false
        } catch {
            issue = tr("Couldn’t save the example. Check Keychain Sharing in Xcode.",
                       "Не удалось сохранить пример. Проверьте Keychain Sharing в Xcode.")
        }
    }

    func visit(_ row: AgentRow) async throws -> Impression? {
        try await visits.open(row, in: feed)
    }
}
