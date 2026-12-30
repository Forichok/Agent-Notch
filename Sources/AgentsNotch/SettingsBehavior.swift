import AppKit
import SwiftUI
import NotchCore

struct SettingsRequests: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.answerFromNotch) { SettingsLabel(SettingsText.answer, hint: SettingsText.answerHelp) }
                    .toggleStyle(.switch)
                Toggle(SettingsText.openRequest, isOn: $settings.behavior.openOnRequest).toggleStyle(.switch)
            }
            Section {
                Toggle(isOn: $settings.workAlerts) {
                    SettingsLabel(SettingsText.workAlerts, hint: Loc.t(
                        "Checks this Mac for overlapping edits, changes after tests, repeated failures, long pauses and low resources.",
                        "На этом Mac отмечает правки после тестов, запросы к одному файлу, повторные сбои, долгие паузы и нехватку ресурсов."))
                }.toggleStyle(.switch).id(SettingsText.workAlerts)
            }
            SettingsShortcuts(settings: settings)
        }
    }
}

/// Hidden projects belong to «Подключение»: they decide what the app reads at all.
struct SettingsHiddenProjects: View {
    @ObservedObject var settings: AppSettings
    @State private var project = ""

    var body: some View {
        Section {
            if settings.behavior.hiddenProjects.isEmpty {
                Text(SettingsText.emptyHidden).foregroundStyle(.secondary)
            }
            ForEach(settings.behavior.hiddenProjects, id: \.self) { path in
                HStack {
                    Text(path).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    Button(SettingsText.remove) { settings.behavior.hiddenProjects.removeAll { $0 == path } }
                }
            }
            HStack {
                TextField(SettingsText.projectPath, text: $project, prompt: Text(SettingsText.projectPath)).labelsHidden()
                Button(SettingsText.add) {
                    let path = project.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !path.isEmpty, !settings.behavior.hiddenProjects.contains(path) { settings.behavior.hiddenProjects.append(path) }
                    project = ""
                }.disabled(project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            SettingsLabel(SettingsText.hidden, hint: SettingsText.hiddenHelp)
        }
    }
}
