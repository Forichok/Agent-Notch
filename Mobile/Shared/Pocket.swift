import Foundation

struct SafeRecord: Sendable {
    let stamp: Data
    let data: Data
}

protocol PocketVault: Sendable {
    func read() throws -> SafeRecord?
    /// Atomically replace just the generation we observed, or insert if absent.
    func write(_ data: Data, replacing stamp: Data?) throws -> Bool
}

enum PocketMode: String, Codable, Sendable {
    case empty, paired, saved, revoked, demo
}

struct Feed: Equatable, Sendable {
    var id: UUID
    var mode: PocketMode
    var snapshot: MobileSnapshot?
    var offline: Bool
    var paired: Bool { mode == .paired }
    var redacted: Bool { snapshot?.redacted ?? false }

    static let empty = Feed(id: UUID(), mode: .empty, snapshot: nil, offline: false)
}

/// The app and extension run in separate processes. The credential, details and
/// privacy state change as a unit, including when a pairing is revoked in flight.
actor Pocket {
    private struct Storage: Codable {
        var id = UUID()
        var mode: PocketMode
        var credential: MobileCredential?
        var compressed: Data?
        var offline = false

        mutating func set(_ snapshot: MobileSnapshot) throws {
            compressed = try (snapshot.encoded() as NSData).compressed(using: .lzfse) as Data
            offline = false
        }

        func feed() throws -> Feed {
            let frame = try compressed.map { bytes in
                try MobileSnapshot.decode((bytes as NSData).decompressed(using: .lzfse) as Data)
            }
            return Feed(id: id, mode: mode, snapshot: frame, offline: offline)
        }
    }

    private let vault: any PocketVault
    init(vault: any PocketVault) { self.vault = vault }

    func load() throws -> Feed {
        guard let item = try vault.read() else { return .empty }
        return try storage(item).feed()
    }

    private func storage(_ item: SafeRecord) throws -> Storage {
        try PropertyListDecoder().decode(Storage.self, from: item.data)
    }

    private func store(_ next: Storage, matching stamp: Data?) throws -> Bool {
        let bytes = try PropertyListEncoder().encode(next)
        return try vault.write(bytes, replacing: stamp)
    }

    private func replace(_ next: Storage) throws -> Feed {
        for _ in 0..<4 {
            if try store(next, matching: vault.read()?.stamp) { return try next.feed() }
        }
        throw MobileTransportError.storage
    }

    func install(_ snapshot: MobileSnapshot, demo: Bool = false) throws -> Feed {
        var value = Storage(mode: demo ? .demo : .saved)
        let current = try vault.read()
        if let current {
            let prior = try storage(current).feed()
            guard !prior.paired else { throw MobileTransportError.storage }
            if prior.mode == value.mode, prior.redacted == snapshot.redacted {
                if !demo, let previous = prior.snapshot, previous.generatedAt > snapshot.generatedAt {
                    throw MobileSnapshot.Failure.invalid
                }
                value.id = prior.id
            }
        }
        try value.set(snapshot)
        guard try store(value, matching: current?.stamp) else { throw MobileTransportError.storage }
        return try value.feed()
    }

    func connect(_ credential: MobileCredential) throws -> Feed {
        try replace(Storage(mode: .paired, credential: credential))
    }

    func disconnect() throws -> Feed { try replace(Storage(mode: .empty)) }

    func refresh(using fetch: @Sendable (MobileCredential) async throws -> Data = { try await MobileTransport.fetch($0) }) async throws -> Feed {
        guard let item = try vault.read() else { return .empty }
        let base = try storage(item)
        guard base.mode == .paired, let key = base.credential else { return try base.feed() }

        let frame: MobileSnapshot
        do {
            frame = try MobileSnapshot.decode(await fetch(key))
        } catch MobileTransportError.revoked {
            // A confirmed denial beats any successful concurrent fetch of this same key.
            for _ in 0..<4 {
                guard let current = try vault.read(), try storage(current).credential == key else { break }
                if try store(Storage(mode: .revoked), matching: current.stamp) { break }
            }
            return try load()
        } catch {
            try Task.checkCancellation()
            var down = base
            down.offline = true
            if !base.offline, try store(down, matching: item.stamp) { return try down.feed() }
            return try load()
        }

        try Task.checkCancellation()
        var previous = base
        var stamp = item.stamp
        for _ in 0..<4 {
            let old = try previous.feed()
            if let current = old.snapshot {
                if current.generatedAt > frame.generatedAt { return try load() }
                if current.generatedAt == frame.generatedAt && current.redacted && !frame.redacted { return try load() }
            }
            var next = previous
            if old.redacted != frame.redacted { next.id = UUID() }
            try next.set(frame)
            if try store(next, matching: stamp) { return try next.feed() }
            guard let current = try vault.read() else { break }
            previous = try storage(current)
            guard previous.credential == key, previous.id == base.id else { break }
            stamp = current.stamp
        }
        return try load()
    }
}
