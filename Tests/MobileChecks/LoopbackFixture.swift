import Foundation
import NotchCore

/// Temporary server for a dedicated iOS simulator. Every row is fictional.
@main
struct LoopbackFixture {
    @MainActor static func main() async throws {
        guard CommandLine.arguments.count == 2 else { exit(64) }
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        func file(_ path: String) -> URL { root.appending(path: path) }
        func exists(_ path: String) -> Bool { fm.fileExists(atPath: file(path).path) }
        func write(_ value: String, _ path: String) throws { try Data(value.utf8).write(to: file(path), options: .atomic) }
        var requests = 0
        let server = try MobileListener(host: "127.0.0.1", port: 0, directory: file("identity")) {
            requests += 1
            try write(String(requests), "requests")
            if exists("down") { throw MobileTransportError.unavailable }
            guard var frame = HarborSample.feed(advanced: exists("advance")).snapshot else {
                throw MobileTransportError.unavailable
            }
            if exists("sleeping") {
                frame.hosts[1].checkedAt = frame.generatedAt - 14_400
                frame.hosts[1].health = .offline
                for index in frame.hosts[1].agents.indices {
                    frame.hosts[1].agents[index].updatedAt? -= 14_400
                    frame.hosts[1].agents[index].waitingSince? -= 14_400
                }
            }
            frame.hosts[0].name = "QA · Mac"
            frame.hosts[1].name = "QA · Studio"
            return try frame.encoded()
        }
        try await server.start()
        defer { server.stop() }
        func invite() throws {
            let code = try server.makeInvitation(label: "Simulator \(server.pairedDevices.count + 1)")
            try write(code.payload, "Fixture.invite")
        }
        try invite()
        guard let frame = HarborSample.feed().snapshot else { exit(1) }
        try frame.encoded().write(to: file("AgentNotch.snapshot"), options: .atomic)
        let deadline = ContinuousClock.now + .seconds(1200)
        while !exists("stop") && .now < deadline {
            if exists("issue") {
                try fm.removeItem(at: file("issue"))
                server.discardInvitations()
                try invite()
            }
            if exists("revoke") {
                try fm.removeItem(at: file("revoke"))
                for item in server.pairedDevices { try server.revoke(id: item.id) }
            }
            if !exists("count") || (try? String(contentsOf: file("count"), encoding: .utf8)) != String(server.pairedDevices.count) {
                try write(String(server.pairedDevices.count), "count")
            }
            try await Task.sleep(for: .milliseconds(300))
        }
        print("Loopback fixture stopped. Served \(requests) read-only requests.")
    }
}
