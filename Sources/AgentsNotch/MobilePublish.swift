import Darwin
import Foundation
import NotchCore
import SystemConfiguration

/// No sockets or hooks are needed to export the current Mac through Xcode.
enum MobilePublish {
    /// What was visible when the user opened the destination picker. Invalidate
    /// the choice if either the computer list or the visibility rules change.
    struct OneTimeScope: Identifiable, Sendable {
        let id = UUID()
        let revision: UUID
        let filter: ListFilter

        func permits(session: UUID?, revision: UUID, filter: ListFilter, privateScreen: Bool,
                     listening: Bool, finding: Bool) -> Bool {
            session == id && revision == self.revision && !privateScreen && !listening && !finding
                && self.filter.claude == filter.claude && self.filter.codex == filter.codex
                && self.filter.glm == filter.glm
                && self.filter.hiddenProjects.elementsEqual(filter.hiddenProjects, by: { $0.utf8.elementsEqual($1.utf8) })
        }
    }

    static func orca() -> MobileOrca? {
        let paths = ["/Applications/Orca.app/Contents/Resources/bin/orca", "/usr/local/bin/orca", "/opt/homebrew/bin/orca"]
        return paths.first(where: FileManager.default.isExecutableFile(atPath:)).map {
            MobileOrca(executableURL: URL(fileURLWithPath: $0), timeout: 3)
        }
    }

    static var computer: String {
        (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    }

    @MainActor static var identity: String {
        let key = "mobileCollectorID"
        if let id = UserDefaults.standard.string(forKey: key), UUID(uuidString: id) != nil { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    static func scope(_ source: MobileSnapshot, to collector: String) -> MobileSnapshot {
        var scoped = source
        for i in scoped.hosts.indices {
            scoped.hosts[i].id = MobileID.make("collector", collector, source.hosts[i].id)
        }
        return scoped
    }

    static func save(_ snapshot: MobileSnapshot, to url: URL) throws {
        let bytes = try snapshot.encoded()
        guard url.isFileURL, !url.hasDirectoryPath else { throw MobileTransportError.storage }
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw MobileTransportError.storage }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try file.write(contentsOf: bytes)
            try file.synchronize()
            try file.close()
        } catch {
            try? file.close()
            _ = unlink(url.path)
            throw error
        }
    }

    @MainActor static func exportLocal(to file: URL, filter: ListFilter) async throws {
        let stamp = Date()
        let collectorID = identity
        let people = await Task.detached(priority: .userInitiated) {
            LogScanner().poll(now: stamp, finishedRetention: 86_400)
        }.value
        guard let people else { throw MobileTransportError.unavailable }
        let local = try await MobileCollection(orca: orca()).collect(
            agents: people, localName: computer, filter: filter, selected: [],
            now: stamp.timeIntervalSince1970, redacted: false)
        try save(scope(local, to: collectorID), to: file)
    }

    static func isSupported(_ address: String) -> Bool {
        MobileEndpoint.isPrivateIPv4(address) && address != "127.0.0.1"
    }

    struct Interface: Hashable {
        let name: String
        let address: String
    }

    static func interfaces() -> [Interface] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return [] }
        defer { freeifaddrs(head) }
        var result: [Interface] = []
        var seen = Set<String>()
        for ptr in sequence(first: head, next: { $0.pointee.ifa_next }) {
            let item = ptr.pointee
            guard item.ifa_flags & UInt32(IFF_UP) != 0, let addr = item.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer, socklen_t(buffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let address = String(cString: buffer)
            if isSupported(address), seen.insert(address).inserted {
                result.append(Interface(name: String(cString: item.ifa_name), address: address))
            }
        }
        return result.sorted { $0.name < $1.name }
    }
}
