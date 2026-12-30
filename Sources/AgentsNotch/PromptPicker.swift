import AppKit
import SwiftUI
import NotchCore

@MainActor
final class PromptPickerModel: ObservableObject {
    enum Mode: CaseIterable { case prompts, skills }
    @Published var mode: Mode = .prompts { didSet { if mode != oldValue { resetSelection() } } }
    @Published var query = "" { didSet { if query != oldValue { resetSelection() } } }
    @Published var selected = 0
    @Published var trusted = AXIsProcessTrusted()
    @Published var previewExpanded = false
    /// The agent whose app is in front: its skills go first among equally used ones.
    var prefer: Vendor?
    var targetName: String?
    private(set) var selectedByPointer = false
    private var selectedID: PickerItem.ID?

    func resetSelection() {
        selectedByPointer = false
        selectedID = nil
        selected = 0
    }

    func selection(in items: [PickerItem]) -> Int {
        if let selectedID, let index = items.firstIndex(where: { $0.id == selectedID }) { return index }
        return min(selected, max(items.count - 1, 0))
    }

    func select(_ index: Int, in items: [PickerItem], byPointer: Bool = false) {
        guard items.indices.contains(index) else { return }
        selectedByPointer = byPointer
        selectedID = items[index].id
        selected = index
    }
}

/// One row of the picker: a saved prompt, or a skill whose call gets pasted.
struct PickerItem: Identifiable {
    enum Kind { case prompt(PromptSnippet), skill(InstalledSkill) }
    let kind: Kind
    let uses: Int

    var id: String {
        switch kind { case .prompt(let p): p.id.uuidString; case .skill(let s): s.id }
    }
    var title: String {
        switch kind { case .prompt(let p): p.label; case .skill(let s): s.invocation }
    }
    var subtitle: String {
        switch kind {
        case .prompt(let p): p.text.split(whereSeparator: \.isNewline).joined(separator: " ")
        case .skill(let s): s.description
        }
    }
    var vendor: Vendor? {
        if case .skill(let s) = kind { return s.vendor }
        return nil
    }
    var isDisabledSkill: Bool {
        if case .skill(let s) = kind { return s.enabled == false }
        return false
    }
    var previewText: String {
        switch kind {
        case .prompt(let prompt): return prompt.text
        case .skill(let skill): return skill.description.isEmpty ? skill.invocation : skill.description
        }
    }
    /// What lands in the field: the prompt itself, or the call with a space for arguments.
    var text: String {
        switch kind { case .prompt(let p): p.text; case .skill(let s): s.invocation + " " }
    }
    @MainActor
    static func list(_ model: PromptPickerModel, prompts: PromptStore, skills: SkillStore) -> [PickerItem] {
        switch model.mode {
        case .prompts:
            let counts = Dictionary(uniqueKeysWithValues: prompts.vault.stats().map { ($0.snippet.id, $0.total) })
            return prompts.vault.ranked(query: model.query).map { PickerItem(kind: .prompt($0), uses: counts[$0.id] ?? 0) }
        case .skills:
            let words = model.query.split(whereSeparator: \.isWhitespace)
            let catalog: [InstalledSkill]
            switch words.first?.first {
            case "$": catalog = skills.skills.filter { $0.vendor == .codex }
            case "/": catalog = skills.skills.filter { $0.vendor != .codex }
            default: catalog = skills.skills
            }
            let query = words.map { word in
                word.trimmingPrefix { $0 == "/" || $0 == "$" }.replacingOccurrences(of: ":", with: " ")
            }.joined(separator: " ")
            return catalog.ranked(query: query, uses: { skills.use(of: $0).count }, prefer: model.prefer)
                .map { PickerItem(kind: .skill($0), uses: skills.use(of: $0).count) }
        }
    }
}

/// The prompt picker: a search box under the notch over whatever app is in front. ↩ pastes the prompt
/// into the field that had focus, ⌘↩ only copies it. The panel takes keys without activating the app,
/// so the frontmost app keeps its text cursor.
@MainActor
final class PromptPicker {
    static let width: CGFloat = 484
    private let store: PromptStore
    private let skills: SkillStore
    private let settings: AppSettings
    private let panel: KeyPanel
    private let model = PromptPickerModel()
    private var target: NSRunningApplication?
    private var height: CGFloat = 120
    private var keyMonitor: Any?
    private var outsideMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var trustTimer: Timer?

    init(store: PromptStore? = nil, skills: SkillStore? = nil, settings: AppSettings? = nil) {
        self.store = store ?? .shared
        self.skills = skills ?? .shared
        self.settings = settings ?? .shared
        panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.wantsKey = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
    }

    var isVisible: Bool { panel.isVisible }
    var onClose: () -> Void = {}
    func toggle() { panel.isVisible ? close() : show() }

    func show() {
        guard !settings.presentationMode, !panel.isVisible else { return }
        let front = NSWorkspace.shared.frontmostApplication
        target = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        model.query = ""
        model.resetSelection()
        model.previewExpanded = false
        model.trusted = AXIsProcessTrusted()
        model.prefer = Self.vendor(of: target)
        model.targetName = target?.localizedName
        // Keeps the list fresh for the skills tab; cheap after the first scan.
        skills.refresh()
        // A fresh view each time, so the search field takes focus again. The mode stays as it was left.
        panel.contentView = NSHostingView(rootView: PromptPickerView(
            store: store, skills: skills, model: model, theme: settings.currentTheme,
            onHeight: { [weak self] h in self?.resize(h) },
            choose: { [weak self] s, paste in self?.choose(s, paste: paste) },
            edit: { [weak self] item in self?.edit(item) },
            add: { [weak self] in self?.addPrompt() },
            dismiss: { [weak self] in self?.close() },
            grant: { [weak self] in
                self?.close()
                AppActions.shared.askAccessibility()
                AppActions.shared.openAccessibilitySettings()
            }))
        place()
        panel.makeKeyAndOrderFront(nil)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let window = event.windowNumber, code = event.keyCode, flags = event.modifierFlags
            let handled = MainActor.assumeIsolated {
                guard let self, window == self.panel.windowNumber,
                      (self.panel.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
                return self.handle(code, flags)
            }
            return handled ? nil : event
        }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        // Access granted while the picker is open hides the note without reopening it.
        if !model.trusted {
            trustTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, AXIsProcessTrusted() else { return }
                    self.model.trusted = true
                    self.trustTimer?.invalidate()
                    self.trustTimer = nil
                }
            }
        }
    }

    func close() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        onClose()
        panel.contentView = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        keyMonitor = nil
        outsideMonitor = nil
        resignObserver = nil
        trustTimer?.invalidate()
        trustTimer = nil
    }

    private var results: [PickerItem] { PickerItem.list(model, prompts: store, skills: skills) }

    static func vendor(of app: NSRunningApplication?) -> Vendor? {
        let id = app?.bundleIdentifier?.lowercased() ?? ""
        if id.contains("anthropic") { return .claude }
        if id.contains("openai") { return .codex }
        if id == "dev.zcode.app" { return .glm }
        return nil
    }

    private func handle(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags) -> Bool {
        let mods = flags.intersection([.command, .control, .option, .shift])
        switch (keyCode, mods) {
        case (53, _): close()
        case (48, []), (48, .shift): model.mode = model.mode == .prompts ? .skills : .prompts
        case (125, []), (45, .control): moveSelection(1)
        case (126, []), (35, .control): moveSelection(-1)
        case (36, []), (76, []): if let item = selectedItem { choose(item, paste: true) }
        case (36, .command), (76, .command): if let item = selectedItem { choose(item, paste: false) }
        case (45, .command): addPrompt()
        case (14, .command), (43, .command): edit(selectedItem)
        case (35, .command): if selectedItem != nil { model.previewExpanded.toggle() }
        default:
            guard mods == .command, let n = Self.digits[keyCode] else { return false }
            let items = results
            if items.indices.contains(n - 1) { choose(items[n - 1], paste: true) }
        }
        return true
    }

    private var selectedItem: PickerItem? {
        let items = results
        return items.isEmpty ? nil : items[model.selection(in: items)]
    }

    private func moveSelection(_ step: Int) {
        let items = results
        guard !items.isEmpty else { return }
        model.select(max(0, min(model.selection(in: items) + step, items.count - 1)), in: items)
    }

    private func addPrompt() {
        close()
        store.tab = .library
        store.add(text: model.query)
        SettingsWindow.shared.open(.vault)
    }

    private func edit(_ item: PickerItem?) {
        switch item?.kind {
        case .prompt(let prompt): store.editing = prompt.id
        case .skill(let skill): skills.selected = skill.id
        case nil: break
        }
        store.tab = model.mode == .skills ? .skills : .library
        close()
        SettingsWindow.shared.open(.vault)
    }

    /// ⌘1…⌘9 by physical key, so they work in any input language.
    private static let digits: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]

    /// Prompts count their insertions; skills are counted from the agent's own log once they run.
    private func choose(_ item: PickerItem, paste: Bool) {
        if case .prompt(let p) = item.kind { store.record(p.id) }
        let target = self.target
        close()
        if paste && AXIsProcessTrusted() {
            PromptPaster.paste(item.text, into: target, restore: settings.prompts.restoreClipboard)
        } else {
            PromptPaster.copy(item.text)
            target?.activate()
        }
    }

    private func resize(_ h: CGFloat) {
        height = ceil(h)
        if panel.isVisible { place() }
    }

    /// Centered under the menu bar (and so under the notch) of the screen with the pointer.
    private func place() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let f = screen?.visibleFrame else { return }
        panel.setFrame(NSRect(x: f.midX - Self.width / 2, y: f.maxY - 8 - height, width: Self.width, height: height), display: true)
    }
}

/// Pastes through the clipboard with a synthetic ⌘V, the only way that works in every app and terminal.
@MainActor
enum PromptPaster {
    static func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    static func paste(_ text: String, into app: NSRunningApplication?, restore: Bool) {
        let pb = NSPasteboard.general
        let saved = restore ? snapshot(pb) : nil
        copy(text)
        let mark = pb.changeCount
        if let app, !app.isActive { app.activate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            pressCommandV()
            guard let saved else { return }
            // Give the app time to read the clipboard; someone else may have written to it meanwhile.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                guard pb.changeCount == mark else { return }
                pb.clearContents()
                if !saved.isEmpty { pb.writeObjects(saved) }
            }
        }
    }

    private static func snapshot(_ pb: NSPasteboard) -> [NSPasteboardItem] {
        (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
    }

    private static func pressCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let v: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}

private struct PickerHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct PromptPickerView: View {
    @ObservedObject var store: PromptStore
    @ObservedObject var skills: SkillStore
    @ObservedObject var model: PromptPickerModel
    var theme: Theme = .terminal
    var onHeight: (CGFloat) -> Void = { _ in }
    var choose: (PickerItem, Bool) -> Void = { _, _ in }
    var edit: (PickerItem?) -> Void = { _ in }
    var add: () -> Void = {}
    var dismiss: () -> Void = {}
    var grant: () -> Void = {}
    @FocusState private var focused: Bool

    private static let rowHeight: CGFloat = 41
    private static let visibleRows = 7
    private let inset: CGFloat = 14

    var body: some View {
        let items = PickerItem.list(model, prompts: store, skills: skills)
        let selection = model.selection(in: items)
        let item = items.isEmpty ? nil : items[selection]
        VStack(spacing: 0) {
            header
            if let item {
                results(items, selection: selection)
                preview(item)
                if !model.trusted { accessNote }
            } else {
                emptyState
            }
            footer(item)
        }
        .padding(.horizontal, inset)
        .frame(width: PromptPicker.width)
        .themeSurface(theme)
        .themed(theme)
        .font(.system(size: 12, design: theme.design))
        .foregroundStyle(Ink.text)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { geometry in
            Color.clear.preference(key: PickerHeightKey.self, value: geometry.size.height)
        })
        .onPreferenceChange(PickerHeightKey.self) { onHeight($0) }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private var skillMode: Bool { model.mode == .skills }
    private var controlShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: min(theme.pillRadius, 12), style: theme.cornerStyle)
    }
    private var rowShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: theme.id == .terminal ? 8 : theme.rowRadius, style: theme.cornerStyle)
    }
    private var divider: some View {
        Rectangle().fill(Ink.rule).frame(height: 0.5).accessibilityHidden(true)
    }

    private var header: some View {
        HStack(spacing: 10) {
            searchField
            tabs
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var searchField: some View {
        let placeholder = skillMode ? SkillText.search : PromptText.search
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Ink.secondary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $model.query,
                      prompt: Text(placeholder).foregroundColor(theme.color(.secondary)))
                .textFieldStyle(.plain)
                .font(.system(size: 15, design: theme.design))
                .foregroundStyle(Ink.strong)
                .focused($focused)
            if !model.query.isEmpty {
                Button(action: clearSearch) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .frame(width: 20, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Ink.secondary)
                .help(PromptText.clearSearch)
                .accessibilityLabel(PromptText.clearSearch)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(controlShape.fill(Ink.inset))
        .overlay(controlShape.strokeBorder(Ink.rule, lineWidth: 0.5).allowsHitTesting(false))
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(PromptPickerModel.Mode.allCases, id: \.self) { mode in
                let active = model.mode == mode
                Button {
                    model.mode = mode
                    focused = true
                } label: {
                    Text(mode == .prompts ? PromptText.title : SkillText.tab)
                        .font(.system(size: 11.5, weight: .semibold, design: theme.design))
                        .foregroundStyle(active ? Ink.strong : Ink.secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(controlShape.fill(theme.color(.primary).opacity(active ? 0.12 : 0)))
                        .overlay(controlShape.strokeBorder(active ? Ink.primary : Ink.rule, lineWidth: active ? 0.75 : 0).allowsHitTesting(false))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(PromptText.switchTab)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            keycap("⇥", filled: false)
                .padding(.trailing, 3)
                .help(PromptText.switchTab)
        }
        .padding(3)
        .background(controlShape.fill(Ink.inset))
        .overlay(controlShape.strokeBorder(Ink.rule, lineWidth: 0.5).allowsHitTesting(false))
    }

    private func clearSearch() {
        model.query = ""
        focused = true
    }

    private func results(_ items: [PickerItem], selection: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        row(item, index: index, selected: index == selection)
                            .id(item.id)
                            .onHover { inside in
                                if inside, index != model.selection(in: items) {
                                    model.select(index, in: items, byPointer: true)
                                }
                            }
                    }
                }
            }
            .scrollIndicators(items.count > Self.visibleRows ? .automatic : .never)
            .frame(height: CGFloat(min(items.count, Self.visibleRows)) * Self.rowHeight)
            .onChange(of: items[selection].id) { _, id in
                if !model.selectedByPointer { proxy.scrollTo(id) }
            }
        }
        .padding(.bottom, 8)
    }

    private func row(_ item: PickerItem, index: Int, selected: Bool) -> some View {
        Button {
            choose(item, true)
        } label: {
            HStack(spacing: 8) {
                if let vendor = item.vendor {
                    vendorIcon(vendor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: .semibold, design: item.vendor == nil ? theme.design : .monospaced))
                        .foregroundStyle(Ink.strong)
                        .lineLimit(1)
                    let subtitle = item.isDisabledSkill ? SkillText.off : item.subtitle
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5, design: theme.design))
                            .foregroundStyle(item.isDisabledSkill ? Ink.waiting : Ink.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if item.uses > 0 {
                    Text(PromptText.uses(item.uses))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Ink.secondary)
                        .accessibilityHidden(true)
                }
                if index < 9 {
                    keycap("⌘\(index + 1)", selected: selected).frame(width: 27)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: Self.rowHeight)
            .background(rowShape.fill(selected ? AnyShapeStyle(theme.color(.primary).opacity(0.12)) : AnyShapeStyle(.clear)))
            .overlay(rowShape.strokeBorder(theme.color(.primary).opacity(selected ? 0.45 : 0), lineWidth: 0.75).allowsHitTesting(false))
            .overlay(alignment: .leading) {
                if selected {
                    Rectangle().fill(Ink.primary).frame(width: 2, height: 14).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(model.trusted ? PromptText.insert : PromptText.copy)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: Text(PromptText.copy)) { choose(item, false) }
    }

    @ViewBuilder private func vendorIcon(_ vendor: Vendor) -> some View {
        if let icon = AppIconCache.image(vendor, dark: theme.scheme == .dark) {
            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                .accessibilityLabel(SkillText.vendor(vendor))
        } else {
            Text(VendorMark.letter(vendor))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Ink.secondary)
                .frame(width: 18, height: 18)
                .background(controlShape.fill(Ink.option))
                .accessibilityLabel(SkillText.vendor(vendor))
        }
    }

    private func preview(_ item: PickerItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    model.previewExpanded.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: model.previewExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                        Text(PromptText.preview)
                            .font(.system(size: 11, weight: .semibold, design: theme.design))
                        keycap("⌘P", filled: false)
                    }
                    .foregroundStyle(Ink.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(model.previewExpanded ? PromptText.collapsePreview : PromptText.expandPreview) (⌘P)")
                .accessibilityLabel(model.previewExpanded ? PromptText.collapsePreview : PromptText.expandPreview)
                Spacer()
                if let vendor = item.vendor {
                    Text(SkillText.vendor(vendor))
                        .font(.system(size: 11, design: theme.design))
                        .foregroundStyle(Ink.secondary)
                }
            }
            if model.previewExpanded {
                ScrollView {
                    previewText(item)
                        .textSelection(.enabled)
                        .padding(.trailing, 8)
                }
                .frame(height: 106)
                .id(item.id)
            } else {
                previewText(item).lineLimit(2, reservesSpace: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(controlShape.fill(Ink.inset))
        .overlay(controlShape.strokeBorder(Ink.rule, lineWidth: 0.5).allowsHitTesting(false))
        .padding(.bottom, 8)
    }

    private func previewText(_ item: PickerItem) -> some View {
        Text(item.previewText.isEmpty ? PromptText.emptyBody : item.previewText)
            .font(.system(size: 11.5, design: theme.design))
            .foregroundStyle(item.previewText.isEmpty ? Ink.secondary : Ink.text)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        let noPrompts = !skillMode && store.vault.snippets.isEmpty
        let noSkills = skillMode && skills.skills.isEmpty
        let scanning = noSkills && skills.scanning
        return VStack(spacing: 7) {
            if scanning {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: noPrompts ? "text.quote" : noSkills ? "wand.and.stars" : "magnifyingglass")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Ink.secondary)
                    .accessibilityHidden(true)
            }
            Text(scanning ? SkillText.scanning : noSkills ? SkillText.noneHere : noPrompts ? PromptText.empty : PromptText.nothingFound)
                .font(.system(size: 13, weight: .semibold, design: theme.design))
                .foregroundStyle(Ink.strong)
            if noPrompts || (noSkills && !scanning) {
                Text(noPrompts ? PromptText.emptyHint : SkillText.none)
                    .foregroundStyle(Ink.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            if noPrompts {
                actionButton(PromptText.add, key: "⌘N", primary: true, action: add)
            } else if !model.query.isEmpty, !scanning {
                actionButton(PromptText.clearSearch, action: clearSearch)
            }
        }
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
    }

    private var accessNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised")
                .foregroundStyle(Ink.waiting)
                .accessibilityHidden(true)
            Text(PromptText.needsAccess)
                .foregroundStyle(Ink.text)
                .font(.system(size: 11, design: theme.design))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            actionButton(PromptText.grant, action: grant)
                .help(PromptText.accessHelp)
        }
        .padding(8)
        .background(controlShape.fill(Ink.waitingBg))
        .padding(.bottom, 8)
    }

    private func footer(_ item: PickerItem?) -> some View {
        VStack(spacing: 0) {
            divider
            HStack(spacing: 7) {
                actionButton(PromptText.close, key: "Esc", keyOnly: true, action: dismiss)
                if let item {
                    actionButton(skillMode ? PromptText.details : PromptText.edit, key: "⌘E") { edit(item) }
                    if !skillMode {
                        actionButton(PromptText.add, icon: "plus", action: add)
                            .help("\(PromptText.add) (⌘N)")
                    }
                    Spacer(minLength: 0)
                    actionButton(PromptText.copy, key: model.trusted ? "⌘↩" : "↩", primary: !model.trusted) {
                        choose(item, false)
                    }
                    if model.trusted {
                        actionButton(PromptText.insert, key: "↩", primary: true) { choose(item, true) }
                            .help(model.targetName.map(PromptText.insertInto) ?? PromptText.insert)
                    }
                } else {
                    Spacer()
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
    }

    private func actionButton(_ title: String, key: String? = nil, icon: String? = nil, primary: Bool = false,
                              keyOnly: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 11.5, weight: .semibold)).frame(width: 12)
                } else if !keyOnly {
                    Text(title).font(.system(size: 11.5, weight: .semibold, design: theme.design))
                }
                if let key {
                    Text(key).font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .opacity(primary ? 0.85 : 1)
                }
            }
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(primary && theme.id == .synthwave ? AnyShapeStyle(Color.black) : AnyShapeStyle(primary ? Ink.primaryText : Ink.text))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(controlShape.fill(primary ? Ink.primary : Ink.option))
            .overlay(controlShape.strokeBorder(primary ? Ink.primary : Ink.rule, lineWidth: 0.5).allowsHitTesting(false))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }

    private func keycap(_ key: String, selected: Bool = false, filled: Bool = true) -> some View {
        Text(key)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(selected ? Ink.strong : Ink.secondary)
            .padding(.horizontal, 3)
            .frame(minHeight: 17)
            .background(controlShape.fill(filled ? Ink.option : Ink.inset))
            .accessibilityHidden(true)
    }
}
