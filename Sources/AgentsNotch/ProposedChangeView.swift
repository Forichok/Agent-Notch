import SwiftUI
import NotchCore

/// Only the fragments supplied by the pending tool call. No filesystem access or Markdown parsing.
struct ProposedChangeView: View {
    let change: ProposedChange
    let previewSmallEdits: Bool
    var comparing = false
    @Environment(\.theme) private var theme
    @State private var expanded: Bool?

    private var short: Bool {
        guard previewSmallEdits else { return false }
        let text: String
        switch change {
        case .replace(_, let edits) where edits.count == 1: text = edits[0].old + "\n" + edits[0].new
        case .write(_, let body), .patch(let body, _): text = body
        default: return false
        }
        return text.utf8.count <= 360 && text.filter(\.isNewline).count < 7
    }

    private var title: String {
        switch change {
        case .replace(_, let edits):
            if edits.count > 1 { return Loc.t("Replacements · \(edits.count)", "Замены · \(edits.count)") }
            return edits.first?.replaceAll == true ? Loc.t("Replace every match", "Заменить все совпадения")
                                                    : Loc.t("Proposed replacement", "Замена фрагмента")
        case .write(_, let content):
            return content.isEmpty ? Loc.t("Write an empty file", "Записать пустой файл")
                                   : Loc.t("New file contents", "Новое содержимое файла")
        case .patch(_, let files):
            let deleted = files.filter { if case .delete = $0 { return true }; return false }.count
            let count = Loc.t("Files in patch · \(files.count)", "Файлов в патче · \(files.count)")
            return deleted > 0 ? count + Loc.t(" · \(deleted) to delete", " · к удалению \(deleted)") : count
        case .incomplete:
            return Loc.t("Preview unavailable", "Нет предпросмотра")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if case let .incomplete(reason) = change {
                Label(reason == .tooLarge
                      ? Loc.t("Large change. Review it in the agent window.", "Большая правка. Проверьте её в окне агента.")
                      : Loc.t("Can't show this change. Review it in the agent window.", "Не удалось показать правку. Проверьте её в окне агента."),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Ink.waiting).fixedSize(horizontal: false, vertical: true)
            } else if comparing {
                Label(title, systemImage: "doc.on.doc").foregroundStyle(Ink.secondary)
                contents
            } else {
                let shown = expanded ?? short
                Button { expanded = !shown } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text.magnifyingglass")
                        Text(title).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 3)
                        Image(systemName: shown ? "chevron.up" : "chevron.down")
                    }
                    .contentShape(Rectangle()).frame(minHeight: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Ink.secondary)
                .accessibilityLabel(title)
                .accessibilityValue(shown ? Loc.t("Expanded", "Раскрыто") : Loc.t("Collapsed", "Свёрнуто"))
                if shown { contents }
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
    }

    @ViewBuilder private var contents: some View {
        switch change {
        case .replace(_, let edits):
            ForEach(edits.indices, id: \.self) { i in
                let edit = edits[i]
                if edits.count > 1 {
                    Text("\(i + 1)/\(edits.count)" + (edit.replaceAll ? Loc.t(" · All matches", " · Все совпадения") : ""))
                        .foregroundStyle(Ink.secondary).monospacedDigit()
                }
                fragment(edit.old, marker: "−", ink: .error, label: Loc.t("Before", "Было"))
                fragment(edit.new, marker: "+", ink: .working, label: Loc.t("After", "Станет"))
            }
        case .write(_, let content):
            fragment(content, marker: nil, ink: .code, label: title)
        case .patch(let text, _):
            fragment(text, marker: nil, ink: .code, label: title, patch: true)
        case .incomplete:
            EmptyView()
        }
    }

    /// Keep a single selectable string, including the original line breaks and patch headers.
    static func markedPatch(_ text: String, theme: Theme) -> AttributedString {
        var result = AttributedString()
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let end = line.endIndex == text.endIndex ? text.endIndex : text.index(after: line.endIndex)
            var row = AttributedString(text[line.startIndex..<end])
            if line.hasPrefix("+") || line.hasPrefix("-") || line.hasPrefix("*** Delete File: ") {
                let role: InkRole = line.hasPrefix("+") ? .working : .error
                row.backgroundColor = Theme.of(theme.id).color(role).opacity(0.18)
            } else if line.hasPrefix("*** ") || line.hasPrefix("@@") {
                row.foregroundColor = theme.color(.secondary)
            }
            result += row
        }
        return result
    }

    private func fragment(_ text: String, marker: String?, ink: InkRole, label: String, patch: Bool = false) -> some View {
        let color = theme.color(ink)
        let fill = Theme.of(theme.id).color(ink)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let marker {
                Text(marker).fontWeight(.bold).foregroundStyle(color).accessibilityLabel(label)
            }
            if text.isEmpty {
                Text(Loc.t("Empty", "Пусто")).italic().foregroundStyle(Ink.secondary)
            } else if patch {
                Text(Self.markedPatch(text, theme: theme)).textSelection(.enabled).foregroundStyle(Ink.strong)
            } else {
                Text(verbatim: text).textSelection(.enabled).foregroundStyle(Ink.strong)
            }
        }
        .font(.system(size: 11.5, design: .monospaced)).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(fill.opacity(0.10), in: RoundedRectangle(cornerRadius: min(theme.pillRadius, 5)))
    }
}
