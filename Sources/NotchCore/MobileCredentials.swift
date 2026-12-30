#if os(macOS)
import Darwin
import Foundation
import Security

struct MobileCredentialStore {
    private static let maxFileSize = 32 * 1024
    private let directory: URL

    init(directory: URL) throws {
        guard directory.isFileURL else { throw MobileTransportError.storage }
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw MobileTransportError.storage
        }
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_uid == geteuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o077 == 0 else {
            throw MobileTransportError.storage
        }
        self.directory = directory
    }

    func acquireLock() throws -> FileHandle {
        let path = directory.appendingPathComponent("pairing.lock").path
        let descriptor = open(path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw MobileTransportError.storage }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard Self.isPrivateFile(descriptor), flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            throw MobileTransportError.storage
        }
        return handle
    }

    func read<Value: Decodable>(_ type: Value.Type, from name: String) throws -> Value? {
        let descriptor = open(directory.appendingPathComponent(name).path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if descriptor < 0 && errno == ENOENT { return nil }
        guard descriptor >= 0 else { throw MobileTransportError.storage }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            guard Self.isPrivateFile(descriptor),
                  let data = try handle.read(upToCount: Self.maxFileSize + 1), data.count <= Self.maxFileSize else {
                throw MobileTransportError.storage
            }
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            throw MobileTransportError.storage
        }
    }

    func write<Value: Encodable>(_ value: Value, to name: String) throws {
        let staging = directory.appendingPathComponent(UUID().uuidString)
        let destination = directory.appendingPathComponent(name)
        let descriptor = open(staging.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw MobileTransportError.storage }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { _ = unlink(staging.path) }
        do {
            let data = try JSONEncoder().encode(value)
            guard data.count <= Self.maxFileSize else { throw MobileTransportError.storage }
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            guard rename(staging.path, destination.path) == 0 else { throw MobileTransportError.storage }
        } catch {
            throw MobileTransportError.storage
        }
    }

    private static func isPrivateFile(_ descriptor: Int32) -> Bool {
        var info = stat()
        return fstat(descriptor, &info) == 0 && info.st_uid == geteuid() &&
            info.st_mode & S_IFMT == S_IFREG && info.st_mode & 0o077 == 0
    }
}

struct MobileStoredDevice: Codable {
    let info: MobilePairedDevice
    let tokenDigest: String
}

struct MobileServerState: Codable {
    private static let filename = "identity.json"
    private let certificate: Data
    private let privateKey: Data
    var devices: [MobileStoredDevice]

    var pin: String { MobileWire.digest(certificate) }

    func needsRenewal() throws -> Bool {
        guard let certificate = SecCertificateCreateWithData(nil, self.certificate as CFData),
              let values = SecCertificateCopyValues(certificate, [kSecOIDX509V1ValidityNotAfter] as CFArray, nil) as NSDictionary?,
              let entry = values[kSecOIDX509V1ValidityNotAfter] as? NSDictionary,
              let expiration = entry[kSecPropertyKeyValue] as? TimeInterval else {
            throw MobileTransportError.storage
        }
        return expiration <= Date().timeIntervalSinceReferenceDate + 24 * 60 * 60
    }

    func connectionIdentity() throws -> sec_identity_t {
        guard let certificate = SecCertificateCreateWithData(nil, self.certificate as CFData),
              let key = SecKeyCreateWithData(privateKey as CFData, [
                  kSecAttrKeyType: kSecAttrKeyTypeRSA,
                  kSecAttrKeyClass: kSecAttrKeyClassPrivate,
              ] as CFDictionary, nil),
              let identity = SecIdentityCreate(nil, certificate, key),
              let protocolIdentity = sec_identity_create(identity) else {
            throw MobileTransportError.storage
        }
        return protocolIdentity
    }

    static func existing(in store: MobileCredentialStore) throws -> Self? {
        try store.read(Self.self, from: filename)
    }

    static func loadOrCreate(in store: MobileCredentialStore) throws -> Self {
        if let state = try existing(in: store), try !state.needsRenewal() {
            return state
        }
        let state = try create()
        _ = try state.connectionIdentity()
        try state.save(in: store)
        return state
    }

    func save(in store: MobileCredentialStore) throws {
        try store.write(self, to: Self.filename)
    }

    private static func create() throws -> Self {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: directory) }
            let config = """
                [req]
                distinguished_name=dn
                prompt=no
                x509_extensions=ext
                [dn]
                CN=\(MobileWire.serverName)
                [ext]
                basicConstraints=critical,CA:FALSE
                keyUsage=critical,digitalSignature,keyEncipherment
                extendedKeyUsage=serverAuth
                subjectAltName=DNS:\(MobileWire.serverName)
                """
            try config.write(to: directory.appendingPathComponent("request.cnf"), atomically: true, encoding: .utf8)
            try openssl([
                "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes", "-keyout", "key.pem",
                "-config", "request.cnf", "-days", "365", "-outform", "der", "-out", "cert.der",
            ], in: directory)
            try openssl(["rsa", "-in", "key.pem", "-outform", "der", "-out", "key.der"], in: directory)
            return try Self(
                certificate: Data(contentsOf: directory.appendingPathComponent("cert.der")),
                privateKey: Data(contentsOf: directory.appendingPathComponent("key.der")),
                devices: []
            )
        } catch {
            throw MobileTransportError.storage
        }
    }

    private static func openssl(_ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.currentDirectoryURL = directory
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw MobileTransportError.storage }
    }
}
#endif
