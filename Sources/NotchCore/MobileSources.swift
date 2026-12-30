import Foundation

public enum MobileSources {
    public static let localHostID = MobileID.make("host", "local")

    public static func notchHost(agents: [Agent], name: String, now: TimeInterval) -> MobileHost {
        var ids: [Data: String] = [:]
        var ambiguous: Set<Data> = []
        for agent in agents {
            let key = Data(agent.id.utf8)
            let id = notchID(agent)
            if let prior = ids.updateValue(id, forKey: key), prior != id {
                ambiguous.insert(key)
            }
        }

        var seen: Set<String> = []
        let rows: [MobileAgent] = agents.compactMap { agent in
            let id = notchID(agent)
            guard seen.insert(id).inserted else { return nil }
            let state: MobileState = switch agent.state {
            case .working: agent.inferredFromSilence ? .unknown : .working
            case .waiting: .waiting
            case .error: .error
            case .done: .done
            }
            let latest = agent.lastAt > 0 ? agent.lastAt : agent.startedAt
            let updatedAt = validTimestamp(latest)
            let parentID = agent.parentId.flatMap { parent in
                let key = Data(parent.utf8)
                return ambiguous.contains(key) ? nil : ids[key]
            }
            return MobileAgent(
                id: id, source: .notch, provider: agent.vendor.rawValue, state: state,
                project: projectLabel(agent.project), task: label(agent.explicitTitle, fallback: agent.vendor.title),
                action: localAction(state, activity: agent.activity), updatedAt: updatedAt,
                waitingSince: state == .waiting ? agent.requestedAt.flatMap(validTimestamp) ?? updatedAt : nil,
                parentID: parentID == id ? nil : parentID
            )
        }
        return MobileHost(id: localHostID, name: label(name, fallback: "This Mac"), checkedAt: now, health: .online, agents: rows)
    }

    private static func notchID(_ agent: Agent) -> String {
        MobileID.make("row", "notch", localHostID, agent.vendor.rawValue, agent.id)
    }

    static func validTimestamp(_ value: TimeInterval) -> TimeInterval? {
        value > 0 && value <= 253_402_300_799 ? value : nil
    }

    static func projectLabel(_ input: String?) -> String {
        guard let input else { return "" }
        let segments = input.split(separator: "/")
        let path = input.hasPrefix("/") || input.hasPrefix("~/")
        let qualified = segments.count == 2 && !input.contains(":") && !input.contains("@")
        let value = path || qualified ? segments.last.map(String.init) : input
        return label(value, fallback: "", maxBytes: 64)
    }

    static func label(_ input: String?, fallback: String, maxBytes: Int = 96) -> String {
        guard let input, !input.isEmpty, input.utf8.count <= 512,
              !input.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) || $0.properties.generalCategory == .format
              }),
              !input.contains(where: { "/\\@`=$!<>|&;".contains($0) }) else { return fallback }
        let value = input.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return fallback }
        let words = value.lowercased().split(whereSeparator: \.isWhitespace)
        let commands: Set<Substring> = ["sudo", "curl", "wget", "ssh", "scp", "sh", "bash", "zsh", "git", "npm", "npx", "rm",
                                        "chmod", "export", "python", "python3", "node", "xcrun", "swiftc", "aws", "gh"]
        guard let first = words.first, !commands.contains(first), !first.hasPrefix("-"),
              !words.contains(where: { word in
                  ["sk-", "ghp_", "github_pat_", "xox", "akia", "bearer", "password:", "secret:", "token:"].contains {
                      word.hasPrefix($0)
                  } || word.utf8.count > 40
              }) else { return fallback }
        var result = ""
        var byteCount = 0
        for character in value {
            let size = String(character).utf8.count
            if byteCount + size > maxBytes { break }
            result.append(character)
            byteCount += size
        }
        return result.isEmpty ? fallback : result
    }

    /// Keep arguments and paths on the Mac. Only a coarse action goes on the wire.
    private static func localAction(_ state: MobileState, activity: String?) -> MobileAction {
        guard let activity, let separator = activity.range(of: " · ") else { return action(state, tool: activity) }
        let fallback = action(state, tool: String(activity[..<separator.lowerBound]))
        guard fallback == .running else { return fallback }
        let words = activity[separator.upperBound...].prefix(512).split(whereSeparator: \.isWhitespace)
        guard let name = words.first, !words.contains(where: { ["&&", "||", ";", "|"].contains($0) }) else { return fallback }
        let arguments = words.dropFirst()
        switch name {
        case "xcodebuild":
            if arguments.contains("test") || arguments.contains("test-without-building") { return .testing }
            if arguments.contains("build") || arguments.contains("build-for-testing") || arguments.contains("archive") {
                return .building
            }
        case "swift", "cargo", "go", "npm", "pnpm", "yarn", "bun", "make":
            let subcommand = arguments.first == "run" ? arguments.dropFirst().first : arguments.first
            if subcommand == "test" { return .testing }
            if subcommand == "build" { return .building }
        case "pytest", "jest", "vitest", "xctest": return .testing
        case "swiftc", "tsc", "clang", "clang++": return .building
        case "rg", "grep", "find", "fd": return .searching
        case "cat", "head", "tail", "less": return .reading
        case "git":
            if let command = arguments.first, ["diff", "show", "status", "log"].contains(command) { return .reviewing }
        default: break
        }
        return fallback
    }

    static func action(_ state: MobileState, tool: String?) -> MobileAction {
        switch state {
        case .working: break
        case .waiting: return .waiting
        case .blocked: return .blocked
        case .done: return .done
        case .error: return .error
        case .unknown: return .unknown
        }
        switch tool?.lowercased() {
        case "monitor", "monitoring": return .monitoring
        case "thinking", "reasoning": return .thinking
        case "read", "reading", "read_file": return .reading
        case "search", "searching", "grep", "glob", "websearch", "web_search": return .searching
        case "edit", "editing", "write", "patch", "apply_patch", "multiedit": return .editing
        case "test", "testing": return .testing
        case "build", "building": return .building
        case "run", "running", "shell", "bash", "exec_command": return .running
        case "review", "reviewing": return .reviewing
        default: return .working
        }
    }
}
