import SwiftUI
import NotchCore

struct DenialSuggestion: Identifiable {
    let id: String
    let message: String

    init(_ title: String, _ message: String) {
        id = title
        self.message = message
    }

    static func choices(for event: HookEvent, competing: Bool) -> [Self] {
        guard event.supportsDenialNote else { return [] }
        let explain = Self(Loc.t("Explain first", "Сначала объясни"),
            Loc.t("Explain why this is needed and what will change. Wait for my answer.",
                  "Объясни, зачем это нужно и что изменится. Дождись моего ответа."))
        if event.proposedChange != nil {
            let narrow = Self(Loc.t("Smaller change", "Сузить правку"),
                Loc.t("Keep only the changes needed for this task. Leave the surrounding code as it is.",
                      "Оставь только изменения для этой задачи. Соседний код не трогай."))
            if competing {
                let split = Self(Loc.t("Split the work", "Разделить задачу"),
                    Loc.t("Leave this file to the other agent. Check the dependencies and tell me what still needs work.",
                          "Оставь этот файл другому агенту. Проверь зависимости и скажи, что ещё нужно сделать."))
                return [split, narrow]
            }
            return [narrow, explain]
        }
        switch event.tool?.lowercased() {
        case "bash", "shell", "shell_command", "exec_command", "powershell":
            let inspect = Self(Loc.t("Read only", "Только чтение"),
                Loc.t("Inspect the current state without making changes. Show me what you find.",
                      "Проверь текущее состояние без изменений и покажи результат."))
            return [inspect, explain]
        default:
            return [explain, Self(Loc.t("Another way", "Другой способ"),
                Loc.t("Suggest a way to finish the task without this permission.",
                      "Предложи, как закончить задачу без этого разрешения."))]
        }
    }
}

/// This view lives only as long as a single inspected request. Leaving it discards the draft.
struct DenialEditor: View {
    let store: Store
    let model: DeskState
    let ask: PendingAsk
    let recipient: String
    @State private var note = ""
    @State private var suggested: String?
    @FocusState private var editing: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let decision = ask.event.denial(with: note)
        let invalid = decision == nil && !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let vendor = ask.event.vendor.title
        let target = recipient.isEmpty || recipient == vendor ? vendor : vendor + " · " + recipient
        let frame = RoundedRectangle(cornerRadius: min(theme.pillRadius, 6), style: theme.cornerStyle)
        let hint = Loc.t("What should the agent change?", "Что стоит изменить?")
        VStack(alignment: .leading, spacing: 8) {
            Text(Loc.t("Note for \(target)", "Пояснение для \(target)"))
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Ink.strong)
                .lineLimit(1).truncationMode(.middle)
            let suggestions = DenialSuggestion.choices(for: ask.event, competing: store.relatedEdit(for: ask)?.request != nil)
            HStack(spacing: 7) {
                ForEach(suggestions) { choice in
                    Button(choice.id) {
                        guard note.isEmpty || note == suggested else { return }
                        note = choice.message
                        suggested = choice.message
                        editing = true
                    }
                    .buttonStyle(Pill(primary: false)).help(choice.message)
                    .disabled(!note.isEmpty && note != suggested)
                    .accessibilityAddTraits(note == choice.message ? .isSelected : [])
                }
            }
            TextField(hint, text: $note, prompt: Text(hint).foregroundColor(theme.color(.secondary)), axis: .vertical)
                .lineLimit(1...4).textFieldStyle(.plain).focused($editing)
                .font(.system(size: 13)).foregroundStyle(Ink.strong)
                .padding(8)
                .background(Ink.option, in: frame)
                .overlay(frame.strokeBorder(theme.color(editing ? .accent : .secondary), lineWidth: editing ? 1.5 : 1)
                    .allowsHitTesting(false))
            if invalid {
                Text(Loc.t("Shorten the note or remove invalid characters.", "Сократите текст или уберите недопустимые символы."))
                    .font(.system(size: 11.5)).foregroundStyle(Ink.waiting)
            }
            HStack(spacing: 10) {
                Button(Loc.t("Cancel", "Отмена")) { model.explaining = false }.buttonStyle(Pill(primary: false))
                Spacer()
                Button(Loc.t("Send denial", "Отправить отказ")) {
                    guard model.explaining, model.inspection == .request(DeskRequestID(ask)),
                          let choice = ask.event.denial(with: note) else { return }
                    store.decide(ask, choice)
                }
                .buttonStyle(Pill(primary: decision != nil)).disabled(decision == nil)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12).background(Ink.inset)
        // Wait for AppKit to attach this field to the shared panel field editor.
        .onAppear { DispatchQueue.main.async { editing = true } }
        .onDisappear {
            // The terminal can answer while the editor is open. Release the keyboard
            // even when that answer produced no local receipt.
            if model.inspection == .request(DeskRequestID(ask)) { model.explaining = false }
        }
    }
}
