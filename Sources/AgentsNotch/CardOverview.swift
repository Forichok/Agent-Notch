import SwiftUI
import NotchCore

enum CardState {
    static func label(_ agent: Agent) -> String {
        if agent.interrupted && agent.state == .done { return SessionText.interrupted.capitalized }
        return switch agent.state {
        case .working: SettingsText.name("working")
        case .waiting: SettingsText.name("waiting")
        case .error: SettingsText.name("error")
        case .done: Loc.t("Finished", "Завершён")
        }
    }

    static func ink(_ agent: Agent) -> Ink {
        switch agent.state {
        case .working: Ink.working
        case .waiting: Ink.waiting
        case .error: Ink.error
        case .done: Ink.secondary
        }
    }
}

/// A session named from its first prompt uses that sentence as its title only once.
struct CardBrief {
    let preview: String
    let isTitle: Bool
    let isStart: Bool

    init?(agent: Agent, detail: AgentDetail?, blocks: [CardBlock]) {
        guard blocks.contains(.prompts), let detail, let source = detail.startPrompt ?? detail.prompts.last,
              !source.text.isEmpty else { return nil }
        isStart = detail.startPrompt != nil
        preview = Self.preview(source.text)
        let title = agent.title
        isTitle = title == preview || title == source.text ||
            (title.hasSuffix("…") && title.count > 1 && source.text.hasPrefix(title.dropLast()))
    }
    /// Keep a complete opening sentence when the prompt contains a longer brief.
    private static func preview(_ text: String) -> String {
        var end: String.Index?
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { _, range, _, stop in
            if text.distance(from: text.startIndex, to: range.upperBound) >= 26 {
                end = range.upperBound
                stop = true
            }
        }
        return String(text[..<(end ?? text.endIndex)]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct CardOverview: View {
    let agent: Agent
    let detail: AgentDetail?
    let blocks: [CardBlock]
    let children: [Agent]
    let brief: CardBrief?
    let loading: Bool
    var review: LaterEdit?
    let showTab: (CardTab) -> Void
    @Environment(\.theme) private var theme
    @State private var allChildren = false

    private var commandsVisible: Bool { blocks.contains(.log) && blocks.contains(.commands) }
    private var latestCommand: CommandRun? { commandsVisible ? detail?.commands.last : nil }
    private var message: String? { blocks.contains(.done) && blocks.contains(.lastMessage) ? detail?.lastMessage : nil }
    private var activity: String? {
        guard commandsVisible, agent.helperCount == 0, agent.activity != SessionText.interrupted else { return nil }
        return agent.activity
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let ask = agent.ask, !ask.isEmpty {
                entry(Loc.t("Needs your input", "Ждёт ответа"), icon: "bubble.left.and.exclamationmark.bubble.right", ink: .waiting) {
                    CardExcerpt(value: ask).foregroundStyle(Ink.strong)
                }
            }
            if let brief, !brief.isTitle {
                Button { showTab(.prompts) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        heading(brief.isStart ? Loc.t("Assignment", "Задача") : Loc.t("Latest prompt", "Последний запрос"),
                                end: "arrow.up.right")
                        Text(brief.preview).font(.system(size: 15, weight: .semibold))
                            .lineSpacing(1).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(Ink.strong)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Loc.t("Read the prompt", "Прочитать запрос"))
            }
            if let activity, !activity.isEmpty, activity != agent.ask {
                entry(Loc.t("Activity", "Сейчас"), icon: "waveform.path.ecg", ink: .working) {
                    Text(activity).lineLimit(2).font(.system(size: 12, weight: .medium, design: .monospaced))
                        .help(activity)
                }
            } else if let command = latestCommand, !command.command.isEmpty {
                let ink: Ink = command.ok == false ? .error : command.ok == true ? .working : .secondary
                let icon = command.ok == true ? "checkmark.circle" : command.ok == false ? "xmark.circle" : "terminal"
                Button { showTab(.log) } label: {
                    entry(Loc.t("Last command", "Последняя команда"), icon: icon, ink: ink) {
                        Text(command.command).lineLimit(2).font(.system(size: 12, weight: .medium, design: .monospaced))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityValue(command.ok == true ? Loc.t("Succeeded", "Успешно") :
                                    command.ok == false ? Loc.t("Failed", "Ошибка") : Loc.t("Result unknown", "Нет результата"))
            }
            if let error = detail?.errors.first, blocks.contains(.log), blocks.contains(.errors), agent.state == .error {
                Button { showTab(.log) } label: {
                    entry(Loc.t("Logged error", "Ошибка в журнале"), icon: "exclamationmark.triangle", ink: .error) {
                        Text(error.text).lineLimit(2)
                    }
                }.buttonStyle(.plain)
            }
            if let detail { progress(detail) }
            if !children.isEmpty { team }
            if let message, !message.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    heading(SettingsText.name("lastMessage"))
                    CardExcerpt(value: message, lines: 2, webLinks: true)
                        .tint(theme.color(.accent))
                }
            }
            if blocks.contains(.files), let files = detail?.files, let file = files.first {
                Button { showTab(.files) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "doc.on.doc").foregroundStyle(Ink.accent)
                        Text((file.path as NSString).lastPathComponent)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .lineLimit(1).truncationMode(.middle)
                        if files.count > 1 { Text("+\(files.count - 1)").foregroundStyle(Ink.secondary) }
                        Spacer(minLength: 2)
                        Text("+\(file.added)").foregroundStyle(Ink.working)
                        Text("−\(file.removed)").foregroundStyle(Ink.error)
                        Image(systemName: "chevron.right").foregroundStyle(Ink.secondary)
                    }
                    .font(.system(size: 11, weight: .medium)).monospacedDigit().contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(SettingsText.name("files"))
            }
            if commandsVisible, let detail { results(detail) }
            if loading && detail == nil {
                Text(Loc.t("Reading the log…", "Читаем журнал…")).font(.caption).foregroundStyle(Ink.secondary)
            } else if detail == nil && activity == nil && agent.ask == nil && children.isEmpty && !CardContent.tabs(blocks: blocks).isEmpty {
                Text(Loc.t("The session log is unavailable.", "Журнал сессии пока недоступен."))
                    .font(.caption).foregroundStyle(Ink.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func results(_ detail: AgentDetail) -> some View {
        let test = detail.latestTest()
        let edited = blocks.contains(.files) && (test?.hasLaterEdit(in: detail.files) == true ||
            (review != nil && test != nil && review?.command(in: detail) == test))
        let showTest = test?.ok != nil && (edited || activity != nil || test != latestCommand)
        let commit = detail.commands.last { $0.commit != nil && $0.ok != false }?.commit
        if showTest || commit != nil {
            Button { showTab(.log) } label: {
                HStack(spacing: 10) {
                    if edited && showTest {
                        Label(Loc.t("Edited after tests", "Правки после тестов"), systemImage: "clock.arrow.circlepath")
                            .foregroundStyle(Ink.waiting)
                    } else if showTest, let test {
                        let passed = test.ok == true
                        Label(passed ? Loc.t("Test passed", "Тест прошёл") : Loc.t("Test failed", "Ошибка теста"),
                              systemImage: passed ? "checkmark.circle" : "xmark.circle")
                            .foregroundStyle(passed ? Ink.working : Ink.error).help(test.command)
                    }
                    if let commit {
                        Label(String(commit.prefix(8)), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            .foregroundStyle(Ink.code).help(commit)
                    }
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func progress(_ detail: AgentDetail) -> some View {
        let showDone = blocks.contains(.done), showOpen = blocks.contains(.remaining)
        let done = detail.plan.filter { $0.status == .done }
        let current = showOpen ? (detail.plan.first { $0.status == .active } ?? detail.plan.first { $0.status == .todo }) : nil
        if let item = current ?? (showDone ? done.last : nil) {
            let count = showDone && showOpen ? "\(done.count) / \(detail.plan.count)" : nil
            Button { showTab(current == nil ? .done : .remaining) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        heading(item.status == .active ? Loc.t("In progress", "В работе") :
                                    item.status == .todo ? Loc.t("Up next", "Дальше") : Loc.t("Completed", "Сделано"))
                        if let count { Text(count).monospacedDigit().font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.text) }
                    }
                    if count != nil {
                        GeometryReader { proxy in
                            let width = proxy.size.width * CGFloat(done.count) / CGFloat(detail.plan.count)
                            Rectangle().fill(Ink.faint)
                                .overlay(alignment: .leading) { Rectangle().fill(Ink.working).frame(width: width) }
                        }
                        .frame(height: 3).accessibilityHidden(true)
                    }
                    Text(item.text).font(.system(size: 12, weight: .medium)).lineLimit(2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var team: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                heading(Loc.t("Subagents", "Субагенты"))
                if children.count > 2 {
                    Button {
                        allChildren.toggle()
                    } label: {
                        HStack(spacing: 3) {
                            Text(allChildren ? Loc.t("Collapse", "Свернуть") : Loc.t("All \(children.count)", "Все \(children.count)"))
                            Image(systemName: allChildren ? "chevron.up" : "chevron.down")
                        }.font(.system(size: 10, weight: .medium)).foregroundStyle(Ink.accent)
                    }.buttonStyle(.plain)
                }
            }
            ForEach(allChildren ? children[...] : children.prefix(2)) { child in
                HStack(spacing: 7) {
                    AgentStatusMark(agent: child, small: true).frame(width: 14)
                    Text(child.title).font(.system(size: 12, weight: .medium)).lineLimit(1).help(child.title)
                    Spacer(minLength: 2)
                    Text(CardState.label(child)).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(CardState.ink(child))
                }
            }
        }
    }

    private func heading(_ text: String, end: String? = nil) -> some View {
        HStack(spacing: 4) {
            Text(text.uppercased()).tracking(0.9)
            Spacer(minLength: 0)
            if let end { Image(systemName: end).accessibilityHidden(true) }
        }
        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
        .foregroundStyle(Ink.secondary)
    }

    private func entry<Content: View>(_ title: String, icon: String, ink: Ink, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon).foregroundStyle(ink).font(.system(size: 14, weight: .semibold))
                .frame(width: 18, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                heading(title)
                content().frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: min(theme.pillRadius, 7)).fill(Ink.inset))
        .overlay(alignment: .leading) { Rectangle().fill(ink).frame(width: 2) }
    }
}
