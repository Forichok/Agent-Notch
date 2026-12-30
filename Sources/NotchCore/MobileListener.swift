#if os(macOS)
import Foundation
import Network
import Security

public struct MobilePairedDevice: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let label: String

    public init(id: UUID, label: String) {
        self.id = id
        self.label = label
    }
}

@MainActor
public final class MobileListener {
    private static let limit = 24

    private struct Pairing {
        let label: String
        let deadline: ContinuousClock.Instant
        let expiresAt: TimeInterval

        var isLive: Bool { deadline > .now && expiresAt > Date().timeIntervalSince1970 }
    }

    private struct Peer {
        let channel: MobileChannel
        let task: Task<Void, Never>
        let timeout: Task<Void, Never>
    }

    private let host: String
    private let port: UInt16
    private let store: MobileCredentialStore
    private let snapshot: @MainActor () async throws -> Data
    private var lock: FileHandle?
    private var listener: NWListener?
    private var startup: CheckedContinuation<Void, any Error>?
    private var startupTimer: Task<Void, Never>?
    private var invitations: [String: Pairing] = [:]
    private var state: MobileServerState?
    private var peers: [UUID: Peer] = [:]
    private var devices: [MobileStoredDevice] { state?.devices ?? [] }

    public private(set) var endpoint: MobileEndpoint?
    public var pairedDevices: [MobilePairedDevice] { devices.map(\.info) }

    public init(host: String, port: UInt16, directory: URL, snapshot: @escaping @MainActor () async throws -> Data) throws {
        guard MobileEndpoint.isPrivateIPv4(host) else { throw MobileTransportError.invalidEndpoint }
        self.host = host
        self.port = port
        self.store = try MobileCredentialStore(directory: directory)
        self.snapshot = snapshot
    }

    public func start() async throws {
        try Task.checkCancellation()
        guard listener == nil else {
            if endpoint != nil { return }
            throw MobileTransportError.unavailable
        }
        let lock = try store.acquireLock()
        let state = try MobileServerState.loadOrCreate(in: store)
        let records = state.devices
        guard records.count <= Self.limit,
              Set(records.map(\.info.id)).count == records.count,
              Set(records.map(\.tokenDigest)).count == records.count,
              records.allSatisfy({ MobileWire.isDigest($0.tokenDigest) }) else {
            throw MobileTransportError.storage
        }

        let tls = MobileWire.tlsOptions()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, try state.connectionIdentity())
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        guard let localPort = NWEndpoint.Port(rawValue: port) else { throw MobileTransportError.invalidEndpoint }
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: localPort)
        guard let listener = try? NWListener(using: parameters) else { throw MobileTransportError.unavailable }
        self.listener = listener
        self.lock = lock
        self.state = state
        let pin = state.pin
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                startup = continuation
                startupTimer = Task { [weak self, weak listener] in
                    do { try await Task.sleep(for: .seconds(5)) }
                    catch { return }
                    guard let self, let listener, self.listener === listener, self.endpoint == nil else { return }
                    self.shutdown(error: MobileTransportError.timedOut)
                }
                listener.stateUpdateHandler = { [weak self, weak listener] state in
                    MainActor.assumeIsolated {
                        guard let self, let listener, self.listener === listener else { return }
                        self.listenerChanged(state, pin: pin)
                    }
                }
                listener.newConnectionHandler = { [weak self, weak listener] connection in
                    MainActor.assumeIsolated {
                        guard let self, let listener, self.listener === listener else {
                            connection.cancel()
                            return
                        }
                        self.accept(connection)
                    }
                }
                listener.start(queue: .main)
            }
        } onCancel: { [weak self, weak listener] in
            Task { @MainActor in
                guard let self, let listener, self.listener === listener else { return }
                self.shutdown(error: CancellationError())
            }
        }
    }

    public func stop() { shutdown(error: CancellationError()) }

    public static func savedDevices(in directory: URL) throws -> [MobilePairedDevice] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let store = try MobileCredentialStore(directory: directory)
        return try MobileServerState.existing(in: store)?.devices.map(\.info) ?? []
    }

    /// Dropping a lost iPhone must not require opening the service to that iPhone.
    public static func forget(id: UUID, directory: URL) throws {
        let store = try MobileCredentialStore(directory: directory)
        let lock = try store.acquireLock()
        defer { try? lock.close() }
        guard var state = try MobileServerState.existing(in: store) else { return }
        state.devices.removeAll { $0.info.id == id }
        try state.save(in: store)
    }

    public func makeInvitation(label: String) throws -> MobileInvitation {
        guard let endpoint, let state else { throw MobileTransportError.unavailable }
        guard try !state.needsRenewal() else { throw MobileTransportError.identityExpired }
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 100,
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw MobileTransportError.invalidInvitation
        }
        invitations = invitations.filter { $0.value.isLive }
        func matches(_ other: String) -> Bool {
            name.compare(other, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        }
        guard !devices.contains(where: { matches($0.info.label) }),
              !invitations.values.contains(where: { matches($0.label) }) else {
            throw MobileTransportError.invalidInvitation
        }
        guard devices.count + invitations.count < Self.limit else { throw MobileTransportError.capacity }
        let code = try Self.randomSecret()
        let expiresAt = Date().timeIntervalSince1970 + MobileInvitation.lifetime
        let deadline = ContinuousClock.now + .seconds(MobileInvitation.lifetime)
        invitations[MobileWire.digest(code)] = Pairing(label: name, deadline: deadline, expiresAt: expiresAt)
        return MobileInvitation(endpoint: endpoint, code: MobileWire.encodeSecret(code), expiresAt: expiresAt)
    }

    public func discardInvitations() { invitations.removeAll() }

    public func isPending(_ invitation: MobileInvitation) -> Bool {
        guard invitation.endpoint == endpoint, let code = MobileWire.decodeSecret(invitation.code),
              let pairing = invitations[MobileWire.digest(code)] else { return false }
        return pairing.expiresAt == invitation.expiresAt && pairing.isLive
    }

    public func revoke(id: UUID) throws {
        guard lock != nil else { throw MobileTransportError.unavailable }
        let remaining = devices.filter { $0.info.id != id }
        guard remaining.count != devices.count else { return }
        try save(remaining)
    }

    private func listenerChanged(_ state: NWListener.State, pin: String) {
        switch state {
        case .ready:
            guard let port = listener?.port, port.rawValue != 0 else {
                shutdown(error: MobileTransportError.unavailable)
                return
            }
            endpoint = MobileEndpoint(host: host, port: port.rawValue, pin: pin)
            finishStartup(.success(()))
        case .waiting, .failed, .cancelled:
            shutdown(error: MobileTransportError.unavailable)
        default:
            break
        }
    }

    private func shutdown(error: any Error) {
        let current = listener
        listener = nil
        endpoint = nil
        current?.stateUpdateHandler = nil
        current?.newConnectionHandler = nil
        current?.cancel()
        discardInvitations()
        for (id, _) in peers { cancelPeer(id) }
        try? lock?.close()
        lock = nil
        finishStartup(.failure(error))
    }

    private func finishStartup(_ result: Result<Void, any Error>) {
        startupTimer?.cancel()
        startupTimer = nil
        let continuation = startup
        startup = nil
        continuation?.resume(with: result)
    }

    private func accept(_ connection: NWConnection) {
        guard endpoint != nil, peers.count < 8 else {
            connection.cancel()
            return
        }
        let id = UUID()
        let channel = MobileChannel(connection)
        let timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(MobileChannel.timeoutSeconds)) }
            catch { return }
            self?.cancelPeer(id)
        }
        let task = Task { [weak self] in
            await self?.serve(channel)
            self?.removePeer(id)
        }
        peers[id] = Peer(channel: channel, task: task, timeout: timeout)
    }

    private func cancelPeer(_ id: UUID) {
        peers[id]?.channel.cancel()
        peers[id]?.task.cancel()
        peers[id]?.timeout.cancel()
    }

    private func removePeer(_ id: UUID) {
        guard let peer = peers.removeValue(forKey: id) else { return }
        peer.timeout.cancel()
        peer.channel.cancel()
    }

    private func serve(_ channel: MobileChannel) async {
        do {
            try await channel.connect()
            let request = try await channel.receive(limit: MobileWire.requestSize)
            guard request.count == MobileWire.requestSize, request.first == MobileWire.version,
                  let operation = MobileWire.Operation(rawValue: request[request.startIndex + 1]) else { return }
            let digest = MobileWire.digest(Data(request.dropFirst(2)))
            try Task.checkCancellation()
            switch operation {
            case .pair:
                try await channel.send(pairingResponse(digest))
            case .fetch:
                try await sendSnapshot(on: channel, to: digest)
            }
        } catch {
            // A broken or malformed connection is closed without a response.
        }
    }

    private func pairingResponse(_ digest: String) -> Data {
        guard let invitation = invitations.removeValue(forKey: digest), invitation.isLive else {
            return Self.response(.denied)
        }
        do {
            let token = try Self.randomSecret()
            let info = MobilePairedDevice(id: UUID(), label: invitation.label)
            try save(devices + [MobileStoredDevice(info: info, tokenDigest: MobileWire.digest(token))])
            return Self.response(.success, token)
        } catch {
            return Self.response(.unavailable)
        }
    }

    private func sendSnapshot(on channel: MobileChannel, to digest: String) async throws {
        guard isPaired(digest) else {
            try await channel.send(Self.response(.denied))
            return
        }
        let data = try? await snapshot()
        try Task.checkCancellation()
        guard isPaired(digest) else {
            try await channel.send(Self.response(.denied))
            return
        }
        guard let data, data.count <= MobileWire.maxSnapshotSize else {
            try await channel.send(Self.response(.unavailable))
            return
        }
        try await channel.send(Self.response(.success, data))
    }

    private func isPaired(_ digest: String) -> Bool {
        devices.contains { $0.tokenDigest == digest }
    }

    private func save(_ devices: [MobileStoredDevice]) throws {
        guard var state, lock != nil else { throw MobileTransportError.unavailable }
        state.devices = devices
        try state.save(in: store)
        self.state = state
    }

    private static func response(_ status: MobileWire.Status, _ data: Data = Data()) -> Data {
        var response = Data([status.rawValue])
        response.append(data)
        return response
    }

    private static func randomSecret() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: MobileWire.secretSize)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw MobileTransportError.storage
        }
        return Data(bytes)
    }
}
#endif
