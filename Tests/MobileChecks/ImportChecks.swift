import Foundation

@main
struct ImportChecks {
    static func main() async throws {
        func expect(_ ok: Bool, _ why: String) {
            if !ok { print("FAIL \(why)"); exit(1) }
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: directory) }
        let inputs = Incoming(directory: directory)
        let data = directory.appending(path: "AgentNotch.snapshot")
        let receipt = directory.appending(path: "AgentNotch.receipt")
        let host = MobileHost(id: MobileID.make("Mac"), name: "Sensitive", checkedAt: 50, health: .online, agents: [])
        let snapshot = MobileSnapshot(generatedAt: 51, hosts: [host])
        try snapshot.encoded().write(to: data)
        let frame = try inputs.take()
        expect(frame == snapshot && !fm.fileExists(atPath: data.path), "one-shot file left behind")
        let vault = TestVault()
        let pocket = Pocket(vault: vault)
        let shown = try await pocket.install(snapshot)
        try inputs.confirm(displayed: shown, stored: .empty, visible: 0)
        expect(!fm.fileExists(atPath: receipt.path), "acknowledged without verifying Keychain")
        try inputs.confirm(displayed: shown, stored: try await pocket.load(), visible: 0)
        let bytes = try Data(contentsOf: receipt)
        let result = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        expect(Set(result.keys) == ["version", "generatedAt", "computers", "agents", "visible"], "unexpected receipt fields")
        expect(result["computers"] as? Int == 1 && result["generatedAt"] as? Int == 51,
               "missing evidence of displayed snapshot")
        try Data([1]).write(to: data)
        let bad = try? inputs.take()
        expect(bad == nil && !fm.fileExists(atPath: data.path) && !fm.fileExists(atPath: receipt.path), "invalid import retained")
        let target = directory.appending(path: "separate")
        try snapshot.encoded().write(to: target)
        try fm.createSymbolicLink(at: data, withDestinationURL: target)
        let link = try? inputs.take()
        expect(link == nil && fm.fileExists(atPath: target.path), "followed or erased a link target")
        print("OK single-use imports, private receipt after appearance, and cleanup")
    }
}
