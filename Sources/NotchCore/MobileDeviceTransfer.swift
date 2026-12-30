import Darwin
import Foundation

/// One user-initiated transfer to an existing development build. Never installs or pairs.
public struct MobileDeviceTransfer: Sendable {
    public struct Device: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let model: String
        public let isTablet: Bool
        /// A short, distinct suffix of the hardware identifier shown by Xcode.
        public let identifierSuffix: String
    }

    public struct Receipt: Sendable {
        public let visible: Int
        public let agents: Int
        public let computers: Int
    }

    public enum Failure: Error {
        case unavailable, locked, missingApp, notReady, interrupted, unconfirmed
    }

    private static let app = "com.forichok.agentnotch.mobile"
    private static let cache = "Library/Caches/AgentNotch."
    private let run: @Sendable ([String], Int) async throws -> Data
    private let attempts: Int
    private let receiptWindow: Duration

    public init() {
        self.init { try await Self.capture($0, timeout: $1) }
    }

    init(attempts: Int = 16, receiptWindow: Duration = .seconds(29),
         run: @escaping @Sendable ([String], Int) async throws -> Data) {
        self.run = run
        self.attempts = attempts
        self.receiptWindow = receiptWindow
    }

    private struct Reply: Decodable {
        struct Result: Decodable {
            struct App: Decodable {
                let bundleIdentifier: String
                let builtByDeveloper: Bool?
            }
            let devices: [Record]?
            let passcodeRequired: Bool?
            let apps: [App]?
        }
        let result: Result
    }

    private struct Record: Decodable {
        struct Connection: Decodable { let pairingState: String? }
        struct Hardware: Decodable {
            let platform, deviceType, reality, marketingName, udid, serialNumber: String?
        }
        struct Properties: Decodable { let name, developerModeStatus: String? }
        let identifier: String?
        let connectionProperties: Connection?
        let hardwareProperties: Hardware?
        let deviceProperties: Properties?
    }

    public func devices() async throws -> [Device] {
        try await inventory().map(\.device)
    }

    private func inventory() async throws -> [(device: Device, enabled: Bool)] {
        guard let rows = try await request(["list", "devices"]).devices else { throw Failure.unavailable }
        // devicectl also accepts names and hardware identifiers as selectors.
        var matches = [UUID: Int]()
        for row in rows {
            for value in [row.identifier, row.deviceProperties?.name, row.hardwareProperties?.udid,
                          row.hardwareProperties?.serialNumber] {
                if let value, let uuid = UUID(uuidString: value) { matches[uuid, default: 0] += 1 }
            }
        }
        let identifiers = rows.compactMap { $0.hardwareProperties?.udid?.uppercased() }
        var items: [(device: Device, enabled: Bool)] = []
        for row in rows {
            guard let raw = row.identifier, raw.utf8.count == 36, let uuid = UUID(uuidString: raw), matches[uuid] == 1,
                  row.connectionProperties?.pairingState == "paired", let hardware = row.hardwareProperties,
                  hardware.platform == "iOS", hardware.reality == "physical",
                  let hardwareID = hardware.udid?.uppercased(), (15...42).contains(hardwareID.utf8.count),
                  hardwareID.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || $0 == 45 }),
                  let type = hardware.deviceType, type == "iPhone" || type == "iPad" else { continue }
            // Don't derive identity from a device name. A third device can
            // have the same name as a distinguishing label we generate.
            guard let length = stride(from: 6, through: 12, by: 2).first(where: { n in
                identifiers.lazy.filter { $0.suffix(n) == hardwareID.suffix(n) }.prefix(2).count == 1
            }) else { continue }
            let model = MobileSources.label(hardware.marketingName, fallback: type)
            let name = MobileSources.label(row.deviceProperties?.name, fallback: model)
            let device = Device(id: uuid.uuidString, name: name, model: model, isTablet: type == "iPad",
                                identifierSuffix: String(hardwareID.suffix(length)))
            items.append((device, row.deviceProperties?.developerModeStatus == "enabled"))
        }
        return items
    }

    public func preflight(_ device: Device) async throws {
        guard try await inventory().contains(where: { $0.device == device && $0.enabled }) else {
            throw Failure.notReady
        }
        let target = ["--device", device.id]
        let lock = try await request(["device", "info", "lockState"] + target)
        guard lock.passcodeRequired == false else { throw Failure.locked }
        let installed = try await request(["device", "info", "apps"] + target + ["--bundle-id", Self.app])
        guard let apps = installed.apps, apps.count == 1, apps[0].bundleIdentifier == Self.app,
              apps[0].builtByDeveloper == true else { throw Failure.missingApp }
    }

    public func send(_ snapshot: MobileSnapshot, to device: Device,
                     authorize: @escaping @Sendable () async -> Bool) async throws -> Receipt {
        guard let bytes = try? snapshot.encoded() else { throw Failure.interrupted }
        try await preflight(device)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        guard mkdir(directory.path, 0o700) == 0 else { throw Failure.interrupted }
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appending(path: "AgentNotch.snapshot")
        let destination = directory.appending(path: "AgentNotch.receipt")
        let domain = ["--device", device.id, "--domain-type", "appDataContainer", "--domain-identifier", Self.app]
        let fd = open(source.path, O_WRONLY | O_CLOEXEC | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw Failure.interrupted }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try file.write(contentsOf: bytes)
            try file.close()
        } catch { throw Failure.interrupted }
        guard !Task.isCancelled, await authorize(), !Task.isCancelled else { throw Failure.interrupted }
        // Once copy starts, even a timeout may mean the snapshot reached the device.
        do {
            try await request(["device", "copy", "to"] + domain +
                              ["--source", source.path, "--destination", Self.cache + "snapshot"], timeout: 25)
            try FileManager.default.removeItem(at: source)
            try await request(["device", "process", "launch", "--device", device.id, "--terminate-existing", Self.app])
            let deadline = ContinuousClock.now + receiptWindow
            let read = ["device", "copy", "from"] + domain + ["--source", Self.cache + "receipt", "--destination", destination.path]
            for attempt in 0..<attempts {
                // The window covers time for iOS to open the list. Always make
                // one last bounded read at its end, even after a slow copy.
                if attempt > 0 {
                    let next = ContinuousClock.now + .milliseconds(min(attempt, 6) * 500)
                    try await Task.sleep(until: min(next, deadline), clock: .continuous)
                }
                guard unlink(destination.path) == 0 || errno == ENOENT else { break }
                let remaining = ContinuousClock.now.duration(to: deadline)
                let timeout = min(5, max(1, Int(remaining.components.seconds)))
                if (try? await request(read, timeout: timeout)) != nil,
                   let receipt = try? Self.verify(destination, snapshot) { return receipt }
                if remaining <= .zero { break }
            }
        } catch { throw Failure.unconfirmed }
        throw Failure.unconfirmed
    }

    private static func verify(_ url: URL, _ snapshot: MobileSnapshot) throws -> Receipt {
        struct Confirmation: Decodable {
            let version, computers, agents, visible: Int
            let generatedAt: TimeInterval
        }
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.unconfirmed }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, (1...4096).contains(info.st_size),
              let data = try file.read(upToCount: 4097), data.count == info.st_size else { throw Failure.unconfirmed }
        let result = try JSONDecoder().decode(Confirmation.self, from: data)
        guard result.version == snapshot.version, result.generatedAt == snapshot.generatedAt,
              result.computers == snapshot.hosts.count, result.agents == snapshot.hosts.reduce(0, { $0 + $1.agents.count }),
              (0...result.agents).contains(result.visible) else { throw Failure.unconfirmed }
        return Receipt(visible: result.visible, agents: result.agents, computers: result.computers)
    }

    @discardableResult
    private func request(_ arguments: [String], timeout: Int = 15) async throws -> Reply.Result {
        guard !Task.isCancelled else { throw Failure.interrupted }
        let args = ["devicectl"] + arguments + ["--quiet", "--timeout", String(timeout), "--json-output", "-"]
        do {
            let bytes = try await run(args, timeout)
            try Task.checkCancellation()
            return try JSONDecoder().decode(Reply.self, from: bytes).result
        } catch { throw Task.isCancelled ? Failure.interrupted : Failure.unavailable }
    }

    private static func capture(_ arguments: [String], timeout: Int) async throws -> Data {
        let process = Process(), pipe = Pipe()
        let reader = pipe.fileHandleForReading
        defer { try? reader.close(); try? pipe.fileHandleForWriting.close() }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.environment = ProcessInfo.processInfo.environment.filter { ["HOME", "USER", "LOGNAME", "TMPDIR"].contains($0.key) }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let fd = reader.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.unavailable }
        let deadline = ContinuousClock.now + .seconds(timeout + 2)
        try Task.checkCancellation()
        try process.run()
        try? pipe.fileHandleForWriting.close()
        defer { if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) } }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                guard data.count + count <= 1_048_576 else { throw Failure.unavailable }
                data.append(contentsOf: buffer.prefix(count))
            } else if count == 0 && !process.isRunning {
                guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw Failure.unavailable }
                return data
            } else {
                guard count == 0 || errno == EAGAIN || errno == EINTR else { throw Failure.unavailable }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        throw Failure.unavailable
    }
}
