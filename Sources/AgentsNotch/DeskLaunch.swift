import AppKit
import SwiftUI
import NotchCore

/// Only offer installed clients from standard tool locations. Never resolve a program from a project.
enum DeskLauncher {
    static func executable(_ vendor: Vendor) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let paths = [home.appendingPathComponent(".local/bin").path, "/opt/homebrew/bin", "/usr/local/bin"]
        let name = vendor == .glm ? "zcode" : vendor.rawValue
        for path in paths {
            let url = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path),
               (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true ||
                (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                return url
            }
        }
        return nil
    }

    static func script(executable: URL, folder: URL) -> String {
        func literal(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return """
        #!/bin/sh
        /bin/rm -- "$0"
        /bin/rmdir -- "$(/usr/bin/dirname "$0")"
        unset CDPATH
        cd \(literal(folder.path)) || exit 1
        exec \(literal(executable.path))
        """
    }

    @MainActor static func open(_ vendor: Vendor, in folder: URL) async throws {
        guard let executable = executable(vendor),
              let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal"),
              folder.isFileURL, (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            throw CocoaError(.fileNoSuchFile)
        }
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("AgentNotch-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let runner = directory.appendingPathComponent("Start \(vendor.title).command")
        do {
            try Data(script(executable: executable, folder: folder).utf8).write(to: runner, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runner.path)
            _ = try await NSWorkspace.shared.open([runner], withApplicationAt: terminal, configuration: .init())
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
        Task {
            try? await Task.sleep(for: .seconds(90))
            try? fm.removeItem(at: directory)
        }
    }
}

struct DeskLaunch: View {
    let projects: [ProjectNode]
    let back: () -> Void
    let close: () -> Void
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme
    @State private var directory: URL?
    @State private var vendor: Vendor?
    @State private var error: String?
    @State private var launching = false
    private var folders: [String] {
        Array(Set(projects.flatMap(\.all).compactMap(\.cwd).filter { $0.hasPrefix("/") })).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Button(action: back) {
                Label(Loc.t("Back to search", "К поиску"), systemImage: "chevron.left").foregroundStyle(Ink.secondary)
            }.buttonStyle(.plain)
            Text(Loc.t("New agent", "Новый агент"))
                .font(.system(size: 23, weight: .semibold, design: theme.design)).foregroundStyle(Ink.strong)
            HStack(spacing: 9) {
                ForEach(Vendor.allCases, id: \.self) { option in
                    let available = DeskLauncher.executable(option) != nil
                    let selected = option == vendor
                    Button { vendor = option } label: {
                        VStack(spacing: 7) {
                            ResolvedVendorMark(vendor: option, state: .working, isLight: false, size: 22)
                            Text(option == .glm ? "ZCode" : option.title).fontWeight(.semibold).foregroundStyle(Ink.strong)
                            Text(available ? (selected ? Loc.t("Selected", "Выбран") : Loc.t("Available", "Доступен"))
                                 : Loc.t("CLI not found", "CLI не найден"))
                                .font(.system(size: 11)).foregroundStyle(selected ? Ink.accent : Ink.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 94)
                        .background(selected ? Ink.optionOn : Ink.option,
                                    in: RoundedRectangle(cornerRadius: min(theme.radius, 9)))
                    }
                    .buttonStyle(.plain).disabled(!available)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(Loc.t("Working folder", "Рабочая папка")).fontWeight(.semibold).foregroundStyle(Ink.strong)
                HStack {
                    Menu {
                        ForEach(folders, id: \.self) { path in
                            Button((path as NSString).abbreviatingWithTildeInPath) { directory = URL(fileURLWithPath: path, isDirectory: true) }
                        }
                    } label: {
                        Text(directory.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? Loc.t("Choose a project", "Выберите проект"))
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(folders.isEmpty)
                    Button(Loc.t("Browse…", "Обзор…")) {
                        let dialog = NSOpenPanel()
                        dialog.canChooseFiles = false
                        dialog.canChooseDirectories = true
                        dialog.allowsMultipleSelection = false
                        if let window = NSApp.keyWindow {
                            dialog.beginSheetModal(for: window) { answer in
                                if answer == .OK { directory = dialog.url }
                            }
                        }
                    }.buttonStyle(Pill(primary: false))
                }
            }
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(Ink.error) }
            Spacer(minLength: 0)
            Text(vendor == nil
                 ? Loc.t("Install the Codex, Claude Code or ZCode CLI to start an agent here.",
                         "Для запуска установите Codex, Claude Code или ZCode с командной строкой.")
                 : Loc.t("Enter your task in the Terminal window that opens.",
                         "Задачу можно будет ввести в открывшемся окне Терминала."))
                .font(.system(size: 12)).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button {
                    guard let directory, let vendor else { return }
                    launching = true
                    error = nil
                    Task {
                        defer { launching = false }
                        do { try await DeskLauncher.open(vendor, in: directory); close() }
                        catch { self.error = error.localizedDescription }
                    }
                } label: {
                    Label(Loc.t("Open in Terminal", "Открыть в Терминале"), systemImage: "terminal").padding(5)
                }
                .buttonStyle(Pill(primary: true)).disabled(launching || vendor == nil || directory == nil)
                .opacity(launching || vendor == nil || directory == nil ? 0.48 : 1)
            }
        }
        .padding(24)
        .onAppear {
            let available = Vendor.allCases.filter { DeskLauncher.executable($0) != nil }
            vendor = available.contains(.codex) ? .codex : available.first
            if folders.count == 1, let path = folders.first { directory = URL(fileURLWithPath: path, isDirectory: true) }
        }
    }
}
