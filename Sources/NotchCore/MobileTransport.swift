import CryptoKit
import Foundation
import Network
import Security

public struct MobileEndpoint: Codable, Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public let pin: String

    public init(host: String, port: UInt16, pin: String) {
        self.host = host
        self.port = port
        self.pin = pin
    }

    var isValid: Bool {
        port != 0 && MobileWire.isDigest(pin) &&
            (Self.isPrivateIPv4(host) || Self.isLocalName(host))
    }

    public static func isPrivateIPv4(_ host: String) -> Bool {
        guard host.utf8.count <= 15 else { return false }
        let fields = host.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 4 else { return false }
        let octets = fields.compactMap { field -> UInt8? in
            guard let octet = UInt8(field), field == String(octet) else { return nil }
            return octet
        }
        guard octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (172, 16...31), (192, 168), (100, 64...127): return true
        default: return host == "127.0.0.1"
        }
    }

    private static func isLocalName(_ host: String) -> Bool {
        guard host.utf8.count <= 253 else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.last?.lowercased() == "local" && labels.allSatisfy { label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-" &&
                label.utf8.allSatisfy { byte in
                    (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 45
                }
        }
    }
}

public struct MobileInvitation: Codable, Equatable, Sendable {
    private static let prefix = "agent-notch://pair/v1/"
    static let lifetime: TimeInterval = 120

    public let endpoint: MobileEndpoint
    public let code: String
    public let expiresAt: TimeInterval

    public init(endpoint: MobileEndpoint, code: String, expiresAt: TimeInterval) {
        self.endpoint = endpoint
        self.code = code
        self.expiresAt = expiresAt
    }

    public var payload: String {
        Self.prefix + "\(endpoint.host)/\(endpoint.port)/\(endpoint.pin)/\(code)/\(expiresAt)"
    }

    public static func parse(_ payload: String) throws -> Self {
        guard payload.utf8.count <= 512, payload.hasPrefix(prefix) else {
            throw MobileTransportError.invalidInvitation
        }
        let fields = payload.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 5, let port = UInt16(fields[1]), fields[1] == String(port),
              let expiration = TimeInterval(fields[4]), fields[4] == String(expiration) else {
            throw MobileTransportError.invalidInvitation
        }
        let endpoint = MobileEndpoint(host: String(fields[0]), port: port, pin: String(fields[2]))
        let invitation = Self(endpoint: endpoint, code: String(fields[3]), expiresAt: expiration)
        _ = try invitation.validatedCode()
        return invitation
    }

    func validatedCode() throws -> Data {
        let remaining = expiresAt - Date().timeIntervalSince1970
        guard endpoint.isValid, remaining > 0, remaining <= Self.lifetime + 300,
              let secret = MobileWire.decodeSecret(code) else {
            throw MobileTransportError.invalidInvitation
        }
        return secret
    }
}

public struct MobileCredential: Codable, Equatable, Sendable {
    public let endpoint: MobileEndpoint
    public let token: String

    public init(endpoint: MobileEndpoint, token: String) {
        self.endpoint = endpoint
        self.token = token
    }
}

public enum MobileTransportError: Error, LocalizedError, Equatable, Sendable {
    case invalidEndpoint, invalidInvitation, invalidCredential, invalidResponse
    case unavailable, timedOut, revoked, storage, capacity, identityExpired

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "Enter a private Mac address and a valid port."
        case .invalidInvitation: return "This pairing code is invalid or has expired."
        case .invalidCredential: return "The saved pairing is invalid."
        case .invalidResponse: return "The Mac returned an invalid response."
        case .unavailable: return "The secure connection to the Mac is unavailable."
        case .timedOut: return "The secure connection to the Mac timed out."
        case .revoked: return "The Mac rejected this pairing."
        case .storage: return "The Mac could not read or save its pairing credentials."
        case .capacity: return "The Mac has reached its pairing limit."
        case .identityExpired: return "Restart mobile sharing to renew the Mac certificate, then pair your phone again."
        }
    }
}

public enum MobileTransport {
    public static func pair(_ invitation: MobileInvitation) async throws -> MobileCredential {
        let code = try invitation.validatedCode()
        let token = try await request(.pair, secret: code, endpoint: invitation.endpoint)
        guard token.count == MobileWire.secretSize else { throw MobileTransportError.invalidResponse }
        return MobileCredential(endpoint: invitation.endpoint, token: MobileWire.encodeSecret(token))
    }

    public static func fetch(_ credential: MobileCredential) async throws -> Data {
        guard credential.endpoint.isValid else { throw MobileTransportError.invalidEndpoint }
        guard let token = MobileWire.decodeSecret(credential.token) else {
            throw MobileTransportError.invalidCredential
        }
        return try await request(.fetch, secret: token, endpoint: credential.endpoint)
    }

    private static func request(_ operation: MobileWire.Operation, secret: Data, endpoint: MobileEndpoint) async throws -> Data {
        guard let port = NWEndpoint.Port(rawValue: endpoint.port) else { throw MobileTransportError.invalidEndpoint }
        let connection = NWConnection(
            host: NWEndpoint.Host(endpoint.host),
            port: port,
            using: MobileWire.clientParameters(pin: endpoint.pin)
        )
        let channel = MobileChannel(connection)
        defer { channel.cancel() }
        return try await withTaskCancellationHandler {
            try await channel.connect()
            try Task.checkCancellation()
            var request = Data([MobileWire.version, operation.rawValue])
            request.append(secret)
            try await channel.send(request)
            let limit = operation == .pair ? MobileWire.secretSize : MobileWire.maxSnapshotSize
            let response = try await channel.receive(limit: limit + 1)
            try Task.checkCancellation()
            switch response.first.flatMap(MobileWire.Status.init(rawValue:)) {
            case .success:
                return Data(response.dropFirst())
            case .denied where response.count == 1:
                throw operation == .fetch ? MobileTransportError.revoked : MobileTransportError.invalidInvitation
            case .unavailable where response.count == 1:
                throw MobileTransportError.unavailable
            default:
                throw MobileTransportError.invalidResponse
            }
        } onCancel: {
            channel.cancel()
        }
    }
}

enum MobileWire {
    static let version: UInt8 = 1
    static let secretSize = 32
    static let requestSize = 2 + secretSize
    static let maxSnapshotSize = 512 * 1024
    static let serverName = "agent-notch.invalid"
    static let protocolName = "agent-notch-mobile/1"
    private static let trustQueue = DispatchQueue(label: "AgentNotch.MobileTransport.Trust")

    enum Operation: UInt8 { case pair = 1, fetch = 2 }
    enum Status: UInt8 { case success = 0, denied = 1, unavailable = 2 }

    static func encodeSecret(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func decodeSecret(_ value: String) -> Data? {
        guard value.utf8.count == 43 else { return nil }
        let base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: base64 + "="), data.count == secretSize,
              encodeSecret(data) == value else { return nil }
        return data
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func isDigest(_ pin: String) -> Bool {
        pin.utf8.count == 64 && pin.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func clientParameters(pin: String) -> NWParameters {
        let tls = tlsOptions()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_tls_server_name(options, serverName)
        sec_protocol_options_set_verify_block(options, { _, protocolTrust, finish in
            let trust = sec_trust_copy_ref(protocolTrust).takeRetainedValue()
            guard SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
                  SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, serverName as CFString)) == errSecSuccess,
                  let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
                  digest(SecCertificateCopyData(leaf) as Data) == pin,
                  SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
                  SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess else {
                finish(false)
                return
            }
            finish(SecTrustEvaluateWithError(trust, nil))
        }, trustQueue)
        return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    }

    static func tlsOptions() -> NWProtocolTLS.Options {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_tls_tickets_enabled(options, false)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_tls_false_start_enabled(options, false)
        sec_protocol_options_add_tls_application_protocol(options, protocolName)
        return tls
    }
}

final class MobileChannel: Sendable {
    static let queue = DispatchQueue(label: "AgentNotch.MobileTransport")
    static let timeoutSeconds = 8

    private let connection: NWConnection
    private let deadline: DispatchTime

    init(_ connection: NWConnection) {
        self.connection = connection
        deadline = .now() + .seconds(Self.timeoutSeconds)
    }

    func cancel() { connection.cancel() }

    func connect() async throws {
        try await perform { (operation: MobileOperation<Void>) in
            self.connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    self.connection.stateUpdateHandler = nil
                    guard let metadata = self.connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
                          sec_protocol_metadata_get_negotiated_tls_protocol_version(metadata.securityProtocolMetadata) == .TLSv13,
                          Self.protocolName(metadata.securityProtocolMetadata) == MobileWire.protocolName else {
                        operation.finish(.failure(MobileTransportError.unavailable))
                        return
                    }
                    operation.finish(.success(()))
                case .waiting, .failed, .cancelled:
                    self.connection.stateUpdateHandler = nil
                    operation.finish(.failure(MobileTransportError.unavailable))
                default:
                    break
                }
            }
            self.connection.start(queue: Self.queue)
        }
    }

    private static func protocolName(_ metadata: sec_protocol_metadata_t) -> String? {
        if #available(macOS 15.5, iOS 18.5, *) {
            guard let name = sec_protocol_metadata_copy_negotiated_protocol(metadata) else { return nil }
            defer { free(UnsafeMutableRawPointer(mutating: name)) }
            return String(cString: name)
        } else {
            return sec_protocol_metadata_get_negotiated_protocol(metadata).map { String(cString: $0) }
        }
    }

    func send(_ body: Data, isolation: isolated (any Actor)? = #isolation) async throws {
        try await perform(isolation: isolation) { (operation: MobileOperation<Void>) in
            var length = UInt32(body.count).bigEndian
            var frame = withUnsafeBytes(of: &length) { Data($0) }
            frame.append(body)
            self.connection.send(content: frame, completion: .contentProcessed { error in
                operation.finish(error == nil ? .success(()) : .failure(MobileTransportError.unavailable))
            })
        }
    }

    func receive(limit: Int) async throws -> Data {
        let header = try await receiveExactly(4)
        let size = header.reduce(0) { ($0 << 8) | Int($1) }
        guard size > 0, size <= limit else { throw MobileTransportError.invalidResponse }
        return try await receiveExactly(size)
    }

    private func receiveExactly(_ count: Int) async throws -> Data {
        try await perform { (operation: MobileOperation<Data>) in
            self.connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let data, data.count == count, error == nil {
                    operation.finish(.success(data))
                } else {
                    operation.finish(.failure(MobileTransportError.unavailable))
                }
            }
        }
    }

    private func perform<Value: Sendable>(
        isolation: isolated (any Actor)? = #isolation,
        _ body: @escaping @Sendable (MobileOperation<Value>) -> Void
    ) async throws -> Value {
        try Task.checkCancellation()
        let result: Result<Value, any Error> = await withCheckedContinuation(isolation: isolation) { continuation in
            guard self.deadline > .now() else {
                continuation.resume(returning: .failure(MobileTransportError.timedOut))
                return
            }
            let operation = MobileOperation(continuation)
            let timeout = DispatchWorkItem {
                operation.finish(.failure(MobileTransportError.timedOut))
                self.cancel()
            }
            operation.timeout = timeout
            Self.queue.asyncAfter(deadline: self.deadline, execute: timeout)
            body(operation)
        }
        try Task.checkCancellation()
        return try result.get()
    }
}

// Network callbacks and their timers finish the continuation on the channel's serial queue.
private final class MobileOperation<Value: Sendable>: @unchecked Sendable {
    var timeout: DispatchWorkItem?
    private var continuation: CheckedContinuation<Result<Value, any Error>, Never>?

    init(_ continuation: CheckedContinuation<Result<Value, any Error>, Never>) {
        self.continuation = continuation
    }

    func finish(_ result: Result<Value, any Error>) {
        let current = continuation
        continuation = nil
        timeout?.cancel()
        timeout = nil
        current?.resume(returning: result)
    }
}
