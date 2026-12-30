import Foundation

final class TestVault: PocketVault, @unchecked Sendable {
    private let lock = NSLock()
    private var current: SafeRecord?
    func read() throws -> SafeRecord? { lock.withLock { current } }
    func write(_ data: Data, replacing stamp: Data?) throws -> Bool {
        lock.withLock {
            guard stamp == current?.stamp else { return false }
            current = SafeRecord(stamp: Data(UUID().uuidString.utf8), data: data)
            return true
        }
    }
}
