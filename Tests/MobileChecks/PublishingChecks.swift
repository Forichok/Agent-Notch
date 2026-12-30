import Foundation
import NotchCore

@main
struct PublishingChecks {
    @MainActor static func main() async throws {
        func expect(_ ok: Bool, _ why: String) {
            if !ok { print("FAIL \(why)"); exit(1) }
        }
        let epoch = UUID()
        let filter = ListFilter(hiddenProjects: ["Café"])
        let scope = MobilePublish.OneTimeScope(revision: epoch, filter: filter)
        func permits(_ id: UUID?, _ revision: UUID, _ policy: ListFilter,
                     hiding: Bool = false, serving: Bool = false, searching: Bool = false) -> Bool {
            scope.permits(session: id, revision: revision, filter: policy, privateScreen: hiding,
                          listening: serving, finding: searching)
        }
        expect(permits(scope.id, epoch, filter), "current device transfer failed")
        expect(!permits(nil, epoch, filter), "dismissed picker")
        expect(!permits(UUID(), epoch, filter), "reopened picker")
        expect(!permits(scope.id, UUID(), filter), "machine selection changed")
        expect(!permits(scope.id, epoch, filter, hiding: true), "privacy enabled")
        expect(!permits(scope.id, epoch, filter, serving: true), "service started")
        expect(!permits(scope.id, epoch, filter, searching: true), "discovery started")
        for key in [\ListFilter.claude, \.codex, \.glm] {
            var changed = filter
            changed[keyPath: key] = false
            expect(!permits(scope.id, epoch, changed), "vendor hidden")
        }
        expect(!permits(scope.id, epoch, ListFilter()), "project visibility changed")
        expect(!permits(scope.id, epoch, ListFilter(hiddenProjects: ["Cafe\u{301}"])), "project path changed")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("AgentNotch.snapshot")
        let host = MobileSources.notchHost(agents: [
            Agent(id: "example", vendor: .codex, title: "Check today", state: .working, project: "One")
        ], name: "Laptop", now: 100)
        let base = MobileSnapshot(generatedAt: 100, hosts: [host])
        let a = MobilePublish.scope(base, to: "first")
        let b = MobilePublish.scope(base, to: "second")
        expect(a.hosts[0].id != b.hosts[0].id, "different collectors share a local machine ID")
        expect(a == MobilePublish.scope(base, to: "first"), "IDs are not stable across restarts")
        var paired = host
        paired.id = MobileID.make("separate")
        let duplicate = MobileID.computerLabels([host, paired].map { ($0.id, $0.name) })
        expect(Set(duplicate).count == 2, "indistinguishable computers in the widget picker")
        let reversed = MobileID.computerLabels([paired, host].map { ($0.id, $0.name) })
        expect(duplicate[0] == reversed[1], "name depends on response order")
        let masked = MobilePublish.scope(base.redactingDetails(), to: "first")
        expect(masked == masked.redactingDetails(), "label leaked while redacted")
        let bytes = try a.encoded()
        try MobilePublish.save(a, to: file)
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        expect(permissions?.intValue == 0o600, "wrong permissions")
        let reloaded = try MobileSnapshot.decode(Data(contentsOf: file))
        expect(reloaded == a, "lost data in Xcode file")
        expect((try? MobilePublish.save(b, to: file)) == nil, "overwrote a prior snapshot")
        let link = directory.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        expect((try? MobilePublish.save(b, to: link)) == nil, "followed a symlink")
        expect(!bytes.isEmpty, "no data")
        for t in ["10.1.2.3", "172.20.4.15", "192.168.0.2", "100.85.204.32"] {
            expect(MobilePublish.isSupported(t), "missing private address")
        }
        for t in ["0.0.0.0", "127.0.0.1", "8.8.8.8", "::", "example.com", "10.0.00.4"] {
            expect(!MobilePublish.isSupported(t), "public or unavailable address selectable")
        }
        print("OK independent collector identities, private snapshots and address selection")
    }
}
