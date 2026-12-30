import AppKit
import SwiftUI
import NotchCore

struct IslandAnchor: Equatable {
    let screen: NSRect
    let top: CGFloat
    let center: CGFloat
    let bridge: CGFloat

    func frame(for size: NSSize) -> NSRect {
        let x = min(max(center - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        return NSRect(x: x.rounded(), y: top - size.height, width: size.width, height: size.height)
    }
}

/// One surface. A finish takes precedence over a preview, and a click on the wing cancels both.
@MainActor
final class IslandPanel {
    private let panel: KeyPanel = {
        let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        return panel
    }()

    @Observable fileprivate final class Reveal { var expanded = false }
    private let reveal = Reveal()
    private var dwell: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var anchor: IslandAnchor?
    private var summary: IslandSummary?
    private(set) var isFinishing = false
    private(set) var reminder: AttentionReminder?

    private let reduceMotion: () -> Bool

    init(reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.reduceMotion = reduceMotion
    }

    var isPreviewing: Bool { summary != nil }
    var isReporting: Bool { isFinishing || reminder != nil }

    func hover(_ inside: Bool, onDwell: @escaping () -> Void) {
        dwell?.cancel()
        guard !isReporting else { return }
        guard inside else {
            if isPreviewing { retract() }
            return
        }
        dwell = Task {
            try? await Task.sleep(for: .milliseconds(380), tolerance: .milliseconds(10))
            guard !Task.isCancelled else { return }
            onDwell()
        }
    }

    func preview(_ value: IslandSummary, at anchor: IslandAnchor, settings: AppSettings) {
        guard !settings.presentationMode, !isReporting, summary != value || anchor != self.anchor else { return }
        summary = value
        present(IslandPreview(summary: value).environmentObject(settings), at: anchor)
    }

    func report(_ notice: FinishNotice, at anchor: IslandAnchor, settings: AppSettings, onOpen: @escaping () -> Void) {
        guard !settings.presentationMode, settings.finishToast, reminder == nil else { return }
        dwell?.cancel()
        summary = nil
        isFinishing = true
        let toast = ToastView(notice: notice) { [weak self] in
            self?.dismiss()
            guard !settings.presentationMode else { return }
            onOpen()
        }
        present(toast.environmentObject(settings), at: anchor)
        autoDismiss()
    }

    func remind(_ id: AttentionReminder, agent: Agent, at anchor: IslandAnchor,
                settings: AppSettings, onOpen: @escaping () -> Void) -> Bool {
        guard !settings.presentationMode, !isReporting else { return false }
        dwell?.cancel()
        summary = nil
        isFinishing = false
        reminder = id
        let title = settings.deskTitle(agent)
        let toast = Button { [weak self] in
            self?.dismiss()
            guard !settings.presentationMode else { return }
            onOpen()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "bell.badge.fill").foregroundStyle(Ink.waiting)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Loc.t("Still waiting for your answer", "Всё ещё ждёт ответа"))
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.strong)
                    Text([agent.project, title].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 11.5)).foregroundStyle(Ink.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Ink.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 11).frame(width: 336).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(IslandSkin(theme: settings.islandTheme))
        present(toast, at: anchor)
        autoDismiss()
        return true
    }

    private func autoDismiss() {
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6), tolerance: .milliseconds(50))
            guard !Task.isCancelled else { return }
            self?.retract()
        }
    }

    private func present<Content: View>(_ content: Content, at anchor: IslandAnchor) {
        expiry?.cancel()
        self.anchor = anchor
        let opening = !reveal.expanded && !reduceMotion()
        reveal.expanded = !opening
        let view = IslandSurface(reveal: reveal, bridge: anchor.bridge, content: content)
        let host: NSHostingView<IslandSurface<Content>>
        if let current = panel.contentView as? NSHostingView<IslandSurface<Content>> {
            // Keep the reveal in flight when several agents finish in one poll.
            current.rootView = view
            host = current
        } else {
            host = NSHostingView(rootView: view)
            panel.contentView = host
        }
        panel.ignoresMouseEvents = !isReporting
        panel.setFrame(anchor.frame(for: host.fittingSize), display: true)
        panel.orderFrontRegardless()
        if opening {
            host.displayIfNeeded()
            withAnimation(.smooth(duration: 0.32)) { reveal.expanded = true }
        }
    }

    private func retract() {
        guard !reduceMotion() else { dismiss(); return }
        summary = nil
        isFinishing = false
        reminder = nil
        panel.ignoresMouseEvents = true
        withAnimation(.easeInOut(duration: 0.22)) { reveal.expanded = false }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(245), tolerance: .milliseconds(10))
            guard !Task.isCancelled else { return }
            self?.clear()
        }
    }

    func dismiss() {
        dwell?.cancel()
        expiry?.cancel()
        summary = nil
        isFinishing = false
        reminder = nil
        clear()
    }

    private func clear() {
        panel.orderOut(nil)
        panel.contentView = nil
        reveal.expanded = false
    }

    private struct IslandSurface<Content: View>: View {
        let reveal: Reveal
        let bridge: CGFloat
        let content: Content

        var body: some View {
            content.modifier(IslandReveal(progress: reveal.expanded ? 1 : 0, bridge: bridge))
        }
    }
}
