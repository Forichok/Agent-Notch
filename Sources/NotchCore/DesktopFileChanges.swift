import Foundation

enum DesktopFileChanges {
    static func read(_ item: Rec, at: Double?) -> [FileChange] {
        guard item["type"] as? String == "FileChange", item["status"] as? String == "completed",
              let changes = item["changes"] as? Rec else { return [] }

        return changes.sorted { $0.key < $1.key }.compactMap { path, raw in
            guard !path.isEmpty, let change = raw as? Rec else { return nil }
            let kind = change["type"] as? String
            switch kind {
            case "add", "delete":
                guard let content = change["content"] as? String else { return nil }
                let lines = lineCount(content)
                return FileChange(path: path, added: kind == "add" ? lines : 0,
                                  removed: kind == "delete" ? lines : 0, at: at)
            case "update":
                guard let diff = change["unified_diff"] as? String else { return nil }
                let destination: String
                if let move = change["move_path"], !(move is NSNull) {
                    guard let movedPath = move as? String, !movedPath.isEmpty else { return nil }
                    destination = movedPath
                } else {
                    destination = path
                }
                let counts = diffCounts(diff)
                return FileChange(path: destination, added: counts.added, removed: counts.removed, at: at)
            default:
                return nil
            }
        }
    }

    private static let newline = UInt8(ascii: "\n")

    private static func lineCount(_ content: String) -> Int {
        guard let last = content.utf8.last else { return 0 }
        return content.utf8.reduce(last == newline ? 0 : 1) { count, byte in
            byte == newline ? count + 1 : count
        }
    }

    private static func diffCounts(_ diff: String) -> (added: Int, removed: Int) {
        var counts = (added: 0, removed: 0)
        var remaining = (old: 0, new: 0)
        // Track the hunk ranges so file headers and content with the same prefixes stay distinct.
        for line in diff.utf8.split(separator: newline) {
            switch line.first {
            case UInt8(ascii: "@"):
                remaining = hunkSize(String(decoding: line, as: UTF8.self)) ?? (0, 0)
            case UInt8(ascii: "+") where remaining.new > 0:
                counts.added += 1
                remaining.new -= 1
            case UInt8(ascii: "-") where remaining.old > 0:
                counts.removed += 1
                remaining.old -= 1
            case UInt8(ascii: " ") where remaining.old > 0 && remaining.new > 0:
                remaining.old -= 1
                remaining.new -= 1
            case UInt8(ascii: "\\"):
                break
            default:
                remaining = (0, 0)
            }
        }
        return counts
    }

    private static func hunkSize(_ header: String) -> (old: Int, new: Int)? {
        let fields = header.split(maxSplits: 4, whereSeparator: \.isWhitespace)
        guard fields.count >= 4, fields[0] == "@@", fields[3] == "@@",
              fields[1].first == "-", fields[2].first == "+",
              let old = rangeLength(fields[1].dropFirst()), let new = rangeLength(fields[2].dropFirst()) else { return nil }
        return (old, new)
    }

    private static func rangeLength(_ range: Substring) -> Int? {
        let parts = range.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = parts.first, let start = Int(first), start >= 0 else { return nil }
        if parts.count == 1 { return 1 }
        guard let length = Int(parts[1]), length >= 0 else { return nil }
        return length
    }
}
