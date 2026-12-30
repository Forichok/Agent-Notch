import Foundation

/// A visit records only state, timestamp and a fingerprint of the title.
/// Widget refreshes never call this code.
actor Visits {
    private struct Book: Codable {
        let identity: UUID
        var entries: [String: Impression] = [:]
    }

    private let vault: any PocketVault
    init(vault: any PocketVault = SharedKeychain(account: "visits")) { self.vault = vault }

    static func key(for item: AgentRow, in feed: Feed) -> String? {
        guard !feed.redacted, !item.agent.temporary, item.health != .offline, !feed.offline else { return nil }
        return feed.id.uuidString + item.id.key
    }

    func open(_ item: AgentRow, in feed: Feed, at date: Date = .now) throws -> Impression? {
        guard Self.key(for: item, in: feed) != nil else { return nil }
        let key = item.id.key
        for _ in 0..<4 {
            let record = try vault.read()
            var book = record.flatMap { try? PropertyListDecoder().decode(Book.self, from: $0.data) }
                ?? Book(identity: feed.id)
            if book.identity != feed.id { book = Book(identity: feed.id) }
            let previous = book.entries[key]
            book.entries[key] = Impression(item.agent, at: date.timeIntervalSince1970)
            if book.entries.count > 256 {
                for (id, _) in book.entries.sorted(by: { $0.value.at < $1.value.at }).prefix(32) {
                    book.entries[id] = nil
                }
            }
            if try vault.write(PropertyListEncoder().encode(book), replacing: record?.stamp) { return previous }
        }
        throw MobileTransportError.storage
    }

    func clear() throws {
        for _ in 0..<4 {
            guard let item = try vault.read() else { return }
            if try vault.write(PropertyListEncoder().encode(Book(identity: UUID())), replacing: item.stamp) { return }
        }
        throw MobileTransportError.storage
    }
}
