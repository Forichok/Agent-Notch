import CoreServices
import Darwin
import Foundation

/// An empty .paths refreshes only cached process liveness and time-dependent states.
public struct FileChanges: Sendable, Equatable {
    let changedPaths: Set<String>?
    let refreshProcesses: Bool
    private(set) var refreshActiveLogs = false
    public static let full = FileChanges(changedPaths: nil, refreshProcesses: true)
    public static let processes = FileChanges(changedPaths: [], refreshProcesses: true)
    /// macOS can defer all FSEvents until a log writer closes its handle.
    public static let activeLogs = FileChanges(changedPaths: [], refreshProcesses: false, refreshActiveLogs: true)
    /// Leave room for scanning and publishing when the writer keeps its descriptor open.
    public static let activeLogInterval: TimeInterval = 1.25
    public static func paths(_ paths: Set<String>) -> FileChanges {
        FileChanges(changedPaths: paths, refreshProcesses: false)
    }

    public func merging(_ other: FileChanges) -> FileChanges {
        guard let a = changedPaths, let b = other.changedPaths else { return .full }
        return FileChanges(changedPaths: a.union(b), refreshProcesses: refreshProcesses || other.refreshProcesses,
                           refreshActiveLogs: refreshActiveLogs || other.refreshActiveLogs)
    }

    fileprivate static let rescanFlags = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped |
        kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged |
        kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)

    static func events(paths: [String], flags: [UInt32]) -> FileChanges {
        if flags.contains(where: { $0 & rescanFlags != 0 }) { return .full }
        return .paths(Set(paths))
    }
}

/// File streams cover log trees; directory streams notice missing roots and symlink replacements.
public final class FileWatcher: @unchecked Sendable {
    private var streams: [FSEventStreamRef] = []
    private let queue = DispatchQueue(label: "agents-notch.events", qos: .utility)
    private let queueKey = DispatchSpecificKey<Bool>()
    private let receive: @Sendable (FileChanges) -> Void
    private let interests: Set<String>
    private let shallowInterests: Set<String>
    private let fileDirectories: Set<String>
    private let directoryRecoveryPaths: Set<String>
    private let coveredRoots: [String: [DirectoryIdentity]]
    private let sqliteWatch: (directory: String, wal: String, sharedMemory: String)?
    private var walSource: DispatchSourceFileSystemObject?
    public private(set) var isWatching = false
    // Moving a directory aside and recreating it can leave every watched path unchanged.
    public var hasReplacedDirectory: Bool {
        coveredRoots.values.contains { !$0.allSatisfy(\.isCurrent) }
    }
    private var pending: FileChanges?
    private var scheduled = false

    public convenience init(paths: [String], shallowPaths: [String] = [], receive: @escaping @Sendable (FileChanges) -> Void) {
        self.init(paths: paths, shallowPaths: shallowPaths, sqliteDatabasePath: nil, receive: receive)
    }

    /// A read-only WAL connection can write to SQLite's shared-memory index.
    public init(paths: [String], shallowPaths: [String] = [], sqliteDatabasePath: String?,
                receive: @escaping @Sendable (FileChanges) -> Void) {
        self.receive = receive
        let shallow = Set(shallowPaths)
        interests = Set(paths.filter { !shallow.contains($0) }.map { ConfigRoots.physical(URL(fileURLWithPath: $0)).path })
        shallowInterests = Set(shallowPaths.flatMap { path -> [String] in
            let url = URL(fileURLWithPath: path)
            return [ConfigRoots.physical(url).path,
                    ConfigRoots.physical(url.deletingLastPathComponent()).appendingPathComponent(url.lastPathComponent).path]
        })
        let plan = Self.plan(for: paths, shallowPaths: shallowPaths)
        fileDirectories = plan.fileDirectories
        directoryRecoveryPaths = interests.union(shallowInterests).union(plan.symlinkEntries)
        coveredRoots = Self.coverage(of: shallowInterests, entries: directoryRecoveryPaths, plan: plan)
        sqliteWatch = sqliteDatabasePath.flatMap { path in
            let database = URL(fileURLWithPath: path)
            let directory = ConfigRoots.physical(database.deletingLastPathComponent())
            guard plan.files.contains(directory.path) else { return nil }
            let name = database.lastPathComponent
            return (directory.path, directory.appendingPathComponent(name + "-wal").path,
                    directory.appendingPathComponent(name + "-shm").path)
        }
        queue.setSpecific(key: queueKey, value: true)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let fileCallback: FSEventStreamCallback = { _, info, count, rawPaths, flags, _ in
            FileWatcher.deliverEvents(info, count, rawPaths, flags, coalescedDirectories: false)
        }
        let directoryCallback: FSEventStreamCallback = { _, info, count, rawPaths, flags, _ in
            FileWatcher.deliverEvents(info, count, rawPaths, flags, coalescedDirectories: true)
        }
        var started = true
        for (roots, fileEvents) in [(plan.files, true), (plan.directories, false)] where !roots.isEmpty {
            let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot) |
                (fileEvents ? UInt32(kFSEventStreamCreateFlagFileEvents) : 0)
            let callback = fileEvents || !started ? fileCallback : directoryCallback
            guard let stream = FSEventStreamCreate(nil, callback, &context, roots as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.18, flags) else {
                started = false
                continue
            }
            FSEventStreamSetDispatchQueue(stream, queue)
            if FSEventStreamStart(stream) { streams.append(stream) }
            else {
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                started = false
            }
        }
        queue.sync { _ = refreshWALWatch() }
        isWatching = started && !streams.isEmpty
        if !isWatching { receive(.full) }
    }

    private static func deliverEvents(_ info: UnsafeMutableRawPointer?, _ count: Int, _ rawPaths: UnsafeMutableRawPointer,
                                      _ flags: UnsafePointer<UInt32>, coalescedDirectories: Bool) {
        guard let info else { return }
        let owner = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
        let paths = Array((unsafeBitCast(rawPaths, to: NSArray.self) as! [String]).prefix(count))
        let changes = owner.eventChanges(paths: paths, flags: Array(UnsafeBufferPointer(start: flags, count: count)),
                                         coalescedDirectories: coalescedDirectories)
        if let watch = owner.sqliteWatch,
           changes == .full || paths.contains(where: {
               $0 == watch.wal || $0 == watch.directory || $0 == watch.directory + "/" ||
                   (owner.walSource == nil && $0 == watch.sharedMemory)
           }), owner.refreshWALWatch() {
            owner.enqueue(.paths([watch.wal]))
        }
        if let changes { owner.enqueue(changes) }
    }

    // macOS may defer a file event until SQLite closes its WAL descriptor. The vnode stream sees live commits.
    private func refreshWALWatch() -> Bool {
        guard let path = sqliteWatch?.wal else { return false }
        var metadata = stat()
        let exists = lstat(path, &metadata) == 0 && metadata.st_mode & S_IFMT == S_IFREG
        if let active = walSource {
            // Renaming the enclosing directory leaves the old vnode alive at another path.
            var watched = stat()
            if exists, fstat(Int32(active.handle), &watched) == 0,
               metadata.st_dev == watched.st_dev, metadata.st_ino == watched.st_ino { return false }
            active.cancel()
            walSource = nil
        }
        guard exists else { return false }
        let descriptor = open(path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return false }
        guard fstat(descriptor, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
            close(descriptor)
            return false
        }
        let invalidated: DispatchSource.FileSystemEvent = [.delete, .rename, .revoke]
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
            eventMask: [.write, .extend, invalidated], queue: queue)
        source.setEventHandler { [weak self] in
            guard let self, let active = self.walSource, active.handle == descriptor else { return }
            if !active.data.isDisjoint(with: invalidated) {
                active.cancel()
                self.walSource = nil
                _ = self.refreshWALWatch()
            }
            self.enqueue(.paths([path]))
        }
        source.setCancelHandler { close(descriptor) }
        walSource = source
        source.resume()
        return true
    }

    struct WatchPlan {
        var files: [String]
        var directories: [String]
        var fileDirectories: Set<String>
        var symlinkEntries: Set<String>
    }

    private struct DirectoryIdentity: Equatable {
        let path: String
        let device: dev_t
        let inode: ino_t

        var isCurrent: Bool { DirectoryIdentity(path) == self }

        init?(_ path: String) {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
            self.path = path
            device = info.st_dev
            inode = info.st_ino
        }
    }

    // A write beside sessions/ can produce a coarse event for the whole config folder.
    // Skip it only when each watched entry is a direct directory with its own file stream.
    private static func coverage(of roots: Set<String>, entries: Set<String>, plan: WatchPlan) -> [String: [DirectoryIdentity]] {
        var result: [String: [DirectoryIdentity]] = [:]
        for root in roots {
            let children = entries.filter { $0.hasPrefix(root + "/") }
            guard !children.isEmpty, children.isSubset(of: plan.fileDirectories),
                  children.allSatisfy({ ($0 as NSString).deletingLastPathComponent == root }),
                  children.isDisjoint(with: plan.symlinkEntries) else { continue }
            let watched = children.union([root])
            let identities = watched.compactMap(DirectoryIdentity.init)
            if identities.count == watched.count { result[root] = identities }
        }
        return result
    }

    static func plan(for paths: [String], shallowPaths: [String] = []) -> WatchPlan {
        var files: Set<String> = [], directories: Set<String> = []
        var fileDirectories: Set<String> = [], symlinkEntries: Set<String> = []
        let shallow = Set(shallowPaths)
        func ancestor(_ url: URL) -> URL {
            var url = url
            while !FileManager.default.fileExists(atPath: url.path), url.path != "/" { url.deleteLastPathComponent() }
            return url
        }
        for path in paths {
            let logical = URL(fileURLWithPath: path)
            let physical = ConfigRoots.physical(logical)
            let entry = ConfigRoots.physical(logical.deletingLastPathComponent()).appendingPathComponent(logical.lastPathComponent)
            if entry.path != physical.path {
                symlinkEntries.insert(entry.path)
                directories.insert(ancestor(entry.deletingLastPathComponent()).path)
            }
            if shallow.contains(path) {
                directories.insert(ancestor(physical).path)
            } else {
                var directory: ObjCBool = false
                if FileManager.default.fileExists(atPath: physical.path, isDirectory: &directory) {
                    files.insert(directory.boolValue ? physical.path : physical.deletingLastPathComponent().path)
                    if directory.boolValue { fileDirectories.insert(physical.path) }
                } else if physical.pathExtension == "jsonl",
                          FileManager.default.fileExists(atPath: physical.deletingLastPathComponent().path) {
                    files.insert(physical.deletingLastPathComponent().path)
                } else { directories.insert(ancestor(physical).path) }
            }
        }
        // Never collapse an existing log watch into a missing root's broad ancestor.
        return WatchPlan(files: files.sorted(), directories: directories.sorted(),
                         fileDirectories: fileDirectories, symlinkEntries: symlinkEntries)
    }

    public static func roots(for paths: [String], shallowPaths: [String] = []) -> [String] {
        let plan = plan(for: paths, shallowPaths: shallowPaths)
        return plan.files + plan.directories
    }

    func accepts(_ path: String) -> Bool {
        interests.contains { root in path == root || path.hasPrefix(root + "/") || root.hasPrefix(path + "/") } ||
            shallowInterests.contains { root in path == root || root.hasPrefix(path + "/") }
    }

    func eventChanges(paths: [String], flags: [UInt32], coalescedDirectories: Bool = false) -> FileChanges? {
        let lost = UInt32(kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped |
            kFSEventStreamEventFlagEventIdsWrapped)
        if flags.contains(where: { $0 & lost != 0 }) { return .full }
        // Directory-level streams report folders with a trailing slash.
        let paths = paths.map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
        let structural = FileChanges.rescanFlags | UInt32(kFSEventStreamEventFlagItemRenamed |
            kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemIsDir)
        let relevant = paths.indices.filter { index in
            let path = paths[index], flag = flags[index]
            guard accepts(path) else { return false }
            if path == sqliteWatch?.sharedMemory, flag & structural == 0 { return false }
            if coalescedDirectories, flag == 0 {
                if path == sqliteWatch?.directory { return false }
                if coveredRoots[path]?.allSatisfy(\.isCurrent) == true { return false }
                // The active file stream reports changes below these roots. Directory events at
                // watch entries or their ancestors can still signal a missing root or a retargeted link.
                if fileDirectories.contains(where: { path.hasPrefix($0 + "/") }),
                   !directoryRecoveryPaths.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) { return false }
            }
            return true
        }
        guard !relevant.isEmpty else { return nil }
        return .events(paths: relevant.map { paths[$0] }, flags: relevant.map { flags[$0] })
    }

    private func enqueue(_ input: FileChanges) {
        var changes = input
        if let paths = input.changedPaths {
            let relevant = paths.filter { accepts($0) }
            guard !relevant.isEmpty else { return }
            changes = .paths(relevant)
        }
        pending = pending.map { $0.merging(changes) } ?? changes
        guard !scheduled else { return }
        scheduled = true
        queue.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            let changes = self.pending
            self.pending = nil
            self.scheduled = false
            if let changes { self.receive(changes) }
        }
    }

    deinit {
        for stream in streams {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
        }
        // Drain callbacks before releasing their unretained context.
        if DispatchQueue.getSpecific(key: queueKey) == nil { queue.sync {} }
        walSource?.cancel()
        for stream in streams { FSEventStreamRelease(stream) }
    }
}
