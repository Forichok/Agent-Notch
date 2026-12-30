import Foundation

@main
struct ListingChecks {
    static func main() throws {
        func expect(_ ok: Bool, _ why: String) {
            if !ok { print("FAIL \(why)"); exit(1) }
        }
        let now: TimeInterval = 1_755_015_000
        let home = MobileID.make("laptop"), work = MobileID.make("studio")
        func row(_ id: String, _ state: MobileState, _ age: Double, parent: String? = nil) -> MobileAgent {
            MobileAgent(id: MobileID.make(id), source: .notch, provider: "codex", state: state,
                        project: "Bright", task: "One project", action: state == .working ? .editing : .waiting,
                        updatedAt: now - age, waitingSince: state.needsAttention ? now - age : nil,
                        parentID: parent.map { MobileID.make($0) })
        }
        let active = row("A", .working, 20)
        let waiting = row("A", .waiting, 25)
        let child = row("B", .working, 35, parent: "A")
        let nested = row("C", .waiting, 300, parent: "B")
        let dead = row("Z", .done, 86401)
        let finished = row("F", .done, 86399)
        let blocked = row("W", .blocked, 120)
        var one = MobileHost(id: home, name: "Laptop", checkedAt: now, health: .online, agents: [
            finished, dead, active, nested, child
        ])
        let two = MobileHost(id: work, name: "Studio", checkedAt: now, health: .online, agents: [waiting, blocked])
        var snapshot = MobileSnapshot(generatedAt: now, hosts: [two, one])
        let board = Board(snapshot)
        let first = MobileRoute.agent(host: home, session: nested.id)
        expect(board.rows.first?.id == first, "oldest wait wins, including child")
        expect(board.rows.map(\.agent.id) == [nested.id, blocked.id, waiting.id, active.id, child.id, finished.id],
               "priority order or 24h filter")
        expect(board.attention == 3 && board.working == 2, "counters lost children")
        expect(board.rows.count == Set(board.rows.map(\.id)).count, "namesake collision")
        expect(board.visible.count == 5 && board.visible.first?.id == first, "working child collapsed")
        expect(board.children(of: .agent(host: home, session: active.id)).count == 1, "wrong or missing children")
        expect(board.children(of: .agent(host: work, session: active.id)).isEmpty, "cross-machine parent")
        expect(board.rows(for: .attention).count == 3, "attention scope")
        expect(board.rows(for: .everything, query: "studio").count == 2, "machine search")
        expect(board.rows(for: .finished).map(\.agent.id) == [finished.id], "done filter")
        expect(board.rows(for: .everything, query: "bright").count == 6, "search must reach children")
        expect(Board(snapshot, machine: work).rows.count == 2, "instance filter")
        expect(Board(snapshot, machine: "missing").rows.isEmpty, "missing machine leaked data")
        expect(board.groups.map(\.id) == [home, work], "iPad order")
        let filtered = board.groups(for: .attention, query: "studio")
        expect(filtered.count == 1 && filtered.first?.id == work && filtered.first?.rows.count == 2,
               "iPad columns must respect both filters")
        expect(board.groups(for: .working).first?.rows.count == board.working, "working filter exposes hidden helpers")
        var old = two
        old.health = .offline
        old.checkedAt = now - 60
        let mixed = MobileSnapshot(generatedAt: now, hosts: [one, old])
        let pinned = Board(mixed, machine: work)
        expect(pinned.capturedAt == now - 60 && Board(mixed).capturedAt == now, "offline computer inherited new Mac time")
        expect(pinned.lockRoute == .hostAttention(work) && board.lockRoute == .attention,
               "lock screen must not broaden the widget's machine filter")
        expect(Board(mixed, machine: "missing").capturedAt == nil, "missing machine leaked global time")
        old.checkedAt = nil
        expect(!old.selectable && one.selectable, "a never-connected placeholder must not be pinned")
        var changed = active
        changed.action = .testing
        changed.task = "New name"
        let impression = Impression(active, at: now - 60)
        let record = try JSONEncoder().encode(impression)
        expect(!String(decoding: record, as: UTF8.self).contains("One project"), "seen history leaked title")
        expect(impression.changes(in: active).isEmpty, "spurious change")
        expect(impression.changes(in: changed) == [.action, .title], "action and title delta")
        changed.state = .done
        changed.action = .done
        expect(impression.changes(in: changed) == [.state, .title], "state and action double-counted")
        one.agents = [row("P", .working, 30, parent: "Q"), row("Q", .working, 20, parent: "P")]
        snapshot.hosts = [one]
        expect(Board(snapshot).visible.count == 2, "cycle hid both tasks")
        one.agents = [child]
        snapshot.hosts = [one]
        expect(Board(snapshot).visible.count == 1, "orphan hidden")
        print("OK mobile ordering, queue, hierarchy, exact filtering and per-agent changes")
    }
}
