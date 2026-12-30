import Foundation

private typealias Transfer = MobileDeviceTransfer

private func expect(_ value: Bool, _ why: String) {
    if !value { print("FAIL \(why)"); exit(1) }
}

private actor Fixture {
    static let id = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
    static let other = "11111111-2222-3333-4444-555555555555"
    static let app = "com.forichok.agentnotch.mobile"
    static let receipt = #"{"version":1,"generatedAt":42.125,"computers":2,"agents":2,"visible":1}"#
    static let frame = MobileSnapshot(generatedAt: 42.125, hosts: ["Mac", "Remote"].map {
        MobileHost(id: MobileID.make($0), name: $0, checkedAt: 40, health: .online, agents: [
            MobileAgent(id: MobileID.make("session"), source: .notch, provider: "Codex", state: .working,
                        project: "Project", task: "Task", action: .reading, updatedAt: 39)
        ])
    })

    enum Mode { case normal, duplicate, sameName, missing, ambiguous, disabled, locked, absent, retail, copyFailed, launchFailed }
    let mode: Mode
    var receipts: [String]
    var calls: [String] = []
    var directory: URL?

    init(_ mode: Mode, _ receipts: [String]) {
        self.mode = mode
        self.receipts = receipts
    }

    private func list() -> String {
        let phone = #"""
        {"identifier":"\#(Self.id)","connectionProperties":{"pairingState":"paired","tunnelState":"disconnected"},
         "hardwareProperties":{"platform":"iOS","deviceType":"iPhone","reality":"physical","marketingName":"iPhone 13 Pro","udid":"12345678-00000000FC000123"},
         "deviceProperties":{"name":"Phone","developerModeStatus":"enabled"}}
        """#
        let tablet = phone.replacingOccurrences(of: Self.id, with: Self.other)
            .replacingOccurrences(of: "FC000123", with: "DE000123")
            .replacingOccurrences(of: "iPhone", with: "iPad").replacingOccurrences(of: "iPad 13 Pro", with: "iPad Pro")
            .replacingOccurrences(of: #""Phone""#, with: mode == .ambiguous ? "\"\(Self.id)\"" : #""Bad\u202Ename""#)
        if mode == .sameName {
            let x = phone
            let y = x.replacingOccurrences(of: Self.id, with: Self.other)
                .replacingOccurrences(of: "FC000123", with: "DE000123")
            let collision = MobileID.computerLabels([(Self.id, "Phone"), (Self.other, "Phone")])[0]
            let z = x.replacingOccurrences(of: Self.id, with: "CCCCDDDD-1111-2222-3333-444455556666")
                .replacingOccurrences(of: "FC000123", with: "EF000123")
                .replacingOccurrences(of: #""name":"Phone""#, with: #""name":"\#(collision)""#)
            return #"{"devices":[\#(x),\#(y),\#(z)]}"#
        }
        var rows = [tablet]
        if mode != .missing {
            rows.append(mode == .disabled ? phone.replacingOccurrences(of: "enabled", with: "disabled") : phone)
        }
        if mode == .duplicate { rows.append(phone.replacingOccurrences(of: Self.id, with: Self.id.lowercased())) }
        let excluded = [("paired", "unpaired"), ("physical", "simulator"), ("iOS", "macOS"), ("iPhone", "Watch")]
        for (index, (old, new)) in excluded.enumerated() {
            let id = "00000000-0000-0000-0000-00000000000\(index)"
            rows.append(phone.replacingOccurrences(of: old, with: new).replacingOccurrences(of: Self.id, with: id)
                .replacingOccurrences(of: "FC000123", with: "FF00000\(index)"))
        }
        rows.append(phone.replacingOccurrences(of: Self.id, with: "--device")
            .replacingOccurrences(of: "FC000123", with: "FF000007"))
        return #"{"devices":[\#(rows.joined(separator: ","))]}"#
    }

    func run(_ args: [String], _ timeout: Int) throws -> Data {
        expect(args.first == "devicectl" && args.suffix(5) == ["--quiet", "--timeout", String(timeout), "--json-output", "-"],
               "unexpected Xcode command")
        let command = Array(args.dropFirst().dropLast(5))
        let target = ["--device", Self.id]
        let domain = target + ["--domain-type", "appDataContainer", "--domain-identifier", Self.app]
        let cache = "Library/Caches/AgentNotch."
        var result = "{}"
        switch command {
        case ["list", "devices"]:
            calls.append("list")
            result = list()
        case ["device", "info", "lockState"] + target:
            calls.append("lock")
            result = #"{"passcodeRequired":\#(mode == .locked)}"#
        case ["device", "info", "apps"] + target + ["--bundle-id", Self.app]:
            calls.append("apps")
            result = mode == .absent ? #"{"apps":[]}"# :
                #"{"apps":[{"bundleIdentifier":"\#(Self.app)","builtByDeveloper":\#(mode != .retail)}]}"#
        case ["device", "process", "launch"] + target + ["--terminate-existing", Self.app]:
            calls.append("launch")
            if mode == .launchFailed { throw CocoaError(.fileReadUnknown) }
        case let copy where copy.starts(with: ["device", "copy", "to"]):
            calls.append("copy")
            let source = URL(fileURLWithPath: copy[copy.count - 3])
            let folder = source.deletingLastPathComponent()
            directory = folder
            expect(copy == ["device", "copy", "to"] + domain + ["--source", source.path, "--destination", cache + "snapshot"],
                   "wrong app or target")
            for (url, mask) in [(source, 0o600), (folder, 0o700)] {
                let info = try FileManager.default.attributesOfItem(atPath: url.path)
                expect(info[.posixPermissions] as? Int == mask, "private local staging")
            }
            expect(try MobileSnapshot.decode(Data(contentsOf: source)) == Self.frame, "wrong snapshot")
            if mode == .copyFailed { throw CocoaError(.fileWriteUnknown) }
        case let copy where copy.starts(with: ["device", "copy", "from"]):
            calls.append("read")
            let url = directory!.appending(path: "AgentNotch.receipt")
            expect(copy == ["device", "copy", "from"] + domain + ["--source", cache + "receipt", "--destination", url.path],
                   "wrong receipt source")
            expect(!FileManager.default.fileExists(atPath: url.path), "reused local receipt")
            expect(!receipts.isEmpty, "receipt attempts exceeded")
            try Data(receipts.removeFirst().utf8).write(to: url)
        default: expect(false, "unexpected device action")
        }
        return Data(#"{"result":\#(result)}"#.utf8)
    }

    func check(_ expected: [String]) {
        expect(calls == expected, "unexpected command order or count")
        if let directory { expect(!FileManager.default.fileExists(atPath: directory.path), "transfer directory retained") }
    }
}

@main
struct DeviceTransferChecks {
    static func main() async throws {
        let list = Fixture(.normal, [])
        let devices = try await Transfer(attempts: 1) { try await list.run($0, $1) }.devices()
        expect(devices.count == 2 && devices[0].isTablet && devices[0].name == "iPad Pro", "paired physical devices and safe names")
        let phone = devices[1]
        expect(phone.id == Fixture.id && phone.name == "Phone" && !phone.isTablet, "selected phone")
        let collision = Fixture(.sameName, [])
        let similar = try await Transfer(attempts: 1) { try await collision.run($0, $1) }.devices()
        expect(similar.map(\.identifierSuffix) == ["FC000123", "DE000123", "EF000123"], "indistinguishable device choices")
        let ready = ["list", "lock", "apps"]
        let sent = ready + ["copy", "launch", "read"]
        func check(_ mode: Fixture.Mode, _ failure: Transfer.Failure?, _ calls: [String],
                   receipts: [String] = [Fixture.receipt], authorize: @escaping @Sendable () async -> Bool = { true }) async {
            let fake = Fixture(mode, receipts)
            let transfer = Transfer(attempts: receipts.count) { try await fake.run($0, $1) }
            do {
                let result = try await transfer.send(Fixture.frame, to: phone, authorize: authorize)
                expect(failure == nil && result.agents == 2 && result.visible == 1 && result.computers == 2, "wrong receipt")
            } catch {
                expect(failure != nil && error as? Transfer.Failure == failure, "wrong transfer failure")
            }
            await fake.check(calls)
        }
        for mode in [Fixture.Mode.duplicate, .missing, .ambiguous, .disabled] { await check(mode, .notReady, ["list"]) }
        await check(.locked, .locked, ["list", "lock"])
        await check(.absent, .missingApp, ready)
        await check(.retail, .missingApp, ready)
        await check(.normal, .interrupted, ready, authorize: { false })
        await Task {
            await check(.normal, .interrupted, ready, authorize: { withUnsafeCurrentTask { $0?.cancel() }; return true })
        }.value
        await check(.copyFailed, .unconfirmed, ready + ["copy"])
        await check(.launchFailed, .unconfirmed, ready + ["copy", "launch"])
        for (key, value) in [("42.125", "42"), ("version\":1", "version\":2"), ("computers\":2", "computers\":1"),
                             ("agents\":2", "agents\":1"), ("visible\":1", "visible\":3"), ("visible\":1", "visible\":-1")] {
            await check(.normal, .unconfirmed, sent, receipts: [Fixture.receipt.replacingOccurrences(of: key, with: value)])
        }
        await check(.normal, nil, sent + ["read"], receipts: [Fixture.receipt.replacingOccurrences(of: "42.125", with: "41"), Fixture.receipt])
        let late = Fixture(.normal, Array(repeating: "{}", count: 6) + [Fixture.receipt])
        let production = Transfer { try await late.run($0, $1) }
        let receipt = try await production.send(Fixture.frame, to: phone, authorize: { true })
        expect(receipt.visible == 1, "late confirmation")
        await late.check(sent + Array(repeating: "read", count: 6))
        let last = Fixture(.normal, ["{}", Fixture.receipt])
        let short = Transfer(receiptWindow: .milliseconds(260)) { try await last.run($0, $1) }
        let final = try await short.send(Fixture.frame, to: phone, authorize: { true })
        expect(final.visible == 1, "confirmation appeared during final interval")
        await last.check(sent + ["read"])
        print("OK selected Xcode device, private copy, cancellation and matching multi-computer receipt")
    }
}
