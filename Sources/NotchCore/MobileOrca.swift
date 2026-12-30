import Foundation
import Darwin

public struct MobileOrca: Sendable {
    public enum ReadError: Error, Equatable, Sendable {
        case unavailable, timedOut, outputTooLarge, invalidResponse
    }

    public struct PairedEnvironment: Equatable, Sendable {
        public let id: String
        public let name: String
        public let selector: String

        fileprivate init(id: String, name: String, selector: String) {
            self.id = id
            self.name = name
            self.selector = selector
        }
    }

    public enum Environment: Sendable {
        case local
        case paired(PairedEnvironment)

        fileprivate var cliID: String {
            switch self {
            case .local: "local"
            case .paired(let entry): entry.id
            }
        }
    }

    private let executableURL: URL
    private let timeout: TimeInterval
    private let maxOutputBytes: Int

    public init(executableURL: URL, timeout: TimeInterval = 2, maxOutputBytes: Int = 1_048_576) {
        self.executableURL = executableURL
        self.timeout = timeout.isFinite ? min(max(timeout, 0.01), 10) : 2
        self.maxOutputBytes = min(max(maxOutputBytes, 1), 4_194_304)
    }

    func limitingTimeout(to remaining: TimeInterval) -> Self {
        Self(executableURL: executableURL, timeout: min(timeout, remaining), maxOutputBytes: maxOutputBytes)
    }

    public static func pairedHostID(environmentID: String, hostID: String? = nil) -> String {
        if let hostID { return MobileID.make("host", "orca", "paired", environmentID, hostID) }
        return MobileID.make("host", "orca", "paired", environmentID)
    }

    public func listEnvironments() async throws -> [PairedEnvironment] {
        let response: SavedHosts = try await request(["host", "list", "--json"])
        var seen: Set<String> = []
        let saved: [PairedEnvironment] = response.hosts.compactMap { row in
            guard row.kind == "environment", let id = Self.identifier(row.id), id.lowercased() != "local",
                  let selector = Self.identifier(row.selector),
                  !["local", "env:local", "environment:local"].contains(selector.lowercased()),
                  !selector.lowercased().hasPrefix("ssh:"), !selector.lowercased().hasPrefix("wsl:"),
                  seen.insert(id).inserted else { return nil }
            return PairedEnvironment(id: id, name: MobileSources.label(row.name, fallback: "Paired computer"), selector: selector)
        }
        let labels = MobileID.computerLabels(saved.map { ($0.id, $0.name) })
        return zip(saved, labels).map { item, label in
            PairedEnvironment(id: item.id, name: label, selector: item.selector)
        }
    }

    public func snapshot(environment: Environment, localName: String, filter: ListFilter, now: TimeInterval) async throws -> [MobileHost] {
        let response: AgentList = try await request(["agent", "list", "--environment", environment.cliID, "--json"])
        return Self.hosts(from: response, environment: environment, localName: localName, filter: filter, now: now)
    }

    private static func hosts(from result: AgentList, environment: Environment, localName: String,
                              filter: ListFilter, now: TimeInterval) -> [MobileHost] {
        var reported: [Data: String] = [:]
        var order: [Data] = []
        for id in result.hostScope.hostIds {
            guard let id = opaque(id) else { continue }
            let key = Data(id.utf8)
            if reported.updateValue(id, forKey: key) == nil { order.append(key) }
        }
        let name: String
        let isLocal: Bool
        let fallbackID: String
        switch environment {
        case .local:
            isLocal = true
            name = MobileSources.label(localName, fallback: "This Mac")
            fallbackID = MobileSources.localHostID
        case .paired(let entry):
            isLocal = false
            name = entry.name
            fallbackID = pairedHostID(environmentID: entry.id)
        }

        let omitted = Set((result.hostScope.omittedHostIds + result.hostScope.omittedHostSelectors.map(\.hostId)).map { Data($0.utf8) })
        let selected = Data(environment.cliID.utf8)
        let selectedWasOmitted = omitted.contains(selected)
        guard !order.isEmpty, !isLocal || order.count == 1 else {
            return [MobileHost(id: fallbackID, name: name, checkedAt: now, health: .partial, agents: [],
                               omitted: max(result.agents.count, 1))]
        }

        let visibility = Visibility(filter, isLocal: isLocal)
        var rowsByHost: [Data: [MobileAgent]] = [:]
        var unidentifiedByHost: [Data: Int] = [:]
        var missingHosts = 0
        for row in result.agents {
            guard let host = opaque(row.hostId), reported[Data(host.utf8)] != nil else {
                missingHosts += 1
                continue
            }
            let key = Data(host.utf8)
            switch row.mobile(host: host, environment: environment.cliID, visibility: visibility, now: now) {
            case .agent(let value):
                rowsByHost[key, default: []].append(value)
            case .unidentified:
                unidentifiedByHost[key, default: 0] += 1
            case .excluded:
                break
            }
        }
        return order.compactMap { key in
            guard let hostID = reported[key] else { return nil }
            let missing = missingHosts + unidentifiedByHost[key, default: 0] + ((omitted.contains(key) || selectedWasOmitted) ? 1 : 0)
            let health: MobileHealth = result.truncated || missing > 0 ? .partial : .online
            let id = isLocal ? fallbackID : pairedHostID(environmentID: environment.cliID, hostID: hostID)
            return MobileHost(id: id, name: name, checkedAt: now, health: health,
                              agents: uniqueRows(rowsByHost[key, default: []]), omitted: missing)
        }
    }

    private static func uniqueRows(_ rows: [MobileAgent]) -> [MobileAgent] {
        var positions: [String: Int] = [:]
        var result: [MobileAgent] = []
        for row in rows {
            guard let index = positions[row.id] else {
                positions[row.id] = result.count
                result.append(row)
                continue
            }
            let time = row.updatedAt ?? 0
            let old = result[index].updatedAt ?? 0
            if time > old {
                result[index] = row
            } else if time == old, row.state != result[index].state {
                result[index].state = .unknown
                result[index].action = .unknown
                result[index].waitingSince = nil
            }
        }
        return result
    }

    private static func identifier(_ value: String?) -> String? {
        guard let value, (1...128).contains(value.utf8.count),
              let first = value.utf8.first, first != 45,
              value.utf8.allSatisfy({
                  switch $0 {
                  case 48...57, 65...90, 97...122, 45, 46, 58, 95: true
                  default: false
                  }
              }) else { return nil }
        return value
    }

    private static func opaque(_ value: String?) -> String? {
        guard let value, (1...256).contains(value.utf8.count),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return value
    }

    private static let sessionCharacters = CharacterSet.alphanumerics.union(.nonBaseCharacters)
        .union(CharacterSet(charactersIn: "._:-"))

    private static func copyableSessionID(_ value: String?) -> String? {
        guard let value = opaque(value),
              value.unicodeScalars.allSatisfy(sessionCharacters.contains),
              value.unicodeScalars.contains(where: {
                  CharacterSet.alphanumerics.contains($0) && !CharacterSet.nonBaseCharacters.contains($0)
              }) else { return nil }
        return value
    }

    private struct ProjectPath {
        let raw: String
        let isWindows: Bool
        let root: String
        let components: [String]
        let name: String?

        init?(_ value: String?) {
            guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
                  !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            let windowsSlashes = raw.replacingOccurrences(of: "\\", with: "/")
            let drive = windowsSlashes.utf8.prefix(3)
            let driveLetter = drive.first.map { (65...90).contains($0) || (97...122).contains($0) } ?? false
            let hasDrive = driveLetter && drive.dropFirst().elementsEqual([58, 47])
            let unc = windowsSlashes.hasPrefix("//")
            let input = hasDrive || unc ? windowsSlashes : raw
            let parts = input.split(separator: "/")
            let remainder: ArraySlice<Substring>
            let root: String
            if hasDrive {
                root = String(input.prefix(2)).lowercased()
                remainder = parts.dropFirst()
            } else if unc {
                guard parts.count >= 2 else { return nil }
                root = "//" + parts.prefix(2).joined(separator: "/").lowercased()
                remainder = parts.dropFirst(2)
            } else if raw.hasPrefix("/") {
                root = "/"
                remainder = parts[...]
            } else if let home = parts.first, home.hasPrefix("~") {
                root = String(home)
                remainder = parts.dropFirst()
            } else {
                return nil
            }

            var clean: [String] = []
            for part in remainder where part != "." {
                if part == ".." {
                    if !clean.isEmpty { clean.removeLast() }
                } else {
                    clean.append(String(part))
                }
            }
            self.raw = raw
            self.isWindows = hasDrive || unc
            self.root = root
            self.components = isWindows ? clean.map { $0.lowercased() } : clean
            self.name = clean.last ?? (unc ? parts.dropFirst().first.map(String.init) : nil)
        }

        func contains(_ other: ProjectPath) -> Bool {
            isWindows == other.isWindows && root == other.root && other.components.starts(with: components)
        }
    }

    private struct Visibility {
        let filter: ListFilter
        let hiddenNames: Set<String>
        let hiddenPaths: [ProjectPath]
        let localPathFilter: ListFilter?
        let localNames: ProjectNames?

        init(_ filter: ListFilter, isLocal: Bool) {
            self.filter = filter
            var names: Set<String> = []
            var paths: [ProjectPath] = []
            for item in filter.hiddenProjects {
                let raw = item.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty else { continue }
                if let path = ProjectPath(raw) {
                    paths.append(path)
                } else {
                    names.insert(raw)
                }
            }
            hiddenNames = names
            hiddenPaths = paths
            localPathFilter = isLocal ? ListFilter(hiddenProjects: paths.filter { !$0.isWindows }.map(\.raw)) : nil
            localNames = isLocal && !names.isEmpty ? ProjectNames() : nil
        }

        func includes(vendor: Vendor?, repo: String?, repoPath: ProjectPath?, workspace: String?) -> Bool {
            guard let vendor = vendor ?? Vendor.allCases.first(where: filter.shows), filter.shows(vendor) else { return false }
            guard !hiddenNames.isEmpty || !hiddenPaths.isEmpty else { return true }

            let repoName = repoPath?.name ?? repo?.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init)
            let folder = ProjectPath(workspace)
            let paths = [repoPath, folder].compactMap { $0 }
            let names = [repo, repoName, folder?.name, repoName == nil ? workspace : nil].compactMap { $0 }
            guard !names.contains(where: hiddenNames.contains) else { return false }
            for path in paths where path.isWindows {
                if let name = path.name, hiddenNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                    return false
                }
            }
            for hidden in hiddenPaths {
                if paths.contains(where: hidden.contains) { return false }
                if repoPath == nil, let repoName, let hiddenName = hidden.name {
                    let ambiguousMatch = hidden.isWindows ? repoName.lowercased() == hiddenName.lowercased() : repoName == hiddenName
                    if ambiguousMatch { return false }
                }
            }

            for path in paths where !path.isWindows {
                if let localNames, hiddenNames.contains(localNames.name(for: PathCache.path(path.raw))) { return false }
                if let localPathFilter, !localPathFilter.includes(vendor: vendor, project: "", cwd: path.raw) { return false }
            }
            return !hiddenNames.contains(MobileSources.projectLabel(repoPath?.name ?? repo))
        }
    }

    private struct Reply<Result: Decodable>: Decodable {
        let ok: Bool
        let result: Result?
    }

    private struct SavedHosts: Decodable {
        let hosts: [SavedHost]
    }

    private struct SavedHost: Decodable {
        var kind: String?
        var id: String?
        var name: String?
        var selector: String?

        private enum CodingKeys: String, CodingKey { case kind, id, name, selector }

        init(from decoder: Decoder) throws {
            let fields = try? decoder.container(keyedBy: CodingKeys.self)
            kind = try? fields?.decode(String.self, forKey: .kind)
            id = try? fields?.decode(String.self, forKey: .id)
            name = try? fields?.decode(String.self, forKey: .name)
            selector = try? fields?.decode(String.self, forKey: .selector)
        }
    }

    private struct AgentList: Decodable {
        let agents: [Row]
        let truncated: Bool
        let hostScope: OrcaSnapshot.HostScope
    }

    private enum ProjectedRow {
        case agent(MobileAgent)
        case unidentified
        case excluded
    }

    private struct Row: Decodable {
        let hostId: String?
        let orcaSessionId: String?
        let paneKey: String?
        let agent: String?
        let title: String?
        let kind: String?
        let repo: String?
        let workspace: String?
        let state: String?
        let mainAgentState: String?
        let workingMode: String?
        let updatedAt: Int64?

        private enum CodingKeys: String, CodingKey {
            case hostId, orcaSessionId, paneKey, agent, title, kind, repo, workspace, state, mainAgentState, workingMode, updatedAt
        }

        init(from decoder: Decoder) throws {
            let fields = try? decoder.container(keyedBy: CodingKeys.self)
            func text(_ key: CodingKeys) -> String? { try? fields?.decode(String.self, forKey: key) }
            hostId = text(.hostId)
            orcaSessionId = text(.orcaSessionId)
            paneKey = text(.paneKey)
            agent = text(.agent)
            title = text(.title)
            kind = text(.kind)
            repo = text(.repo)
            workspace = text(.workspace)
            state = text(.state)
            mainAgentState = text(.mainAgentState)
            workingMode = text(.workingMode)
            updatedAt = try? fields?.decode(Int64.self, forKey: .updatedAt)
        }

        func mobile(host: String, environment: String, visibility: Visibility, now: TimeInterval) -> ProjectedRow {
            let vendor = agent.flatMap { Vendor(rawValue: $0.lowercased()) }
            let provider = vendor?.rawValue ?? "orca"
            let repo = repo?.trimmingCharacters(in: .whitespacesAndNewlines)
            let repoPath = ProjectPath(repo)
            guard visibility.includes(vendor: vendor, repo: repo, repoPath: repoPath, workspace: workspace) else { return .excluded }
            let project = MobileSources.projectLabel(repoPath?.name ?? repo)
            let state = state.flatMap { MobileState(rawValue: $0.lowercased()) }
                ?? mainAgentState.flatMap { MobileState(rawValue: $0.lowercased()) } ?? .unknown
            let action = MobileSources.action(state, tool: workingMode)
            let safeKind = switch kind?.lowercased() {
            case "chat": "chat"
            case "terminal": "terminal"
            default: "unknown"
            }
            let task = MobileSources.label(safeKind == "chat" ? title : nil, fallback: vendor?.title ?? "Orca")
            let timestamp = updatedAt.flatMap { MobileSources.validTimestamp(Double($0) / 1_000) }

            let sessionID = MobileOrca.copyableSessionID(orcaSessionId)
            let id: String
            if let sessionID {
                id = MobileID.make("row", "orca", environment, host, "session", sessionID)
            } else {
                let active = state == .working || state.needsAttention
                guard let updatedAt, let timestamp, timestamp <= now + 30 else { return active ? .unidentified : .excluded }
                guard active || timestamp > now - 300 else { return .excluded }
                guard let paneKey = MobileOrca.opaque(paneKey) else { return .unidentified }
                id = MobileID.make("row", "orca", environment, host, "temporary", paneKey, String(updatedAt),
                                   provider, project, task, safeKind, state.rawValue, action.rawValue)
            }
            return .agent(MobileAgent(
                id: id, source: .orca, provider: provider, state: state, project: project, task: task, action: action,
                updatedAt: timestamp, waitingSince: state == .waiting || state == .blocked ? timestamp : nil,
                orcaID: sessionID, temporary: sessionID == nil
            ))
        }
    }

    private func request<Result: Decodable & Sendable>(_ arguments: [String]) async throws -> Result {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    let bytes = try capture(arguments)
                    guard let reply = try? JSONDecoder().decode(Reply<Result>.self, from: bytes), reply.ok,
                          let result = reply.result else { throw ReadError.invalidResponse }
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func capture(_ arguments: [String]) throws -> Data {
        guard executableURL.isFileURL, executableURL.path.hasPrefix("/") else { throw ReadError.unavailable }
        let process = Process()
        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        let writer = pipe.fileHandleForWriting
        defer { try? reader.close(); try? writer.close() }

        process.executableURL = executableURL
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("ORCA_") }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        let fd = reader.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { throw ReadError.unavailable }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        do {
            try process.run()
        } catch {
            throw ReadError.unavailable
        }
        try? writer.close()
        defer {
            if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
        }

        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: min(16_384, maxOutputBytes + 1))
        var eof = false
        while ProcessInfo.processInfo.systemUptime < deadline {
            if eof {
                if !process.isRunning {
                    guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw ReadError.unavailable }
                    return bytes
                }
                _ = poll(nil, 0, 10)
                continue
            }
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            switch count {
            case 0:
                eof = true
            case let count where count > 0:
                guard count <= maxOutputBytes - bytes.count else { throw ReadError.outputTooLarge }
                bytes.append(contentsOf: buffer.prefix(count))
            default:
                guard errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR else { throw ReadError.unavailable }
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                _ = poll(&descriptor, 1, 10)
            }
        }
        throw ReadError.timedOut
    }
}
