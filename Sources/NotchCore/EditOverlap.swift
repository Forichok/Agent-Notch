import Foundation

/// Shared paths in pending requests or the most recent confirmed edit.
public struct EditOverlap: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case request(Int)
        case edit(Double)
    }

    public let agentID: Agent.ID
    public let file: String
    public let source: Source

    /// A snapshot of path metadata only. File contents never leave the request preview.
    public struct Targets: Equatable, Sendable {
        fileprivate var byTicket: [Int: [String]] = [:]

        public init(pending: [PendingAsk] = [], agents: [Agent] = []) {
            let folders = Dictionary(agents.compactMap { agent in agent.cwd.map { (agent.id, $0) } },
                                     uniquingKeysWith: { first, _ in first })
            for ask in pending where ask.delivery == .waiting && ask.event.proposedChange != nil {
                let event = ask.event
                let paths = event.editTargets
                // Keep the original components. In "link/../file" even the parent depends on
                // where the link points at the instant we check it, including on the final click.
                let resolved = paths.compactMap { path -> String? in
                    guard !path.isEmpty else { return nil }
                    if path.hasPrefix("/") { return path }
                    guard let cwd = event.cwd ?? folders[event.agentKey], cwd.hasPrefix("/"),
                          !cwd.utf8.contains(0) else { return nil }
                    return cwd + (cwd.hasSuffix("/") ? "" : "/") + path
                }
                // A missing working directory or a malformed patch leaves a possible overlap unresolved.
                byTicket[ask.ticket] = resolved.count == paths.count ? resolved : []
            }
        }

        public var needsLookup: Bool { byTicket.count > 1 && Set(byTicket.values.flatMap { $0 }).count > 1 }

        /// Resolve off the UI thread. A stat follows symlinks and recognises hard links and case aliases.
        public func lookup() -> Identities {
            var files = Identities()
            guard needsLookup else { return files }
            for path in Set(byTicket.values.flatMap { $0 }) {
                if Task.isCancelled { break }
                files.entries[path] = FileKey(path)
            }
            return files
        }
    }

    public struct Identities: Equatable, Sendable {
        fileprivate var entries: [String: FileKey] = [:]
        public init() {}
    }

    fileprivate struct FileKey: Hashable, Sendable {
        let volume: dev_t
        let inode: ino_t
        let suffix: [String]

        init?(_ path: String) {
            var info = stat()
            var parent = path
            var missing: [String] = []
            while stat(parent, &info) != 0 {
                guard errno == ENOENT, parent != "/", parent.hasPrefix("/") else { return nil }
                // A dangling link can point outside the nearest existing directory.
                guard lstat(parent, &info) != 0, errno == ENOENT else { return nil }
                missing.append((parent as NSString).lastPathComponent)
                parent = (parent as NSString).deletingLastPathComponent
            }
            volume = info.st_dev
            inode = info.st_ino
            // Only simplify the missing suffix, after the OS has resolved all existing links.
            var names: [String] = []
            for part in missing.reversed() where part != "." && !part.isEmpty {
                if part == ".." {
                    guard names.popLast() != nil else { return nil }
                } else { names.append(part) }
            }
            suffix = names.isEmpty || pathconf(parent, _PC_CASE_SENSITIVE) == 1
                ? names : names.map { $0.folding(options: [.caseInsensitive], locale: nil) }
        }
    }

    public static func find(for ask: PendingAsk, pending: [PendingAsk], agents: [Agent],
                            writes: [Agent.ID: [String: Double]], now: Double) -> Self? {
        matches(for: ask, pending: pending, agents: agents, writes: writes, now: now).first
    }

    public static func matches(for ask: PendingAsk, pending: [PendingAsk], agents: [Agent],
                               writes: [Agent.ID: [String: Double]], now: Double) -> [Self] {
        let targets = Targets(pending: pending, agents: agents)
        return review(for: ask, pending: pending, agents: agents, writes: writes, now: now,
                      targets: targets, identities: targets.lookup()) ?? []
    }

    /// nil means a possible collision could not be ruled out. Keep approval in the original window.
    public static func review(for ask: PendingAsk, pending: [PendingAsk], agents: [Agent],
                              writes: [Agent.ID: [String: Double]], now: Double,
                              targets: Targets, identities: Identities) -> [Self]? {
        let visible = Dictionary(agents.filter { !$0.interrupted }.map { ($0.id, $0.vendor) },
                                 uniquingKeysWith: { first, _ in first })
        func active(_ request: PendingAsk) -> Bool {
            request.delivery == .waiting && request.event.proposedChange != nil &&
                (0..<Double(HookInstaller.wait)).contains(now - request.at) &&
                visible[request.event.agentKey] == request.event.vendor
        }
        guard pending.contains(ask), active(ask), let paths = targets.byTicket[ask.ticket] else { return nil }
        let owner = ask.event.agentKey
        let matching = Set(paths)
        let keys = Set(paths.compactMap { identities.entries[$0] })
        var proposals: [Self] = []
        for other in pending where other.event.agentKey != owner && active(other) {
            guard !paths.isEmpty, let peers = targets.byTicket[other.ticket], !peers.isEmpty else { return nil }
            let file = peers.first(where: matching.contains) ?? peers.lazy.compactMap { path -> String? in
                guard let key = identities.entries[path], keys.contains(key) else { return nil }
                return paths.first { identities.entries[$0] == key }
            }.first
            if let file {
                proposals.append(Self(agentID: other.event.agentKey, file: file, source: .request(other.ticket)))
            } else if (paths + peers).contains(where: { identities.entries[$0] == nil }) {
                return nil
            }
        }
        if !proposals.isEmpty { return proposals }
        var latest: (id: Agent.ID, file: String, at: Double)?
        for (id, changes) in writes where id != owner && visible[id] != nil {
            for path in paths {
                guard let file = WorkReading.absolutePath(path, cwd: nil), let stamp = changes[file],
                      (0...600).contains(now - stamp) else { continue }
                if let latest, (stamp, id, file) <= (latest.at, latest.id, latest.file) { continue }
                latest = (id, file, stamp)
            }
        }
        guard let latest else { return [] }
        return [Self(agentID: latest.id, file: latest.file, source: .edit(latest.at))]
    }
}
