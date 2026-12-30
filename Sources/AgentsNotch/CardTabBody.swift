import SwiftUI
import NotchCore

struct CardTabBody: View {
    let detail: AgentDetail
    let tab: CardTab
    let blocks: [CardBlock]
    let cwd: String?
    var isSubagent = false
    var focusedFile: String?
    var focusedTest: LaterEdit?
    var focusedRerun: LaterEdit?
    let showTab: (CardTab) -> Void
    @Environment(\.theme) private var theme

    private var hasCommands: Bool { blocks.contains(.commands) && !detail.commands.isEmpty }
    private var hasErrors: Bool { blocks.contains(.errors) && !detail.errors.isEmpty }
    private var message: String? { blocks.contains(.lastMessage) ? detail.lastMessage : nil }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: min(theme.pillRadius, 10), style: theme.cornerStyle)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch tab {
            case .done, .remaining:
                plan
                if tab == .done {
                    if let message, !message.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                heading(SettingsText.name("lastMessage"))
                                Spacer()
                                CardCopyButton(value: message, label: Loc.t("Copy message", "Скопировать сообщение"))
                            }
                            CardExcerpt(value: message, lines: 5, webLinks: true)
                                .lineSpacing(2).tint(theme.color(.accent))
                        }
                    }
                    if hasCommands { commands(limit: 5) }
                }
            case .files: files
            case .prompts: prompts
            case .log:
                let highlighted = highlightedCommand
                if hasFocusedRun {
                    if let command = highlighted {
                        let rerun = focusedRerun != nil
                        VStack(alignment: .leading, spacing: 5) {
                            Label(rerun ? Loc.t("Rerun passed after the edit", "Повтор прошёл после правки")
                                        : Loc.t("Passed before the edit", "Тест прошёл до правки"),
                                  systemImage: rerun ? "arrow.clockwise.circle" : "clock.arrow.circlepath")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(rerun ? Ink.working : Ink.waiting)
                            commandRow(command).padding(.horizontal, 9).background(shape.fill(Ink.inset))
                            let folder = detail.meta.cwd ?? cwd
                            if let draft = focusedRerun?.coveragePrompt(in: detail, cwd: folder)
                                ?? focusedTest?.recheckPrompt(in: detail, cwd: folder) {
                                HStack {
                                    heading(rerun ? Loc.t("Check coverage", "Проверить покрытие")
                                                  : Loc.t("Recheck prompt", "Запрос на перепроверку"))
                                    Spacer()
                                    CardCopyButton(value: draft, label: Loc.t("Copy recheck prompt", "Скопировать запрос на перепроверку"))
                                }
                                Text(.init(draft)).font(.system(size: 12)).foregroundStyle(Ink.text)
                                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).lineSpacing(2)
                            }
                        }
                    } else {
                        CardNotice(icon: "clock", text: Loc.t("This test is outside the visible log.",
                                                             "Этого теста уже нет в видимой части журнала."))
                    }
                }
                if hasErrors { errors }
                if hasCommands { commands(limit: 30, excluding: highlighted) }
                if !hasErrors && !hasCommands && !hasFocusedRun {
                    CardNotice(icon: "terminal", text: emptyLog)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyLog: String {
        switch (blocks.contains(.commands), blocks.contains(.errors)) {
        case (true, true): Loc.t("No commands or errors yet", "Команд и ошибок пока нет")
        case (true, false): Loc.t("No commands yet", "Команд пока нет")
        case (false, true): Loc.t("No errors yet", "Ошибок пока нет")
        case (false, false): Loc.t("Commands and errors are hidden in settings", "Команды и ошибки скрыты в настройках")
        }
    }

    @ViewBuilder private var plan: some View {
        let items = CardContent.plan(detail, tab: tab)
        if !detail.plan.isEmpty {
            let done = detail.plan.filter { $0.status == .done }.count
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    heading(Loc.t("Plan", "План"))
                    Spacer()
                    Text(Loc.t("\(done) of \(detail.plan.count) done", "Готово \(done) из \(detail.plan.count)"))
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(Ink.secondary)
                }
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    let active = item.status == .active
                    let status = item.status == .done ? SettingsText.name("done") :
                        active ? Loc.t("In progress", "В работе") : Loc.t("To do", "В плане")
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: item.status == .done ? "checkmark.circle.fill" : active ? "circle.inset.filled" : "circle")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(item.status == .done ? Ink.working : active ? Ink.accent : Ink.secondary)
                            .accessibilityLabel(status).help(status)
                        Text(item.text).fontWeight(active ? .semibold : .regular)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }
        }
        if items.isEmpty && (tab == .remaining || (!hasCommands && message?.isEmpty != false)) {
            let empty = tab == .done ? Loc.t("No finished tasks yet", "Пока нет завершённых задач")
                : Loc.t("No open tasks", "Открытых задач нет")
            let links = tab == .done ? CardContent.relatedTabs(detail, blocks: blocks) : []
            if links.isEmpty {
                CardNotice(icon: "checklist", text: empty)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    Label(empty, systemImage: "checklist")
                        .foregroundStyle(Ink.secondary).padding(.vertical, 4)
                    ForEach(links, id: \.tab) { link in
                        Button { showTab(link.tab) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: icon(link.tab)).frame(width: 17).foregroundStyle(Ink.accent)
                                Text(SettingsText.name(link.tab.rawValue)).fontWeight(.medium)
                                Spacer()
                                Text(String(link.count)).monospacedDigit().foregroundStyle(Ink.secondary)
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.dim)
                            }
                            .padding(11).background(shape.fill(Ink.inset)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func icon(_ tab: CardTab) -> String {
        switch tab {
        case .done, .remaining: "checklist"
        case .files: "folder"
        case .log: "terminal"
        case .prompts: "text.bubble"
        }
    }

    private var fileList: (files: [FileChange], highlighted: String?) {
        guard let focusedFile, let index = detail.files.firstIndex(where: {
            WorkReading.absolutePath($0.path, cwd: detail.meta.cwd ?? cwd) == focusedFile
        }) else { return (detail.files, nil) }
        var files = detail.files
        let shared = files.remove(at: index)
        files.insert(shared, at: 0)
        return (files, shared.path)
    }

    @ViewBuilder private var files: some View {
        let (files, highlighted) = fileList
        if files.isEmpty {
            CardNotice(icon: "doc.on.doc", text: Loc.t("No changed files yet", "Изменённых файлов пока нет"))
        } else {
            HStack {
                heading(Loc.t("Changed files", "Изменённые файлы"))
                Text("\(files.count)").foregroundStyle(Ink.secondary)
                Spacer()
                if files.count > 1 {
                    delta(files.reduce(0) { $0 + $1.added }, files.reduce(0) { $0 + $1.removed })
                }
            }
            ForEach(files, id: \.path) { file in
                let path = CardFormat.path(file.path, cwd: cwd ?? detail.meta.cwd, home: FileManager.default.homeDirectoryForCurrentUser.path)
                let name = (path as NSString).lastPathComponent
                let folder = (path as NSString).deletingLastPathComponent
                HStack(spacing: 7) {
                    if highlighted == file.path {
                        Image(systemName: "doc.on.doc").foregroundStyle(Ink.waiting)
                            .accessibilityLabel(Loc.t("File from the alert", "Файл из сигнала"))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(Ink.code).lineLimit(2)
                        if !folder.isEmpty {
                            Text(folder).font(.system(size: 11)).foregroundStyle(Ink.secondary).lineLimit(1)
                        }
                    }
                    .truncationMode(.middle).help(path).textSelection(.enabled)
                    Spacer(minLength: 0)
                    delta(file.added, file.removed)
                    CardCopyButton(value: path, label: Loc.t("Copy path", "Скопировать путь"))
                }
            }
        }
    }

    private func delta(_ added: Int, _ removed: Int) -> some View {
        HStack(spacing: 6) {
            Text("+\(added)").foregroundStyle(Ink.working)
            Text("−\(removed)").foregroundStyle(Ink.error)
        }
        .font(.system(size: 11.5, weight: .medium, design: .monospaced)).fixedSize()
    }

    private var errors: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(Loc.t("Errors and repeats", "Ошибки и повторы"))
            ForEach(detail.errors, id: \.text) { error in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.error).accessibilityHidden(true)
                    CardExcerpt(value: error.text)
                    if error.count > 1 {
                        Text("×\(error.count)").monospacedDigit().fixedSize().foregroundStyle(Ink.error)
                    }
                    CardCopyButton(value: error.text, label: Loc.t("Copy error", "Скопировать ошибку"))
                        .padding(.vertical, -4)
                }
                .padding(10)
                .background(shape.fill(Ink.errorBg))
            }
        }
    }

    private var hasFocusedRun: Bool {
        tab == .log && blocks.contains(.log) && blocks.contains(.commands) && blocks.contains(.files)
            && (focusedTest != nil || focusedRerun != nil)
    }

    private var highlightedCommand: CommandRun? {
        guard hasFocusedRun else { return nil }
        if let focusedRerun { return focusedRerun.rerun?.command(in: detail) }
        return focusedTest?.command(in: detail)
    }

    @ViewBuilder private func commands(limit: Int, excluding highlighted: CommandRun? = nil) -> some View {
        let rest = CardContent.commands(detail, limit: limit).filter { $0 != highlighted }
        let recent = Self.keyed(rest) { ($0.at, $0.command) }
        if !recent.isEmpty {
            commandList(recent)
        }
    }

    private func commandList(_ recent: [(key: String, value: CommandRun)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(Loc.t("Recent commands", "Последние команды"))
            VStack(spacing: 0) {
                ForEach(recent, id: \.key) { row in
                    if row.key != recent.first?.key { Rectangle().fill(Ink.faint.opacity(0.55)).frame(height: 0.5) }
                    commandRow(row.value)
                }
            }
            .padding(.horizontal, 9)
            .background(shape.fill(Ink.inset))
            .overlay(shape.strokeBorder(Ink.faint.opacity(0.5), lineWidth: 0.5))
        }
    }

    private func commandRow(_ command: CommandRun) -> some View {
        let state = command.ok == true ? Loc.t("Succeeded", "Успешно") : command.ok == false
            ? Loc.t("Failed", "Ошибка") : Loc.t("Result unknown", "Нет результата")
        let timestamp = command.at.flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0).formatted() : nil }
        let result = [state, timestamp, command.commit].compactMap { $0 }.joined(separator: " · ")
        return HStack(alignment: .top, spacing: 7) {
            Image(systemName: command.ok == true ? "checkmark" : command.ok == false ? "xmark" : "ellipsis")
                .font(.system(size: 11, weight: .bold))
                .frame(width: 13, height: 15)
                .foregroundStyle(command.ok == true ? Ink.working : command.ok == false ? Ink.error : Ink.secondary)
                .accessibilityLabel(result).help(result)
            CardExcerpt(value: command.command)
                .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.code)
            if command.isTest {
                Text(Loc.t("test", "тест")).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Ink.secondary).fixedSize()
            }
            CardCopyButton(value: command.command, label: Loc.t("Copy command", "Скопировать команду"))
                .padding(.vertical, -4)
        }
        .padding(.vertical, 9)
    }

    @ViewBuilder private var prompts: some View {
        let prompts = CardContent.prompts(detail)
        if let start = prompts.start {
            prompt(start, title: isSubagent ? Loc.t("Task from an agent", "Задача от агента") : Loc.t("First prompt", "Первый запрос"))
        } else if prompts.later.isEmpty && !detail.promptsLimited {
            CardNotice(icon: "text.bubble", text: Loc.t("No prompts in the log yet", "Запросов в журнале пока нет"))
        } else {
            Text(Loc.t("The first prompt is too far back in the log", "Первый запрос слишком далеко в журнале"))
                .foregroundStyle(Ink.secondary)
        }
        if !prompts.later.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                heading(Loc.t("Newest first", "Сначала новые"))
                ForEach(Self.keyed(prompts.later) { ($0.at, $0.text) }, id: \.key) { prompt($0.value) }
            }
        }
        if detail.promptsLimited {
            Text(Loc.t("Only recent prompts are shown. Open the session for the full conversation.",
                       "Здесь видна часть запросов. Полная история — в чате агента."))
                .font(.system(size: 11)).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func prompt(_ prompt: UserPrompt, title: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if let title { heading(title) }
                CardTime(at: prompt.at)
                Spacer(minLength: 2)
                CardCopyButton(value: prompt.text, label: Loc.t("Copy prompt", "Скопировать запрос"))
            }
            CardExcerpt(value: prompt.text).lineSpacing(2)
        }
        .padding(.horizontal, 11).padding(.top, 5).padding(.bottom, 9)
        .background(shape.fill(Ink.accent.opacity(title == nil ? 0.08 : 0.14)))
        .overlay(alignment: .leading) { Rectangle().fill(Ink.accent).frame(width: 3) }
        .clipShape(shape)
    }

    private func heading(_ title: String) -> some View {
        Text(theme.headingPrefix + (theme.headingUppercase ? title.uppercased() : title))
            .font(theme.headingFont).foregroundStyle(Ink.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    /// Count identical entries from the oldest, so a live update leaves expanded previews open.
    private static func keyed<Value>(_ newestFirst: [Value], fields: (Value) -> (Double?, String)) -> [(key: String, value: Value)] {
        var seen: [String: Int] = [:]
        return newestFirst.reversed().map { value in
            let (at, text) = fields(value)
            let base = "\(at ?? 0)|\(text.hashValue)"
            seen[base, default: 0] += 1
            return (base + "|\(seen[base]!)", value)
        }.reversed()
    }
}
