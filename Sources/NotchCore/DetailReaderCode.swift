import Foundation

extension DetailState {
    static func sessionKey(_ value: Any?) -> String? {
        if let n = value as? Int { return String(n) }
        return value as? String
    }

    private static let toolCall = try! NSRegularExpression(
        pattern: #"(?<![\w$.])tools\.(exec_command|shell|apply_patch|update_plan|write_stdin)\s*\("#)

    /// Tool names in comments, example code and patch strings are data. Skip those spans
    /// once, even for long templates. A structured completion can still report dynamic calls.
    static func literalCalls(in code: String) -> [(name: String, arguments: String.Index)] {
        guard code.contains("tools.") else { return [] }
        let bytes = code.utf8
        var i = bytes.startIndex
        return toolCall.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap { match in
            guard let token = Range(match.range, in: code),
                  let name = Range(match.range(at: 1), in: code) else { return nil }
            while i < token.lowerBound {
                let c = bytes[i]
                bytes.formIndex(after: &i)
                switch c {
                case 34, 39, 96: // double quote, single quote, template
                    while i < bytes.endIndex {
                        let b = bytes[i]
                        bytes.formIndex(after: &i)
                        if b == c { break }
                        if b == 92 && i < bytes.endIndex { bytes.formIndex(after: &i) }
                    }
                case 47 where bytes[i] == 47:
                    i = bytes[i...].firstIndex { $0 == 10 || $0 == 13 } ?? bytes.endIndex
                case 47 where bytes[i] == 42:
                    bytes.formIndex(after: &i)
                    while i < bytes.endIndex {
                        let b = bytes[i]
                        bytes.formIndex(after: &i)
                        if b == 42, i < bytes.endIndex, bytes[i] == 47 {
                            bytes.formIndex(after: &i)
                            break
                        }
                    }
                default: break
                }
            }
            return i == token.lowerBound ? (String(code[name]), token.upperBound) : nil
        }
    }

    /// Read literal tool arguments without executing code from a session log.
    mutating func codeCalls(_ code: String, id: String?, at: Any?) {
        let matches = Self.literalCalls(in: code)
        for (name, start) in matches {
            let raw = Self.literalArgument(code[start...])
            let args = Self.args(Self.jsonKeys(raw))
            fileCallId = matches.count == 1 ? id : nil
            switch name {
            case "exec_command", "shell":
                command(matches.count == 1 ? id : nil, Self.literalShell(raw, args: args), at,
                        executionDirectory: Self.executionDirectory(args))
            case "write_stdin":
                let key = Self.sessionKey(args["session_id"])
                    ?? raw.firstMatch(#"session_id"?\s*:\s*(\d+)"#)
                if let key, let i = sessions[key], let id { commandIds[id] = i }
            case "apply_patch":
                if let text = Self.stringLiteral(raw) { patch(text) }
            case "update_plan":
                if let plan = args["plan"] as? [Rec] {
                    detail.plan = plan.compactMap {
                        guard let text = $0["step"] as? String else { return nil }
                        return PlanItem(text: text, status: PlanStatus(logValue: $0["status"] as? String))
                    }
                }
            default: break
            }
        }
    }

    static func literalShell(_ raw: String, args: Rec) -> String? {
        if let cmd = args["cmd"] as? String ?? args["command"] as? String { return cmd }
        // A variable in a subsequent field can stop the object from being valid JSON.
        return raw.firstMatch(#"^\{\s*"?(?:cmd|command)"?\s*:\s*("(?:[^"\\]|\\.)*")\s*[,}]"#)
            .flatMap(stringLiteral)
    }

    static func jsonKeys(_ raw: String) -> String {
        let chars = Array(raw)
        var result = "", i = 0
        var quote: Character?
        var escaped = false
        while i < chars.count {
            let c = chars[i]
            if let q = quote {
                result.append(c)
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == q { quote = nil }
                i += 1; continue
            }
            if c == "\"" || c == "'" || c == "`" { quote = c; result.append(c); i += 1; continue }
            if c.isLetter || c == "_" {
                let start = i
                while i < chars.count && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") { i += 1 }
                let token = String(chars[start..<i])
                var next = i
                while next < chars.count && chars[next].isWhitespace { next += 1 }
                result += next < chars.count && chars[next] == ":" ? "\"\(token)\"" : token
            } else { result.append(c); i += 1 }
        }
        return result
    }

    static func stringLiteral(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? String else { return nil }
        return value
    }

    static func literalArgument(_ code: Substring) -> String {
        var quote: Character?
        var escaped = false
        var depth = 0
        var result = ""
        for c in code {
            if let q = quote {
                result.append(c)
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == q { quote = nil }
                continue
            }
            if c == "\"" || c == "'" || c == "`" { quote = c }
            if c == "(" || c == "[" || c == "{" { depth += 1 }
            if c == ")" {
                if depth == 0 { break }
                depth -= 1
            }
            if c == "]" || c == "}" { depth -= 1 }
            result.append(c)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
