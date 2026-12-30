import Foundation

@main
struct SnapshotChecks {
    static func main() throws {
        func expect(_ ok: Bool, _ why: String) {
            if !ok { print("FAIL \(why)"); exit(1) }
        }
        let time: TimeInterval = 1_755_000_100
        let a = MobileID.make("device", "a")
        let b = MobileID.make("device", "b")
        let first = MobileID.make(a, "another")
        let shared = MobileID.make("session")
        let make = { (id: String, state: MobileState, age: Double) in
            MobileAgent(id: id, source: .orca, provider: "Codex", state: state,
                        project: "Bright", task: "One project", action: .testing, updatedAt: time - age,
                        waitingSince: time - age, orcaID: "one-id")
        }
        let one = MobileHost(id: a, name: "Laptop", checkedAt: time, health: .online, agents: [
            make(shared, .working, 15), make(first, .waiting, 4)
        ])
        let two = MobileHost(id: b, name: "Studio", checkedAt: time, health: .online, agents: [make(shared, .blocked, 11)])
        var snapshot = MobileSnapshot(generatedAt: time, hosts: [one, two])
        let target = MobileRoute.agent(host: b, session: shared)
        expect(MobileID.make("ab","c") != MobileID.make("a","bc"), "ambiguous source identity")
        expect(MobileID.make("\u{e9}") != MobileID.make("e\u{301}"), "opaque UTF-8 bytes")
        expect(MobileRoute(url: target.url) == target, "round trip")
        expect(MobileRoute(url: MobileRoute.host(b).url) == .host(b), "open machine")
        expect(MobileRoute(url: MobileRoute.attention.url) == .attention, "open queue")
        let queue = MobileRoute(url: URL(string: "agentnotch://attention/\(b)")!)
        expect(queue?.url.absoluteString == "agentnotch://attention/\(b)", "per-machine queue must preserve the selected host")
        expect(MobileRoute(url: URL(string: "agentnotch://attention/all")!) == nil, "invalid queue ID")
        expect(MobileRoute(url: MobileRoute.overview.url) == .overview, "open all")
        for bad in ["https://agent/\(b)/\(shared)", "agentnotch://agent/\(b)/\(shared)?token=x",
                    "agentnotch://user@agent/\(b)/\(shared)", "agentnotch://agent/\(b)/\(shared)#bad",
                    "agentnotch://agent/\(b)//\(shared)", "agentnotch://agent/\(b)/", "agentnotch://pair/code",
                    "agentnotch://agent/\(b)/\(shared)/..", "agentnotch://agent/../\(shared)"] {
            expect(MobileRoute(url: URL(string: bad)!) == nil, "invalid route")
        }
        expect(snapshot.agent(for: target)?.state == .blocked, "wrong host")
        snapshot.hosts.reverse()
        expect(snapshot.agent(for: target)?.state == .blocked, "reordered host")
        let roundTrip = try MobileSnapshot.decode(snapshot.encoded())
        expect(snapshot == roundTrip, "round trip lost data")
        var duplicate = one
        duplicate.agents.append(one.agents[0])
        for bad in [[one,one], [duplicate]] {
            let frame = MobileSnapshot(generatedAt: time, hosts: bad)
            let data = try JSONEncoder().encode(frame)
            expect((try? MobileSnapshot.decode(data)) == nil, "accepted ambiguous record")
        }
        let privateMode = snapshot.redactingDetails()
        let shown = try String(decoding: privateMode.encoded(), as: UTF8.self)
        expect(!["Laptop","Studio","Bright","One project","one-id","testing"].contains { shown.contains($0) }, "redaction")
        expect(privateMode.agent(for: target)?.state == .blocked, "redaction removed state")
        var invalid = try JSONSerialization.jsonObject(with: snapshot.encoded()) as! [String:Any]
        invalid["version"] = 20
        let invalidData = try JSONSerialization.data(withJSONObject: invalid)
        expect((try? MobileSnapshot.decode(invalidData)) == nil, "accepted invalid version")
        snapshot.hosts.removeFirst()
        expect(snapshot.agent(for: target) == nil, "a missing session opened a namesake")
        print("OK mobile snapshot, cross-host routing, stale links, redaction and schema")
    }
}
