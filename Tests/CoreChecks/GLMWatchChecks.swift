import CoreServices
import Foundation
import SQLite3

struct GLMWatchChecks {
    func sqliteSharedMemoryEvents() throws {
        let fm = FileManager.default
        let home = temporaryHome()
        defer { try? fm.removeItem(at: home) }
        let directory = ConfigRoots.physical(home.appendingPathComponent("db"))
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let link = home.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: directory)
        let database = link.appendingPathComponent("db.sqlite")
        let shm = directory.appendingPathComponent("db.sqlite-shm").path
        let watcher = FileWatcher(paths: [link.path], sqliteDatabasePath: database.path) { _ in }
        let readFlags = UInt32(kFSEventStreamEventFlagItemIsFile | kFSEventStreamEventFlagItemCreated |
            kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemInodeMetaMod | kFSEventStreamEventFlagItemXattrMod)
        XCTAssertNil(watcher.eventChanges(paths: [shm], flags: [readFlags]))
        XCTAssertNil(watcher.eventChanges(paths: [directory.path + "/"], flags: [0], coalescedDirectories: true))
        XCTAssertEqual(watcher.eventChanges(paths: [directory.path], flags: [UInt32(kFSEventStreamEventFlagItemIsDir |
            kFSEventStreamEventFlagItemRenamed)]), .paths([directory.path]))
        XCTAssertEqual(watcher.eventChanges(paths: [directory.path], flags: [UInt32(kFSEventStreamEventFlagRootChanged)],
            coalescedDirectories: true), .full)
        for flag in [kFSEventStreamEventFlagMustScanSubDirs, kFSEventStreamEventFlagUserDropped,
                     kFSEventStreamEventFlagKernelDropped, kFSEventStreamEventFlagEventIdsWrapped,
                     kFSEventStreamEventFlagMount, kFSEventStreamEventFlagUnmount] {
            XCTAssertEqual(watcher.eventChanges(paths: [shm], flags: [readFlags | UInt32(flag)]), .full)
        }
        let renamed = UInt32(kFSEventStreamEventFlagItemRenamed)
        let moved = directory.appendingPathComponent("moved").path
        XCTAssertEqual(watcher.eventChanges(paths: [shm, moved], flags: [readFlags | renamed, renamed]), .paths([shm, moved]))

        let otherPaths = ["db.sqlite", "db.sqlite-wal", "other/db.sqlite-shm"].map { directory.appendingPathComponent($0).path }
        XCTAssertEqual(watcher.eventChanges(paths: [shm] + otherPaths, flags: Array(repeating: readFlags, count: 4)),
            .paths(Set(otherPaths)))
        let directoryOnly = FileWatcher(paths: [link.path], shallowPaths: [link.path], sqliteDatabasePath: database.path) { _ in }
        XCTAssertEqual(directoryOnly.eventChanges(paths: [directory.path + "/"], flags: [0], coalescedDirectories: true),
            .paths([directory.path]))
    }

    func readingWALDoesNotWakeFileWatcher() throws {
        let fm = FileManager.default
        let home = temporaryHome()
        defer { try? fm.removeItem(at: home) }
        let database = home.appendingPathComponent(".zcode/cli/db/db.sqlite")
        let directory = database.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        func createTables(_ db: OpaquePointer) throws {
            try execute(db, """
                PRAGMA journal_mode=WAL;
                CREATE TABLE session (id TEXT, parent_id TEXT, title TEXT, directory TEXT, time_created INTEGER,
                                      time_updated INTEGER, time_archived INTEGER, time_deleted INTEGER, last_outcome TEXT);
                CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
                CREATE TABLE part (id TEXT, message_id TEXT, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT);
                """)
        }
        try withWriter(database, createTables)
        let ready = directory.appendingPathComponent("ready")
        let physicalReady = ConfigRoots.physical(ready).path
        let wal = ConfigRoots.physical(directory).appendingPathComponent("db.sqlite-wal").path
        XCTAssertTrue(fm.fileExists(atPath: wal))

        let scanner = LogScanner(home: home, execRuns: { [] }, rolloutParents: { [:] })
        let delivery = GLMWatchDelivery(scanner: scanner, readyPath: physicalReady, walPath: wal)
        let watcher = FileWatcher(paths: scanner.watchPaths, shallowPaths: scanner.watchRootPaths,
                                  sqliteDatabasePath: scanner.watchDatabasePath) { delivery.receive($0) }
        defer { withExtendedLifetime(watcher) {} }
        guard watcher.isWatching else {
            if ProcessInfo.processInfo.environment["NOTCH_REQUIRE_FSEVENTS"] == "1" { XCTFail("FSEventStreamStart failed") }
            print("NOT verified: live SQLite FSEvents delivery (stream startup denied)")
            return
        }

        // Wait for the file stream to deliver a marker after SQLite's setup writes.
        try Data().write(to: ready)
        guard delivery.ready.wait(timeout: .now() + 3) == .success else {
            XCTFail("SQLite directory watch did not deliver its ready marker")
            return
        }
        delivery.arm()
        XCTAssertEqual(scanner.poll(changes: .full)?.count, 0)
        _ = delivery.repeated.wait(timeout: .now() + 2)
        XCTAssertEqual(delivery.received, [], "a read-only SQLite scan must not wake the watcher")

        try withWriter(database) { db in
            try publishSession("first-commit", db: db, delivery: delivery)
            try publishSession("second-commit", db: db, delivery: delivery)
        }
        try fm.moveItem(atPath: wal, toPath: wal + ".old")
        try withWriter(database) { db in
            try publishSession("recreated-wal", db: db, delivery: delivery)
            try publishSession("recreated-wal-second-commit", db: db, delivery: delivery)
        }
        // Moving the directory leaves both the old WAL and its file descriptor alive.
        // The replacement database has the same path but a different inode.
        let retired = home.appendingPathComponent("retired")
        try fm.moveItem(at: directory, to: retired)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        try withWriter(database) { db in
            try createTables(db)
            guard delivery.replaced.wait(timeout: .now() + 3) == .success else {
                XCTFail("No root-change notification after replacing the database directory")
                return
            }
            try publishSession("new-directory", db: db, delivery: delivery)
            try publishSession("new-directory-second-commit", db: db, delivery: delivery)
        }
    }

    private func temporaryHome() -> URL {
        let parent = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        return parent.appendingPathComponent("notch-glm-watch-" + UUID().uuidString)
    }

    private func publishSession(_ id: String, db: OpaquePointer, delivery: GLMWatchDelivery) throws {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        try execute(db, "INSERT INTO session (id, title, time_created, time_updated) VALUES ('\(id)', 'WAL session', \(now), \(now));")
        let updated = delivery.updated.wait(timeout: .now() + 3)
        XCTAssertEqual(updated, .success, "WAL event must publish \(id) while the writer is open, received \(delivery.received)")
        XCTAssertTrue(delivery.sessionIDs.contains(id), "missing WAL session \(id)")
    }

    private func withWriter(_ database: URL, _ body: (OpaquePointer) throws -> Void) throws {
        var handle: OpaquePointer?
        let opened = sqlite3_open_v2(database.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        defer { if let handle { sqlite3_close(handle) } }
        guard opened == SQLITE_OK, let handle else { throw POSIXError(.EIO) }
        var persist: Int32 = 1
        guard sqlite3_file_control(handle, "main", SQLITE_FCNTL_PERSIST_WAL, &persist) == SQLITE_OK else { throw POSIXError(.EIO) }
        try execute(handle, "PRAGMA wal_autocheckpoint=0")
        try body(handle)
    }

    private func execute(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw POSIXError(.EIO, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }
}

private final class GLMWatchDelivery: @unchecked Sendable {
    let ready = DispatchSemaphore(value: 0)
    let repeated = DispatchSemaphore(value: 0)
    let updated = DispatchSemaphore(value: 0)
    let replaced = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private let scanner: LogScanner
    private let readyPath: String
    private let walPath: String
    private var armed = false
    private var changes: [FileChanges] = []
    private var seenSessions: Set<String> = []

    init(scanner: LogScanner, readyPath: String, walPath: String) {
        self.scanner = scanner
        self.readyPath = readyPath
        self.walPath = walPath
    }

    var received: [FileChanges] { lock.withLock { changes } }
    var sessionIDs: Set<String> { lock.withLock { seenSessions } }

    func arm() { lock.withLock { armed = true } }

    func receive(_ change: FileChanges) {
        guard lock.withLock({ armed }) else {
            if change.changedPaths?.contains(readyPath) == true { ready.signal() }
            return
        }
        let count = lock.withLock {
            changes.append(change)
            return changes.count
        }
        let agents = scanner.poll(changes: change)
        if change == .full { replaced.signal() }
        if count == 3 { repeated.signal() }
        guard change.changedPaths?.contains(walPath) == true, let agents else { return }
        let newSession = lock.withLock {
            let count = seenSessions.count
            seenSessions.formUnion(agents.map(\.id))
            return seenSessions.count > count
        }
        if newSession {
            updated.signal()
        }
    }
}
