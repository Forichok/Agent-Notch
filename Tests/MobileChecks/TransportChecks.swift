import Foundation
import Network
import Security

@main
struct TransportChecks {
    @MainActor
    static func main() async throws {
        try invitationPayloadRejectsUnsafeInput()
        try await pairingRequiresPinnedTLSAndSurvivesRestart()
        try await discardedInvitationsCannotPair()
        try await removeWithoutListening()
        try await revokedDevicesCannotReceiveAnInFlightSnapshot()
        try await cancellingFetchStopsTheClient()
        try await snapshotFramesStayWithinLimit()
        try await expiredIdentityIsRejectedAndRenewed()
        print("Mobile transport checks passed")
    }

    static func invitationPayloadRejectsUnsafeInput() throws {
        let pin = String(repeating: "a", count: 64)
        let code = String(repeating: "A", count: 43)
        let expiresAt = Date().timeIntervalSince1970 + 60
        for host in ["127.0.0.1", "192.168.10.11", "100.100.10.11", "macbook.local"] {
            let endpoint = MobileEndpoint(host: host, port: 4321, pin: pin)
            let invitation = MobileInvitation(endpoint: endpoint, code: code, expiresAt: expiresAt)
            let parsed = try MobileInvitation.parse(invitation.payload)
            try require(parsed == invitation, "Pairing payload did not round-trip for \(host)")
        }
        for host in ["8.8.8.8", "100.128.0.1", "127.1", "192.168.010.11", "macbook.local.example.com", "m%61c.local", "a..local", "::1"] {
            let endpoint = MobileEndpoint(host: host, port: 4321, pin: pin)
            let invitation = MobileInvitation(endpoint: endpoint, code: code, expiresAt: expiresAt)
            try expect(.invalidInvitation) { _ = try MobileInvitation.parse(invitation.payload) }
        }
        let endpoint = MobileEndpoint(host: "127.0.0.1", port: 4321, pin: pin)
        let expired = MobileInvitation(endpoint: endpoint, code: code, expiresAt: 1)
        try expect(.invalidInvitation) { _ = try MobileInvitation.parse(expired.payload) }
        let malformed = MobileInvitation(endpoint: endpoint, code: code + "=", expiresAt: expiresAt)
        try expect(.invalidInvitation) { _ = try MobileInvitation.parse(malformed.payload) }
    }

    @MainActor
    static func pairingRequiresPinnedTLSAndSurvivesRestart() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = Data(#"{"sessions":[]}"#.utf8)
        let listener = try MobileListener(host: "127.0.0.1", port: 0, directory: directory) { data }
        try await listener.start()
        defer { listener.stop() }

        let invitation = try listener.makeInvitation(label: "Test phone")
        try expect(.invalidInvitation) { _ = try listener.makeInvitation(label: " TEST PHONE ") }
        let changedPin = String(repeating: invitation.endpoint.pin.first == "a" ? "b" : "a", count: 64)
        let wrongEndpoint = MobileEndpoint(host: "127.0.0.1", port: invitation.endpoint.port, pin: changedPin)
        let wrongPin = MobileInvitation(endpoint: wrongEndpoint, code: invitation.code, expiresAt: invitation.expiresAt)
        try await expectAsync(.unavailable) { _ = try await MobileTransport.pair(wrongPin) }
        try require(listener.pairedDevices.isEmpty, "Pairing ran before verifying the certificate pin")

        let credential = try await MobileTransport.pair(invitation)
        let fetched = try await MobileTransport.fetch(credential)
        try require(fetched == data, "Paired phone could not read the snapshot")
        try await expectAsync(.invalidInvitation) { _ = try await MobileTransport.pair(invitation) }
        guard let device = listener.pairedDevices.first else { throw Failure("Paired device is missing") }
        try require(device.label == "Test phone", "Pairing discarded the device name")
        try expect(.invalidInvitation) { _ = try listener.makeInvitation(label: device.label) }
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let contents = try Data(contentsOf: file)
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
            try require(contents.range(of: Data(credential.token.utf8)) == nil, "A pairing token was written to disk")
            try require((mode?.uint16Value ?? 0) & 0o077 == 0, "A credential file grants group or other access")
        }
        listener.stop()
        try await expectAsync(.unavailable) { _ = try await MobileTransport.fetch(credential) }

        let restarted = try MobileListener(host: "127.0.0.1", port: 0, directory: directory) { data }
        try await restarted.start()
        defer { restarted.stop() }
        guard let endpoint = restarted.endpoint else { throw Failure("Restarted listener has no endpoint") }
        try require(endpoint.pin == credential.endpoint.pin, "Listener restart changed its certificate")
        let updated = MobileCredential(endpoint: endpoint, token: credential.token)
        let fetchedAfterRestart = try await MobileTransport.fetch(updated)
        try require(fetchedAfterRestart == data, "Listener restart forgot an authorized device")
        try restarted.revoke(id: device.id)
        try await expectAsync(.revoked) { _ = try await MobileTransport.fetch(updated) }
        restarted.stop()

        let reopened = try MobileListener(host: "127.0.0.1", port: 0, directory: directory) { data }
        try await reopened.start()
        defer { reopened.stop() }
        guard let reopenedEndpoint = reopened.endpoint else { throw Failure("Reopened listener has no endpoint") }
        try await expectAsync(.revoked) {
            _ = try await MobileTransport.fetch(MobileCredential(endpoint: reopenedEndpoint, token: credential.token))
        }
    }

    @MainActor
    static func discardedInvitationsCannotPair() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let listener = try MobileListener(host: "127.0.0.1", port: 0, directory: directory) { Data() }
        try await listener.start()
        defer { listener.stop() }

        let discarded = try listener.makeInvitation(label: "Dismissed code")
        try require(listener.isPending(discarded), "New invitation is missing")
        listener.discardInvitations()
        try require(!listener.isPending(discarded), "Dismissed invitation is still pending")
        try await expectAsync(.invalidInvitation) { _ = try await MobileTransport.pair(discarded) }

        let used = try listener.makeInvitation(label: "Paired phone")
        _ = try await MobileTransport.pair(used)
        try require(!listener.isPending(used), "Used invitation is still pending")
    }

    @MainActor
    static func revokedDevicesCannotReceiveAnInFlightSnapshot() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = SnapshotGate()
        let listener = try MobileListener(host: "127.0.0.1", port: 0, directory: directory) {
            await gate.snapshot()
        }
        try await listener.start()
        defer { listener.stop() }
        let credential = try await MobileTransport.pair(listener.makeInvitation(label: "Second phone"))
        guard let device = listener.pairedDevices.first else { throw Failure("Paired device is missing") }
        let result = Task { try await MobileTransport.fetch(credential) }
        try await gate.waitForRequest()
        try listener.revoke(id: device.id)
        gate.release()
        try await expectAsync(.revoked) { _ = try await result.value }
    }

    @MainActor
    static func cancellingFetchStopsTheClient() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = SnapshotGate()
        let listener = try MobileListener(host: "127.0.0.1", port: 0, directory: directory) {
            await gate.snapshot()
        }
        try await listener.start()
        defer { listener.stop() }
        let credential = try await MobileTransport.pair(listener.makeInvitation(label: "Test phone"))
        let result = Task { try await MobileTransport.fetch(credential) }
        try await gate.waitForRequest()
        defer { gate.release() }
        result.cancel()
        do { _ = try await result.value }
        catch is CancellationError { return }
        throw Failure("Cancelling a fetch did not cancel its result")
    }

    @MainActor
    static func removeWithoutListening() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let listener = try MobileListener(host: "127.0.0.1", port: 0, directory: directory) { Data() }
        try await listener.start()
        defer { listener.stop() }
        let key = try await MobileTransport.pair(listener.makeInvitation(label: "Example"))
        guard let device = listener.pairedDevices.first else { throw Failure("Pairing not stored") }
        try expect(.storage) { try MobileListener.forget(id: device.id, directory: directory) }
        listener.stop()
        let known = try MobileListener.savedDevices(in: directory)
        try require(known == [device], "Offline list missing device")
        try MobileListener.forget(id: device.id, directory: directory)
        let empty = try MobileListener.savedDevices(in: directory)
        try require(empty.isEmpty, "Could not remove offline")
        try await listener.start()
        guard let endpoint = listener.endpoint else { throw Failure("Missing endpoint") }
        try await expectAsync(.revoked) {
            _ = try await MobileTransport.fetch(MobileCredential(endpoint: endpoint, token: key.token))
        }
    }

    @MainActor
    static func snapshotFramesStayWithinLimit() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let largestSnapshot = Data(repeating: 7, count: 512 * 1024)
        let snapshot = SnapshotFixture(largestSnapshot)
        let listener = try MobileListener(host: "127.0.0.1", port: 0, directory: directory) { snapshot.data }
        try await listener.start()
        defer { listener.stop() }
        let credential = try await MobileTransport.pair(listener.makeInvitation(label: "Test phone"))
        let fetched = try await MobileTransport.fetch(credential)
        try require(fetched == largestSnapshot, "The maximum-size snapshot was truncated")
        snapshot.data.append(7)
        try await expectAsync(.unavailable) { _ = try await MobileTransport.fetch(credential) }
    }

    @MainActor
    static func expiredIdentityIsRejectedAndRenewed() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try expiredIdentity(in: directory)
        let pin = MobileWire.digest(fixture.certificate)
        let tls = MobileWire.tlsOptions()
        guard let certificate = SecCertificateCreateWithData(nil, fixture.certificate as CFData),
              let key = SecKeyCreateWithData(fixture.privateKey as CFData, [
                  kSecAttrKeyType: kSecAttrKeyTypeRSA,
                  kSecAttrKeyClass: kSecAttrKeyClassPrivate,
              ] as CFDictionary, nil),
              let identity = SecIdentityCreate(nil, certificate, key),
              let protocolIdentity = sec_identity_create(identity) else {
            throw Failure("Could not load the expired TLS fixture")
        }
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, protocolIdentity)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let insecure = try NWListener(using: parameters)
        defer { insecure.cancel() }
        insecure.newConnectionHandler = { connection in connection.start(queue: MobileChannel.queue) }
        let port = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, any Error>) in
            insecure.stateUpdateHandler = { [weak insecure] state in
                switch state {
                case .ready:
                    insecure?.stateUpdateHandler = nil
                    continuation.resume(returning: insecure?.port?.rawValue ?? 0)
                case .failed, .waiting, .cancelled:
                    insecure?.stateUpdateHandler = nil
                    continuation.resume(throwing: Failure("Expired TLS fixture could not bind to loopback"))
                default:
                    break
                }
            }
            insecure.start(queue: .main)
        }
        let oldToken = MobileWire.encodeSecret(Data(repeating: 1, count: 32))
        let expiredEndpoint = MobileEndpoint(host: "127.0.0.1", port: port, pin: pin)
        try await expectAsync(.unavailable) {
            _ = try await MobileTransport.fetch(MobileCredential(endpoint: expiredEndpoint, token: oldToken))
        }
        insecure.cancel()

        let pairing = StoredDevice(
            info: .init(id: UUID(), label: "Old phone"),
            tokenDigest: MobileWire.digest(Data(repeating: 1, count: 32))
        )
        let state = IdentityFixture(certificate: fixture.certificate, privateKey: fixture.privateKey, devices: [pairing])
        let store = try MobileCredentialStore(directory: directory)
        try store.write(state, to: "identity.json")
        let renewed = try MobileListener(host: "127.0.0.1", port: 0, directory: directory) { Data() }
        try await renewed.start()
        defer { renewed.stop() }
        let invitation = try renewed.makeInvitation(label: "Renewed pairing")
        try require(invitation.endpoint.pin != pin, "Server reused an expired certificate")
        try require(renewed.pairedDevices.isEmpty, "Server kept pairings for an expired certificate")
        try await expectAsync(.revoked) {
            _ = try await MobileTransport.fetch(MobileCredential(endpoint: invitation.endpoint, token: oldToken))
        }
        _ = try await MobileTransport.pair(invitation)
    }

    private struct StoredDevice: Encodable {
        let info: MobilePairedDevice
        let tokenDigest: String
    }

    private struct IdentityFixture: Encodable {
        let certificate: Data
        let privateKey: Data
        let devices: [StoredDevice]
    }

    private static func expiredIdentity(in directory: URL) throws -> IdentityFixture {
        let config = """
            [ca]
            default_ca=test_ca
            [test_ca]
            database=index.txt
            new_certs_dir=.
            serial=serial
            policy=test_policy
            default_md=sha256
            x509_extensions=ext
            [test_policy]
            commonName=supplied
            [ext]
            basicConstraints=critical,CA:FALSE
            keyUsage=critical,digitalSignature,keyEncipherment
            extendedKeyUsage=serverAuth
            subjectAltName=DNS:agent-notch.invalid
            """
        try config.write(to: directory.appendingPathComponent("ca.cnf"), atomically: true, encoding: .utf8)
        try Data().write(to: directory.appendingPathComponent("index.txt"))
        try Data("01\n".utf8).write(to: directory.appendingPathComponent("serial"))
        try openssl(["req", "-new", "-newkey", "rsa:2048", "-sha256", "-nodes", "-keyout", "key.pem",
                     "-subj", "/CN=agent-notch.invalid", "-out", "fixture.csr"], in: directory)
        try openssl(["ca", "-batch", "-selfsign", "-notext", "-config", "ca.cnf", "-keyfile", "key.pem",
                     "-startdate", "20000101000000Z", "-enddate", "20010101000000Z",
                     "-in", "fixture.csr", "-out", "fixture.pem"], in: directory)
        try openssl(["x509", "-in", "fixture.pem", "-outform", "der", "-out", "cert.der"], in: directory)
        try openssl(["rsa", "-in", "key.pem", "-outform", "der", "-out", "key.der"], in: directory)
        return try IdentityFixture(
            certificate: Data(contentsOf: directory.appendingPathComponent("cert.der")),
            privateKey: Data(contentsOf: directory.appendingPathComponent("key.der")),
            devices: []
        )
    }

    private static func openssl(_ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.currentDirectoryURL = directory
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try require(process.terminationStatus == 0, "Could not generate the expired TLS fixture")
    }

    static func testDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return directory
    }

    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw Failure(message) }
    }

    static func expect(_ error: MobileTransportError, _ operation: () throws -> Void) throws {
        do { try operation() }
        catch let actual as MobileTransportError where actual == error { return }
        throw Failure("Expected \(error)")
    }

    @MainActor
    static func expectAsync(_ error: MobileTransportError, _ operation: () async throws -> Void) async throws {
        do { try await operation() }
        catch let actual as MobileTransportError where actual == error { return }
        throw Failure("Expected \(error)")
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}

@MainActor
private final class SnapshotFixture {
    var data: Data
    init(_ data: Data) { self.data = data }
}

@MainActor
private final class SnapshotGate {
    private var request: CheckedContinuation<Data, Never>?

    func snapshot() async -> Data {
        await withCheckedContinuation { request = $0 }
    }

    func waitForRequest() async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while request == nil && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard request != nil else { throw TransportChecks.Failure("Server did not request the snapshot") }
    }

    func release() {
        request?.resume(returning: Data("private snapshot".utf8))
        request = nil
    }
}
