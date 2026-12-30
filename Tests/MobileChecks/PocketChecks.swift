import Foundation

@main
struct PocketChecks {
    static func main() async throws {
        func expect(_ ok: Bool, _ why: String) {
            if !ok { print("FAIL \(why)"); exit(1) }
        }
        let id = MobileID.make("device")
        func example(_ date: Double) -> MobileSnapshot {
            let item = MobileAgent(id: id, source: .orca, provider: "Claude", state: .working,
                                   project: "Bright", task: "One project", action: .testing, updatedAt: date)
            return MobileSnapshot(generatedAt: date, hosts: [.init(id: id, name: "One", checkedAt: date,
                                                                  health: .online, agents: [item])])
        }
        let vault = TestVault()
        let app = Pocket(vault: vault), widget = Pocket(vault: vault)
        let first = example(1000)
        let start = try await app.load()
        expect(start.mode == .empty && start.snapshot == nil, "empty")
        let imported = try await app.install(first)
        expect(imported.mode == .saved && imported.snapshot == first, "import")
        let noFetch = try await widget.refresh(using: { _ in fatalError("import contacted network") })
        expect(noFetch == imported, "offline copy")
        let again = try await app.install(first)
        expect(again.id == imported.id, "updating a snapshot lost read history")
        let oldCopy = try? await app.install(example(500))
        expect(oldCopy == nil, "old import replaced newer data")
        let demo = try await app.install(first, demo: true)
        expect(demo.id != again.id, "demo shared a live read history")
        let secondDemo = try await app.install(first, demo: true)
        expect(secondDemo.id == demo.id, "example cannot show changes")
        let key = MobileCredential(endpoint: .init(host: "127.0.0.1", port: 2345,
                                                   pin: String(repeating: "a", count: 64)), token: "test")
        let paired = try await app.connect(key)
        expect(paired.mode == .paired && paired.snapshot == nil, "new hub showed old snapshot")
        let attempted = try? await app.install(first)
        let after = try await app.load()
        expect(attempted == nil && after == paired, "a one-time file must not replace a live connection")
        let record = try await widget.refresh { _ in try first.encoded() }
        expect(record.snapshot == first && !record.offline, "initial sync")
        let down = try await app.refresh { _ in throw MobileTransportError.timedOut }
        expect(down.offline && down.snapshot == first && down.mode == .paired, "network outage lost all data")
        let second = example(2000)
        let fresh = try await widget.refresh { _ in try second.encoded() }
        expect(!fresh.offline && fresh.snapshot == second, "failure never recovered")
        let bad = try await app.refresh { _ in Data([2,4,0]) }
        expect(bad.offline && bad.snapshot == second, "malformed data replaced cache")
        let third = example(2400)
        let result = try await app.refresh { _ in
            _ = try await widget.refresh { _ in try third.encoded() }
            return try second.encoded()
        }
        expect(result.snapshot == third && !result.offline, "slow request overwrote new answer")
        let masked = try await app.refresh { _ in try third.redactingDetails().encoded() }
        expect(masked.snapshot?.redacted == true && masked.id != result.id, "old details survived privacy switch")
        let dropped = try await app.refresh { _ in
            _ = try await widget.refresh { _ in throw MobileTransportError.revoked }
            return try third.encoded()
        }
        expect(dropped.snapshot == nil && dropped.mode == .revoked, "late fetch undid revoke")
        _ = try await app.connect(key)
        let unpaired = try await widget.refresh { _ in
            _ = try await app.disconnect()
            return try third.encoded()
        }
        expect(unpaired.mode == .empty && unpaired.snapshot == nil, "late fetch undid disconnect")
        _ = try await app.connect(key)
        let replaced = try await widget.refresh { _ in
            _ = try await app.disconnect()
            _ = try await app.install(first)
            throw MobileTransportError.revoked
        }
        expect(replaced.mode == .saved && replaced.snapshot == first, "late revoke erased unrelated data")
        print("OK shared pocket, one-shot, degraded network, revocation and concurrent refresh")
    }
}
