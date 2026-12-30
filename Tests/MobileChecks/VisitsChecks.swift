import Foundation

@main
struct VisitsChecks {
    struct Failure: Error {}
    static func main() async throws {
        func expect(_ ok: Bool, _ why: String) {
            if !ok { print("FAIL \(why)"); exit(1) }
        }
        let host = MobileHost(id: MobileID.make("Mac"), name: "One", checkedAt: 50, health: .online, agents: [])
        var copy = host
        copy.id = MobileID.make("PC")
        var agent = MobileAgent(id: MobileID.make("same"), source: .orca, provider: "codex",
                                state: .working, project: "Secret", task: "One project", action: .editing, updatedAt: 50)
        let old = agent
        let vault = TestVault()
        let visits = Visits(vault: vault)
        var here = Feed(id: UUID(), mode: .paired, snapshot: MobileSnapshot(generatedAt: 50, hosts: [host]), offline: false)
        let first = try await visits.open(AgentRow(host, agent), in: here)
        expect(first == nil, "first visit")
        agent.action = .testing
        let otherHost = try await visits.open(AgentRow(copy, agent), in: here)
        expect(otherHost == nil, "other host leaked read marker")
        here.offline = true
        expect(Visits.key(for: AgentRow(host, agent), in: here) == nil, "offline card requested a visit")
        let offline = try await visits.open(AgentRow(host, agent), in: here)
        expect(offline == nil, "offline updated read marker")
        here.offline = false
        let online = Visits.key(for: AgentRow(host, agent), in: here)
        expect(online != nil && online == Visits.key(for: AgentRow(host, old), in: here),
               "reconnection resumes history and ordinary status updates preserve the comparison")
        let previous = try await Visits(vault: vault).open(AgentRow(host, agent), in: here)
        expect(previous?.action == old.action, "lost previous visit after restart")
        let bytes = try vault.read()!.data
        expect(!bytes.contains(Data("One project".utf8)) && !bytes.contains(Data("Secret".utf8)), "history leaked text")
        here.id = UUID()
        let replaced = try await visits.open(AgentRow(host, agent), in: here)
        expect(replaced == nil, "another Mac")
        try await visits.clear()
        let erased = try await visits.open(AgentRow(host, agent), in: here)
        expect(erased == nil, "erase failed")
        print("OK read markers, host isolation, reconnect, offline and reset")
    }
}
