import AppIntents

struct Computer: AppEntity {
    let id: String
    let name: String
    // Host identifiers are always 32 hexadecimal characters.
    static var all: Self { Self(id: "all", name: tr("All computers", "Все машины")) }
    var machine: String? { id == Self.all.id ? nil : id }

    static func choices(in snapshot: MobileSnapshot?) -> [Self] {
        guard let snapshot, !snapshot.redacted else { return [.all] }
        return [.all] + snapshot.hosts.filter(\.selectable).map { Self(id: $0.id, name: $0.label) }
    }

    static func resolve(_ ids: [String], among options: [Self]) -> [Self] {
        // A removed computer must stay scoped to its original ID, even across a reboot.
        ids.map { id in
            options.first { $0.id == id } ?? Self(id: id, name: tr("Unavailable", "Недоступен"))
        }
    }

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Computer")
    }
    static let defaultQuery = ComputerQuery()
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct ComputerQuery: EntityQuery {
    func defaultResult() async -> Computer? { .all }

    func entities(for identifiers: [String]) async throws -> [Computer] {
        Computer.resolve(identifiers, among: try await suggestedEntities())
    }

    func suggestedEntities() async throws -> [Computer] {
        Computer.choices(in: try await Pocket.shared.load().snapshot)
    }
}
