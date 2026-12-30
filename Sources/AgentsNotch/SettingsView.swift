import AppKit
import Combine
import SwiftUI
import NotchCore

/// A menu bar app has no File menu to route the standard Close Window shortcut.
final class SettingsHostWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, !event.isARepeat, event.characters?.lowercased() == "w",
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              attachedSheet == nil else { return super.performKeyEquivalent(with: event) }
        performClose(nil)
        return true
    }
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    /// Opens a section in a window that may already be on screen.
    static let route = PassthroughSubject<SettingsSection, Never>()
    private var window: NSWindow?
    private let activity = SurfaceActivity()

    func open(_ section: SettingsSection) {
        guard !AppSettings.shared.presentationMode else { return }
        show()
        DispatchQueue.main.async { Self.route.send(section) }
    }

    @objc func show() {
        guard !AppSettings.shared.presentationMode else { return }
        if window == nil {
            let window = SettingsHostWindow(contentRect: NSRect(origin: .zero, size: SettingsView.size),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = SettingsText.title
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            let content = ActiveSurface(activity: activity) { SettingsView().environmentObject(AppSettings.shared) }
            let host = NSHostingView(rootView: content)
            // The window sets its own minimum size. Animations need no new sizing constraints.
            host.sizingOptions = []
            window.contentView = host
            window.minSize = NSSize(width: 720, height: 560)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        let wasVisible = window?.isVisible ?? false
        window?.makeKeyAndOrderFront(nil)
        updateActivity()
        if !wasVisible { SoundPlayer.shared.play(.settingsOpened) }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { updateActivity() }

    func conceal() {
        window?.attachedSheet?.orderOut(nil)
        window?.orderOut(nil)
        activity.setActive(false)
    }

    private func updateActivity() {
        guard let window else { return }
        activity.setActive(window.isVisible && window.occlusionState.contains(.visible))
    }

    func windowWillClose(_ notification: Notification) {
        MobileSharing.shared.closeSettings()
        activity.setActive(false)
        SoundPlayer.shared.play(.settingsClosed)
    }
}

/// System Settings layout with a sidebar and grouped forms.
struct SettingsView: View {
    nonisolated static let size = NSSize(width: 880, height: 690)
    @EnvironmentObject private var settings: AppSettings
    @State var selection: SettingsSection = .appearance
    @State private var query = ""
    @State private var searchAnchor: String?
    /// Snapshots pass an isolated vault; the app shows the real one.
    var prompts: PromptStore = .shared
    var skills: SkillStore = .shared

    init(selection: SettingsSection = .appearance, searchAnchor: String? = nil, prompts: PromptStore? = nil, skills: SkillStore? = nil) {
        _selection = State(initialValue: selection)
        _searchAnchor = State(initialValue: searchAnchor)
        self.prompts = prompts ?? .shared
        self.skills = skills ?? .shared
    }

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(selection: selection, query: $query) { section, term in
                if let term {
                    searchAnchor = term
                    if section == .vault {
                        if term == SkillText.tab { prompts.tab = .skills }
                        if term == PromptText.stats { prompts.tab = .stats }
                        if [PromptText.library, PromptText.restore, PromptText.clipboard].contains(term) { prompts.tab = .library }
                    }
                } else { searchAnchor = nil }
                if selection != section {
                    selection = section
                    SoundPlayer.shared.play(.settingsSectionChanged, settings: settings)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(selection.title).font(.system(size: 23, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(selection.summary).font(.callout).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 29).padding(.top, 22).padding(.bottom, 11)
                Group {
                    switch selection {
                    case .appearance: SettingsAppearance(settings: settings, searchAnchor: searchAnchor)
                    case .list: SettingsListSection(settings: settings)
                    case .requests: SettingsRequests(settings: settings)
                    case .sounds: SettingsSounds(settings: settings, searchAnchor: searchAnchor)
                    case .vault: SettingsPrompts(settings: settings, prompts: prompts, skills: skills)
                    case .limits: SettingsLimits(settings: settings)
                    case .house: SettingsHouse(settings: settings)
                    case .connection: SettingsConnection(settings: settings)
                    case .general: SettingsGeneral(settings: settings)
                    }
                }
                .formStyle(.grouped).scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 720, minHeight: 560)
        .onChange(of: query) { _, query in if !query.isEmpty { searchAnchor = nil } }
        .onReceive(SettingsWindow.route) { section in
            query = ""
            searchAnchor = nil
            selection = section
        }
    }
}

/// A row title with one grey line of explanation under it.
struct SettingsLabel: View {
    let title: String
    var hint: String?
    init(_ title: String, hint: String? = nil) { self.title = title; self.hint = hint }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let hint { Text(hint).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct SettingsChoice<Choice: RawRepresentable & Hashable & CaseIterable>: View where Choice.RawValue == String {
    let title: String
    var hint: String?
    @Binding var value: Choice
    var only: [Choice]?
    var body: some View {
        Picker(selection: $value) {
            ForEach(only ?? Array(Choice.allCases), id: \.self) { choice in Text(SettingsText.name(choice.rawValue)).tag(choice) }
        } label: { SettingsLabel(title, hint: hint) }
    }
}

struct SettingsOrderEditor<P: RawRepresentable & Codable & Hashable & CaseIterable>: View where P.RawValue == String {
    @Binding var parts: [DisplayPart<P>]
    var body: some View {
        VStack(spacing: 9) {
            ForEach(Array(parts.enumerated()), id: \.element.id) { i, item in
                HStack {
                    Toggle(SettingsText.name(item.part.rawValue), isOn: Binding(
                        get: { parts.first { $0.part == item.part }?.enabled ?? false },
                        set: { value in
                            if let index = parts.firstIndex(where: { $0.part == item.part }) { parts[index].enabled = value }
                        }))
                    Spacer()
                    Button { parts = DisplayOrder.move(parts, from: i, to: i - 1) } label: { Image(systemName: "chevron.up") }
                        .disabled(i == 0).accessibilityLabel(SettingsText.moveUp)
                    Button { parts = DisplayOrder.move(parts, from: i, to: i + 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(i == parts.count - 1).accessibilityLabel(SettingsText.moveDown)
                }
            }
        }.controlSize(.small)
    }
}

/// «Порядок…» opens this sheet over the section.
struct SettingsOrderSheet<P: RawRepresentable & Codable & Hashable & CaseIterable>: View where P.RawValue == String {
    let title: String
    @Binding var parts: [DisplayPart<P>]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            Text(SettingsText.orderHelp).font(.caption).foregroundStyle(.secondary)
            SettingsOrderEditor(parts: $parts)
            HStack { Spacer(); Button(SettingsText.doneButton) { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 340)
    }
}
