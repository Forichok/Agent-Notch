#if DEBUG && targetEnvironment(simulator)
import Foundation

extension Roster {
    func seedSimulator() async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-NotchFixture"), i+1 < args.count else { return }
        let value = args[i+1]
        if let n = args.firstIndex(of: "-NotchRoute"), n+1 < args.count,
           let url = URL(string: "agentnotch://" + args[n+1]), let route = MobileRoute(url: url) {
            open(route)
        }
        do {
            if value == "reset" {
                _ = try await Pocket.shared.disconnect()
                return
            }
            if try await Pocket.shared.load().paired {
                _ = try await Pocket.shared.disconnect()
            }
            if value == "loopback" {
                let file = URL.cachesDirectory.appending(path: "Fixture.invite")
                let payload = try String(contentsOf: file, encoding: .utf8)
                try FileManager.default.removeItem(at: file)
                let invite = try MobileInvitation.parse(payload)
                guard invite.endpoint.host == "127.0.0.1" else { throw MobileTransportError.invalidEndpoint }
                await connect(invite)
                return
            }
            if value == "keychain" {
                // Check the actual simulator security service, including stale writes.
                let vault = SharedKeychain(account: "simulator-check")
                let old = try vault.read()
                let payload = Data(repeating: 42, count: 512 * 1024)
                guard try vault.write(payload, replacing: old?.stamp), let first = try vault.read(),
                      first.data == payload, try vault.write(Data([111]), replacing: first.stamp),
                      try !vault.write(payload, replacing: first.stamp), try vault.read()?.data == Data([111])
                else { throw MobileTransportError.storage }
            }
            guard var frame = HarborSample.feed(advanced: value == "advanced").snapshot else { return }
            if value == "partial" { frame.hosts[1].health = .offline; frame.hosts[0].health = .partial }
            if value == "masked" { frame = frame.redactingDetails() }
            if value == "long" {
                frame.hosts[0].name = "Studio for a very long project name"
                frame.hosts[0].agents[0].task = "Подготовить большой отчёт об изменениях маршрутов и проверить прошлые версии"
                frame.hosts[0].agents[0].project = "LongProjectWithAVeryLongIdentifier"
                frame.hosts[0].agents[0].temporary = true
                frame.hosts[0].agents[0].orcaID = nil
            }
            _ = try await Pocket.shared.install(frame, demo: true)
        } catch { issue = "Simulator fixture failed" }
    }
}
#endif
