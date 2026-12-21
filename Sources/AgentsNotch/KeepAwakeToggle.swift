import SwiftUI
import NotchCore

struct KeepAwakeToggle: View {
    @ObservedObject var model: KeepAwakeModel = .shared
    @Environment(\.theme) private var theme

    private var active: Bool { model.enabled == true }
    private var activeInk: Ink { theme.scheme == .light ? Ink.strong : Ink.accent }
    private var status: String {
        if model.busy { return Loc.t("Changing…", "Изменение…") }
        return model.enabled.map { $0 ? Loc.t("On", "Включён") : Loc.t("Off", "Выключен") }
            ?? Loc.t("Unknown", "Недоступен")
    }

    var body: some View {
        HStack(spacing: 4) {
            if model.busy {
                ProgressView().controlSize(.mini).frame(width: 14)
            } else {
                Image(systemName: model.enabled == nil ? "exclamationmark.triangle" : "cup.and.saucer.fill")
                    .foregroundStyle(active ? activeInk : Ink.dim)
            }
            Toggle(isOn: Binding(
                get: { model.enabled == true },
                set: { requested in Task { await model.setEnabled(requested) } }
            )) {
                Text(Loc.t("Keep awake", "Без сна")).fontWeight(.medium)
                    .foregroundStyle(active ? activeInk : Ink.secondary)
            }
            .toggleStyle(KeepAwakeSwitchStyle())
            .disabled(model.busy || model.enabled == nil)
        }
        .font(.system(size: 11, design: theme.design))
        .fixedSize()
        .help(model.enabled == nil
              ? Loc.t("Cannot read the Mac's sleep setting.", "Не удалось прочитать настройку сна Mac.")
              : Loc.t("Keep the Mac running with the lid closed. Stays on until you switch it off, even after quitting the app. For passwordless switching, open Settings → General → Keep awake.",
                      "Mac продолжает работать с закрытой крышкой. Режим действует до выключения тумблера, даже после выхода из приложения. Для работы без пароля откройте Настройки → Общие → Без сна."))
        .accessibilityLabel(Loc.t("Keep the Mac awake with the lid closed", "Работа Mac с закрытой крышкой"))
        .accessibilityValue(status)
        .onAppear { model.refresh() }
        .alert(Loc.t("Could not change sleep mode", "Не удалось изменить режим сна"), isPresented: Binding(
            get: { model.error != nil }, set: { if !$0 { model.error = nil } }
        )) {
            Button("OK") { model.error = nil }
        } message: {
            Text(KeepAwakeText.error(model.error))
        }
    }

}

private struct KeepAwakeSwitchStyle: ToggleStyle {
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 6) {
                configuration.label
                Capsule()
                    .fill(configuration.isOn ? theme.color(.accent) : theme.color(.faint))
                    .frame(width: 28, height: 16)
                    .overlay {
                        Circle()
                            .fill(configuration.isOn ? Color(white: 0.08) : theme.color(.secondary))
                            .frame(width: 12, height: 12)
                            .offset(x: configuration.isOn ? 6 : -6)
                    }
            }
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}
