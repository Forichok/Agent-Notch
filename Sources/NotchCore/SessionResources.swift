import Darwin
import Foundation

public enum SessionResources {
    public enum Scope: Equatable, Sendable {
        case sessionProcess
        case sharedCodexProcess
    }

    public struct Measurement: Equatable, Sendable {
        public let scope: Scope
        public let residentBytes: UInt64
        /// A fully occupied logical CPU is 100%. A multithreaded process can exceed it.
        public let cpuPercent: Double
    }

    /// Opaque across modules. A recycled PID must not inherit the previous process's history.
    public struct ProcessKey: Hashable, Sendable {
        fileprivate let pid: Int32
        fileprivate let start: ProcessStart

        public func hash(into hasher: inout Hasher) {
            hasher.combine(pid)
            hasher.combine(start.seconds)
            hasher.combine(start.microseconds)
        }
    }

    public struct Reading: Sendable, Equatable {
        public let measurement: Measurement
        public let process: ProcessKey
    }

    public static func example(scope: Scope, cpuPercent: Double, residentBytes: UInt64, processNumber: Int) -> Reading {
        let start = ProcessStart(seconds: UInt64(truncatingIfNeeded: processNumber), microseconds: 0)
        return Reading(measurement: Measurement(scope: scope, residentBytes: residentBytes, cpuPercent: cpuPercent),
                       process: ProcessKey(pid: 0, start: start))
    }

    public static func sample(for agent: Agent, home: URL = FileManager.default.homeDirectoryForCurrentUser) async
        -> Measurement? {
        await sample(for: [agent], home: home)[agent.id]?.measurement
    }

    public static func sample(for agents: [Agent], home: URL = FileManager.default.homeDirectoryForCurrentUser) async
        -> [Agent.ID: Reading] {
        await sample(for: agents, home: home, expectedName: nil)
    }

    static func sample(for agent: Agent, home: URL, expectedName: String) async -> Measurement? {
        await sample(for: [agent], home: home, expectedName: expectedName)[agent.id]?.measurement
    }

    /// Check ownership at both ends of a single interval, even when one app server holds many rollouts.
    static func sample(for agents: [Agent], home: URL, expectedName: String?) async -> [Agent.ID: Reading] {
        let before = snapshot(agents, home: home, expectedName: expectedName)
        guard !Task.isCancelled, !before.targets.isEmpty else { return [:] }
        do {
            try await Task.sleep(for: .seconds(1))
        } catch { return [:] }
        let after = snapshot(agents, home: home, expectedName: expectedName)
        var readings = [ProcessKey: Reading]()
        var result = [Agent.ID: Reading]()
        for (id, target) in before.targets where after.targets[id] == target {
            let key = target.process
            if readings[key] == nil, let first = before.samples[key], let last = after.samples[key],
               let measurement = last.measurement(since: first, scope: target.scope) {
                readings[key] = Reading(measurement: measurement, process: key)
            }
            result[id] = readings[key]
        }
        return Task.isCancelled ? [:] : result
    }

    struct Target: Equatable, Sendable {
        let scope: Scope
        fileprivate let process: ProcessKey
        fileprivate let file: FileIdentity
        fileprivate let statusStartedAt: UInt64?
    }

    static func resolve(for agent: Agent, home: URL, expectedName: String) -> Target? {
        snapshot([agent], home: home, expectedName: expectedName).targets[agent.id]
    }

    private struct Snapshot {
        var samples = [ProcessKey: ProcessSample]()
        var targets = [Agent.ID: Target]()
        var ambiguous = Set<Agent.ID>()

        mutating func record(_ id: Agent.ID, target: Target, sample: ProcessSample) {
            guard !ambiguous.contains(id) else { return }
            if targets.removeValue(forKey: id) != nil {
                ambiguous.insert(id)
                return
            }
            targets[id] = target
            samples[target.process] = sample
        }
    }

    private static func snapshot(_ agents: [Agent], home: URL, expectedName: String?) -> Snapshot {
        guard !Task.isCancelled, !agents.isEmpty else { return Snapshot() }
        let config = ConfigRoots(home: home)
        let projects = ConfigRoots.physical(config.logs(.claude))
        let sessions = ConfigRoots.physical(config.logs(.codex))
        let statuses = config.root(.claude).appendingPathComponent("sessions")
        var claude = [Agent.ID: FileIdentity]()
        var codex = [FileIdentity: [Agent.ID]]()
        for (id, rows) in Dictionary(grouping: agents, by: \.id) {
            guard !Task.isCancelled else { return Snapshot() }
            guard let agent = rows.first, rows.allSatisfy({ $0 == agent }), agent.vendor != .glm,
                  agent.state.isLive, !agent.interrupted, !agent.turnEnded,
                  let path = agent.logPath, path.hasPrefix("/"), !path.contains("\0") else { continue }
            let url = ConfigRoots.physical(URL(fileURLWithPath: path))
            guard let file = FileIdentity.at(url.path) else { continue }
            switch agent.vendor {
            case .claude:
                guard url.path.hasPrefix(projects.path + "/"), url.lastPathComponent == id + ".jsonl" else { continue }
                claude[id] = file
            case .codex:
                // Redirected stdout can be reused by an unrelated run. Only accept the thread's own rollout.
                guard Proc.rolloutThread(url.path, in: sessions) == id else { continue }
                codex[file, default: []].append(id)
            case .glm: break
            }
        }
        var result = Snapshot()
        guard !claude.isEmpty || !codex.isEmpty else { return result }
        for pid in userProcesses() where pid > 1 {
            guard !Task.isCancelled else { return Snapshot() }
            let name = Proc.name(pid)
            let isClaude = !claude.isEmpty && name == (expectedName ?? "claude")
            let isCodex = !codex.isEmpty && name == (expectedName ?? "codex")
            guard isClaude || isCodex, let sample = ProcessSample.read(pid, named: name) else { continue }
            let key = ProcessKey(pid: pid, start: sample.start)
            if isClaude, let record = LiveRecord.read(statuses.appendingPathComponent("\(pid).json").path),
               record.pid == pid, let file = claude[record.sessionId], record.isCurrent(for: sample.start),
               Proc.startTime(pid) == sample.start {
                let target = Target(scope: .sessionProcess, process: key, file: file, statusStartedAt: record.startedAt)
                result.record(record.sessionId, target: target, sample: sample)
            }
            if isCodex {
                let files = FileIdentity.openForAppend(by: pid)
                guard Proc.startTime(pid) == sample.start else { continue }
                for file in files {
                    guard let ids = codex[file], ids.count == 1, let id = ids.first else { continue }
                    let target = Target(scope: .sharedCodexProcess, process: key, file: file, statusStartedAt: nil)
                    result.record(id, target: target, sample: sample)
                }
            }
        }
        return result
    }

    private static func userProcesses() -> Set<Int32> {
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), geteuid(), nil, 0)
        let stride = MemoryLayout<Int32>.stride
        guard bytes > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(bytes) / stride + 64)
        let capacity = Int32(pids.count * stride)
        let count = proc_listpids(UInt32(PROC_UID_ONLY), geteuid(), &pids, capacity)
        guard count > 0, count < capacity, Int(count) % stride == 0 else { return [] }
        return Set(pids.prefix(Int(count) / stride))
    }

    private struct LiveRecord: Decodable {
        let sessionId: String
        let pid: Int32
        let startedAt: UInt64

        func isCurrent(for start: ProcessStart) -> Bool {
            let processStart = Double(start.seconds) * 1_000 + Double(start.microseconds) / 1_000
            return Double(startedAt) > processStart && Double(startedAt) <= Date().timeIntervalSince1970 * 1_000
        }

        static func read(_ path: String) -> LiveRecord? {
            let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
            guard fd >= 0 else { return nil }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            let limit = 64 << 10
            guard fstat(fd, &info) == 0, info.st_uid == geteuid(),
                  info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= limit,
                  let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
            return try? JSONDecoder().decode(Self.self, from: data)
        }
    }

    fileprivate struct FileIdentity: Hashable, Sendable {
        let device: UInt32
        let inode: UInt64

        static func at(_ path: String) -> Self? {
            var info = stat()
            guard stat(path, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFREG else { return nil }
            return Self(device: UInt32(bitPattern: info.st_dev), inode: info.st_ino)
        }

        static func openForAppend(by pid: Int32) -> Set<Self> {
            let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            let stride = MemoryLayout<proc_fdinfo>.stride
            guard bytes > 0 else { return [] }
            var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
            let capacity = Int32(fds.count * stride)
            let count = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, capacity)
            guard count > 0, count < capacity, Int(count) % stride == 0 else { return [] }
            var files = Set<Self>()
            for fd in fds.prefix(Int(count) / stride) where fd.proc_fdtype == PROX_FDTYPE_VNODE {
                guard !Task.isCancelled else { return [] }
                var info = vnode_fdinfo()
                let size = Int32(MemoryLayout<vnode_fdinfo>.size)
                // libproc reports kernel FREAD/FWRITE bits in fi_openflags.
                let flags = UInt32(FWRITE | O_APPEND)
                guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEINFO, &info, size) == size,
                      info.pfi.fi_openflags & flags == flags else { continue }
                files.insert(Self(device: info.pvi.vi_stat.vst_dev, inode: info.pvi.vi_stat.vst_ino))
            }
            return files
        }
    }

    private struct ProcessSample {
        let start: ProcessStart
        let user: UInt64
        let system: UInt64
        let resident: UInt64
        let at: UInt64

        static func read(_ pid: Int32, named expectedName: String) -> Self? {
            var info = proc_taskallinfo()
            let size = Int32(MemoryLayout<proc_taskallinfo>.size)
            guard pid > 1, proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, size) == size,
                  info.pbsd.pbi_uid == geteuid(), info.pbsd.pbi_pid == UInt32(pid),
                  info.pbsd.pbi_flags & UInt32(PROC_FLAG_INEXIT) == 0,
                  info.ptinfo.pti_resident_size > 0 else { return nil }
            let at = mach_absolute_time()
            let name = withUnsafeBytes(of: &info.pbsd.pbi_name) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            guard name == expectedName else { return nil }
            let start = ProcessStart(seconds: info.pbsd.pbi_start_tvsec, microseconds: info.pbsd.pbi_start_tvusec)
            return Self(start: start, user: info.ptinfo.pti_total_user, system: info.ptinfo.pti_total_system,
                        resident: info.ptinfo.pti_resident_size, at: at)
        }

        func measurement(since before: Self, scope: Scope) -> Measurement? {
            guard at > before.at, user >= before.user, system >= before.system else { return nil }
            var timebase = mach_timebase_info_data_t()
            guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { return nil }
            let ticks = Double(at - before.at)
            let elapsed = ticks * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
            guard (1...3).contains(elapsed) else { return nil }
            // Task counters and mach_absolute_time use the same units.
            let cpu = 100 * (Double(user - before.user) + Double(system - before.system)) / ticks
            return Measurement(scope: scope, residentBytes: resident, cpuPercent: cpu)
        }
    }
}
