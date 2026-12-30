import Foundation

/// A replacement at the same path can have the same size and timestamp but a new inode.
public struct FileStamp: Equatable, Sendable {
    private let modified: Date
    private let size: UInt64
    private let inode: UInt64

    public init?(path: String) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let modified = attributes[.modificationDate] as? Date,
              let size = attributes[.size] as? UInt64 else { return nil }
        self.modified = modified
        self.size = size
        inode = attributes[.systemFileNumber] as? UInt64 ?? 0
    }
}

/// Each reader has its own cache. Serialize lookup and loading so concurrent misses read a file once.
public final class FileReadCache<Value> {
    // Loaders can inspect the cache or populate a related path while resolving a miss.
    private let lock = NSRecursiveLock()
    private var entries: [String: (FileStamp, Value)] = [:]
    private var loads = 0
    public var readCount: Int { lock.withLock { loads } }
    public init() {}

    public func read(path: String, load: () -> Value) -> Value {
        lock.withLock {
            let stamp = FileStamp(path: path)
            if let stamp, let entry = entries[path], entry.0 == stamp { return entry.1 }
            loads += 1
            let value = load()
            // A write racing the read must be picked up on the next poll.
            if let stamp, stamp == FileStamp(path: path) { entries[path] = (stamp, value) }
            else { entries.removeValue(forKey: path) }
            return value
        }
    }

    public func retain(paths: Set<String>) {
        lock.withLock { entries = entries.filter { paths.contains($0.key) } }
    }
}

// All mutable state is protected by lock. A value may cross queues only when it is itself Sendable.
extension FileReadCache: @unchecked Sendable where Value: Sendable {}

public enum UsagePolling {
    public static func interval(listOpen: Bool) -> TimeInterval { listOpen ? 60 : 300 }
    public static func isDue(last: Date?, now: Date, listOpen: Bool) -> Bool {
        last.map { now.timeIntervalSince($0) >= interval(listOpen: listOpen) } ?? true
    }
}

/// Share one directory enumeration between limits and daily spend.
public enum UsageFiles {
    public static func scan(home: URL) -> [(URL, Vendor)] {
        [Vendor.claude, .codex].flatMap { vendor in UsageLog.files(home: home, vendor: vendor).map { ($0, vendor) } }
    }
}
