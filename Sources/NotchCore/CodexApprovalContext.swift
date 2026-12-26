import Foundation
import Darwin

/// The hook schema has no reviewer field. A matching turn context is the only local evidence we accept.
/// The transcript is not a stable hook interface: missing or changed records keep normal permission routing.
enum CodexApprovalContext {
    private static let newline = Data([10])
    private static let chunkBytes = 256 << 10
    // A single record must fit in memory. A turn can span any number of chunks.
    private static let maxRecordBytes = 64 << 20

    static func isAutomatic(payload: Rec) -> Bool {
        guard let turn = payload["turn_id"] as? String, !turn.isEmpty,
              let path = payload["transcript_path"] as? String, path.hasPrefix("/") else { return false }
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let size = Int(exactly: info.st_size), size > 0,
              let header = headerNewline(in: handle, size: size, payload: payload),
              let context = automaticTurn(turn, in: handle, after: header, size: size) else { return false }

        // Codex appends tool output during long turns. Validate just the continuation and
        // recheck the original evidence instead of scanning the entire turn a second time.
        for _ in 0..<3 {
            var current = stat()
            guard fstat(fd, &current) == 0 else { return false }
            if current.st_size == info.st_size {
                return current.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec
                    && current.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec
            }
            guard current.st_size > info.st_size, let end = Int(exactly: current.st_size),
                  headerNewline(in: handle, size: end, payload: payload) == header,
                  read(handle, context.offset..<(context.offset + context.row.count)) == context.row,
                  unchangedTurn(in: handle, from: Int(info.st_size), to: end) else { return false }
            info = current
        }
        return false
    }

    private static func unchangedTurn(in handle: FileHandle, from start: Int, to end: Int) -> Bool {
        guard end - start <= chunkBytes, let data = read(handle, start..<end), data.last == 10 else { return false }
        for line in data.dropLast().split(separator: 10, omittingEmptySubsequences: false) {
            guard let type = record(line)?["type"] as? String, !type.isEmpty,
                  type != "session_meta", type != "turn_context" else { return false }
        }
        return true
    }

    private static func matchesSession(_ identity: Rec, payload: Rec) -> Bool {
        guard let session = payload["session_id"] as? String, !session.isEmpty else { return false }
        guard let id = identity["id"] as? String, !id.isEmpty else { return false }
        if id == session { return true }

        // Codex sends the parent session_id with the child's agent_id and transcript.
        // Match both ends of that relationship. Never infer a reviewer from a parent or sibling.
        guard payload["agent_id"] as? String == id else { return false }
        let source = identity["source"] as? Rec
        let spawn = (source?["subagent"] as? Rec)?["thread_spawn"] as? Rec
        let parents = [identity["parent_thread_id"], spawn?["parent_thread_id"]].compactMap { $0 }
        return !parents.isEmpty && parents.allSatisfy { $0 as? String == session }
    }

    private static func headerNewline(in handle: FileHandle, size: Int, payload: Rec) -> Int? {
        var count = min(size, 64 << 10)
        while let data = read(handle, 0..<count) {
            if let end = data.range(of: newline)?.lowerBound {
                guard let meta = record(data[..<end]), meta["type"] as? String == "session_meta",
                      let identity = meta["payload"] as? Rec, matchesSession(identity, payload: payload) else { return nil }
                return end
            }
            guard count < size, count < maxRecordBytes else { break }
            count = min(size, count * 2)
        }
        return nil
    }

    private static func automaticTurn(_ turn: String, in handle: FileHandle, after header: Int, size: Int) -> (offset: Int, row: Data)? {
        var end = size
        var count = chunkBytes
        while end > header + 1 {
            let start = max(header, end - count)
            guard let data = read(handle, start..<end), data.last == 10 else { return nil }
            var upper = data.endIndex - 1
            while let separator = data.range(of: newline, options: .backwards, in: data.startIndex..<upper) {
                let line = data[separator.upperBound..<upper]
                guard let row = record(line), let type = row["type"] as? String, !type.isEmpty,
                      type != "session_meta" else { return nil }
                if type == "turn_context" {
                    guard let context = row["payload"] as? Rec, context["turn_id"] as? String == turn,
                          context["approvals_reviewer"] as? String == "auto_review" else { return nil }
                    return (start + separator.upperBound, Data(line))
                }
                upper = separator.lowerBound
            }
            // Read the split row again from its trailing LF. Grow only when a whole row didn't fit.
            if upper == data.endIndex - 1 {
                guard count < maxRecordBytes else { return nil }
                count *= 2
            } else {
                end = start + upper + 1
                count = chunkBytes
            }
        }
        return nil
    }

    private static func read(_ handle: FileHandle, _ range: Range<Int>) -> Data? {
        autoreleasepool {
            guard (try? handle.seek(toOffset: UInt64(range.lowerBound))) != nil,
                  let data = try? handle.read(upToCount: range.count), data.count == range.count else { return nil }
            return data
        }
    }

    private static func record(_ data: Data) -> Rec? {
        autoreleasepool { try? JSONSerialization.jsonObject(with: data) as? Rec }
    }
}
