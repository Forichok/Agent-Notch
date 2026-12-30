import Foundation

/// Xcode delivers one private snapshot through Caches. It contains no pairing
/// material and is consumed even if there is an existing connection.
struct Incoming {
    private let file: URL
    private let receipt: URL

    init(directory: URL = .cachesDirectory) {
        file = directory.appending(path: "AgentNotch.snapshot")
        receipt = directory.appending(path: "AgentNotch.receipt")
    }

    private func remove(_ path: URL) throws {
        // Never remove a directory or follow a link out of this container.
        if unlink(path.path) != 0 && errno != ENOENT { throw MobileTransportError.storage }
    }

    func take() throws -> MobileSnapshot? {
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            if errno == ELOOP { try discard() }
            throw MobileTransportError.storage
        }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        try discard()
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              (1...Int64(MobileSnapshot.maxBytes)).contains(info.st_size),
              let data = try input.read(upToCount: MobileSnapshot.maxBytes + 1), data.count == info.st_size
        else { throw MobileSnapshot.Failure.invalid }
        return try MobileSnapshot.decode(data)
    }

    func discard() throws {
        try remove(file)
        try remove(receipt)
    }

    /// The list has appeared and the shared Keychain returned the same snapshot.
    /// No device identifier, name, project, message or session ID leaves the app.
    func confirm(displayed: Feed, stored: Feed, visible: Int) throws {
        guard displayed.mode == .saved, displayed == stored, let frame = stored.snapshot,
              !FileManager.default.fileExists(atPath: file.path) else { return }
        let counts: [String: Any] = [
            "version": frame.version,
            "generatedAt": frame.generatedAt,
            "computers": frame.hosts.count,
            "agents": frame.hosts.reduce(0) { $0 + $1.agents.count },
            "visible": visible
        ]
        let data = try JSONSerialization.data(withJSONObject: counts, options: .sortedKeys)
        #if os(iOS)
        try data.write(to: receipt, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: receipt, options: .atomic)
        #endif
    }
}
