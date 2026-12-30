import CoreFoundation
import Foundation

/// A preview of the supplied tool input. The destination file is never read.
public enum ProposedChange: Equatable, Sendable {
    public struct Replacement: Equatable, Sendable {
        public let old: String
        public let new: String
        public let replaceAll: Bool
    }

    public enum PatchFile: Equatable, Sendable {
        case add(path: String)
        case update(path: String, moveTo: String?)
        case delete(path: String)
    }

    public enum IncompleteReason: Error, Equatable, Sendable {
        case unsupportedInput
        case malformedPatch
        case tooLarge
    }

    case replace(path: String, edits: [Replacement])
    case write(path: String, content: String)
    case patch(text: String, files: [PatchFile])
    case incomplete(IncompleteReason)

    var removesContent: Bool {
        switch self {
        case .write(_, let content): content.isEmpty
        case .patch(_, let files): files.contains { if case .delete = $0 { return true }; return false }
        case .replace, .incomplete: false
        }
    }

    public var filePaths: [String] {
        switch self {
        case .replace(let path, _), .write(let path, _):
            return [path]
        case .patch(_, let files):
            return files.flatMap { file in
                switch file {
                case .add(let path), .delete(let path): [path]
                case .update(let path, let moveTo): [path] + (moveTo.map { [$0] } ?? [])
                }
            }
        case .incomplete:
            return []
        }
    }

    static func parse(vendor: Vendor, tool: String, input: Any?) -> ProposedChange? {
        do {
            switch (vendor, tool) {
            case (.claude, "Edit"), (.claude, "MultiEdit"), (.claude, "Write"),
                 (.glm, "Edit"), (.glm, "MultiEdit"), (.glm, "Write"):
                return try fileChange(tool: tool, input: input)
            case (.codex, "apply_patch"):
                return try patchChange(input)
            default:
                return nil
            }
        } catch let reason as IncompleteReason {
            return .incomplete(reason)
        } catch {
            return .incomplete(.unsupportedInput)
        }
    }

    private static let maxChanges = 10

    private struct Budget {
        private var bytes = 24 * 1024
        private var lines = 300

        mutating func record(_ text: String) throws {
            let count = text.utf8.count
            guard count <= bytes else { throw IncompleteReason.tooLarge }
            bytes -= count
            for character in text where character.isNewline { lines -= 1 }
            if text.last?.isNewline == false { lines -= 1 }
            guard lines >= 0 else { throw IncompleteReason.tooLarge }
            guard !text.contains(where: { $0 == "\r" }), text.unicodeScalars.allSatisfy({ scalar in
                switch scalar.value {
                case 9, 10, 13, 0x200C, 0x200D: true
                default: !CharacterSet.controlCharacters.contains(scalar)
                }
            }) else { throw IncompleteReason.unsupportedInput }
        }
    }

    private static func validPath(_ path: String) -> Bool {
        !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && path.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
            }
    }

    static func displayPath(_ input: Any?) -> String? {
        guard let path = (input as? Rec)?["file_path"] as? String, path.utf8.count <= 24 * 1024,
              validPath(path) else { return nil }
        return path
    }

    private static func fileChange(tool: String, input: Any?) throws -> ProposedChange {
        guard let fields = input as? Rec, let path = fields["file_path"] as? String else {
            throw IncompleteReason.unsupportedInput
        }
        var budget = Budget()
        try budget.record(path)
        guard validPath(path) else { throw IncompleteReason.unsupportedInput }
        if tool == "Write" {
            guard let content = fields["content"] as? String else { throw IncompleteReason.unsupportedInput }
            try budget.record(content)
            return .write(path: path, content: content)
        }
        let items: [Any]
        if tool == "MultiEdit" {
            guard let edits = fields["edits"] as? [Any], !edits.isEmpty else { throw IncompleteReason.unsupportedInput }
            guard edits.count <= maxChanges else { throw IncompleteReason.tooLarge }
            items = edits
        } else {
            items = [fields]
        }
        let edits = try items.map { item -> Replacement in
            guard let edit = item as? Rec, let old = edit["old_string"] as? String,
                  let new = edit["new_string"] as? String else { throw IncompleteReason.unsupportedInput }
            var replaceAll = false
            if let raw = edit["replace_all"] {
                guard let flag = raw as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
                    throw IncompleteReason.unsupportedInput
                }
                replaceAll = flag.boolValue
            }
            try budget.record(old)
            try budget.record(new)
            return Replacement(old: old, new: new, replaceAll: replaceAll)
        }
        return .replace(path: path, edits: edits)
    }

    private static func patchChange(_ input: Any?) throws -> ProposedChange {
        let text: String
        if let raw = input as? String {
            text = raw
        } else {
            guard let fields = input as? Rec else { throw IncompleteReason.unsupportedInput }
            // Codex sends the patch itself in command. Reject ambiguous wrappers.
            let values = ["command", "input", "patch"].compactMap { fields[$0] }
            guard values.count == 1, let raw = values.first as? String else {
                throw IncompleteReason.unsupportedInput
            }
            text = raw
        }
        var budget = Budget()
        try budget.record(text)
        guard !text.contains(where: { $0.isNewline && $0 != "\n" && $0 != "\r\n" }) else {
            throw IncompleteReason.malformedPatch
        }
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)[...]
        if lines.last == "" { lines.removeLast() }
        guard lines.popFirst() == "*** Begin Patch", lines.popLast() == "*** End Patch", !lines.isEmpty else {
            throw IncompleteReason.malformedPatch
        }
        if let header = lines.first, header.hasPrefix("*** Environment ID: ") {
            guard patchPath(header, prefix: "*** Environment ID: ") != nil, lines.count > 1 else {
                throw IncompleteReason.malformedPatch
            }
            lines.removeFirst()
        }
        var files: [PatchFile] = []
        while let header = lines.popFirst() {
            guard files.count < maxChanges else { throw IncompleteReason.tooLarge }
            if let path = patchPath(header, prefix: "*** Add File: ") {
                while lines.first?.utf8.first == UInt8(ascii: "+") { lines.removeFirst() }
                files.append(.add(path: path))
            } else if let path = patchPath(header, prefix: "*** Delete File: ") {
                files.append(.delete(path: path))
            } else if let path = patchPath(header, prefix: "*** Update File: ") {
                let moveTo = lines.first.flatMap { patchPath($0, prefix: "*** Move to: ") }
                if moveTo != nil { lines.removeFirst() }
                try consumeUpdate(&lines, canBeMoveOnly: moveTo != nil)
                files.append(.update(path: path, moveTo: moveTo))
            } else {
                throw IncompleteReason.malformedPatch
            }
        }
        return .patch(text: text, files: files)
    }

    private static func patchPath(_ line: Substring, prefix: String) -> String? {
        guard line.utf8.starts(with: prefix.utf8) else { return nil }
        let path = String(decoding: line.utf8.dropFirst(prefix.utf8.count), as: UTF8.self)
        guard validPath(path), path == path.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return path
    }

    private static func consumeUpdate(_ lines: inout ArraySlice<Substring>, canBeMoveOnly: Bool) throws {
        var started = false
        var changed = false
        var endOfFile = false
        while let line = lines.first {
            if line == "@@" || line.hasPrefix("@@ ") {
                guard !endOfFile, !started || changed else { throw IncompleteReason.malformedPatch }
                started = true
                changed = false
            } else if line == "*** End of File" {
                guard !endOfFile, changed else { throw IncompleteReason.malformedPatch }
                endOfFile = true
            } else if let marker = line.utf8.first, [UInt8(ascii: " "), UInt8(ascii: "-"), UInt8(ascii: "+")].contains(marker) {
                guard !endOfFile else { throw IncompleteReason.malformedPatch }
                started = true
                changed = changed || marker != UInt8(ascii: " ")
            } else {
                break
            }
            lines.removeFirst()
        }
        guard started ? changed : canBeMoveOnly else { throw IncompleteReason.malformedPatch }
    }
}
