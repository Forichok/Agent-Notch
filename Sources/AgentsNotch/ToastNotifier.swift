import Foundation
import NotchCore

struct FinishNotice: Equatable {
    let agent: Agent
    let title: String
    let line: String
    let preview: String?
    let count: Int

    init(agent: Agent, title: String, line: String, preview: String?, count: Int = 1) {
        self.agent = agent
        self.title = title
        self.line = line
        self.preview = preview
        self.count = count
    }

    static func read(_ finished: Finished) -> Self {
        let agent = finished.agent
        let detail = DetailReader.activity(for: finished.snapshot) ?? AgentDetail()
        return Self(agent: agent, title: agent.title, line: FinishSummary.line(detail),
                    preview: FinishSummary.preview(detail))
    }

    static func group(_ finished: [Finished], first: Finished) -> Self {
        let count = finished.count
        let names = finished.prefix(3).map(\.agent.title).joined(separator: " · ")
        return Self(agent: first.agent, title: Loc.t("\(count) tasks finished", "Завершено задач · \(count)"),
                    line: names, preview: nil, count: count)
    }
}

/// Completion sounds and toasts share a short window. Requests go straight to playback.
@MainActor
final class FinishNotifier {
    var onNotice: (FinishNotice) -> Void = { _ in }
    var onSound: () -> Void = {}
    var wantsNoticeFor: (Agent) -> Bool = { _ in false }
    var wantsSoundFor: (Agent) -> Bool = { _ in false }
    private var watcher = FinishWatcher()
    private let queue = DispatchQueue(label: "agents-notch.finish", qos: .utility)
    private let batchWindow: Duration
    private var batch: Task<Void, Never>?
    private var pendingNotices: [Finished] = []
    private var pendingSounds: [Agent] = []
    private var noticeGeneration = 0

    init(batchWindow: Duration = .milliseconds(900)) {
        self.batchWindow = batchWindow
    }

    deinit { batch?.cancel() }

    func check(_ agents: [Agent], sounds: [Agent], now: Double) {
        pendingNotices.append(contentsOf: watcher.update(agents, now: now).filter { wantsNoticeFor($0.agent) })
        pendingSounds.append(contentsOf: sounds.filter(wantsSoundFor))
        guard batch == nil, !pendingNotices.isEmpty || !pendingSounds.isEmpty else { return }
        batch = Task { [weak self, batchWindow] in
            do { try await Task.sleep(for: batchWindow) } catch { return }
            self?.flush()
        }
    }

    func cancel() {
        cancelNotices()
        cancelSounds()
    }

    func cancelNotices() {
        noticeGeneration &+= 1
        pendingNotices.removeAll()
        cancelEmptyBatch()
    }

    func cancelSounds() {
        pendingSounds.removeAll()
        cancelEmptyBatch()
    }

    private func cancelEmptyBatch() {
        guard pendingNotices.isEmpty, pendingSounds.isEmpty else { return }
        batch?.cancel()
        batch = nil
    }

    private func flush() {
        batch = nil
        let notices = pendingNotices.filter { wantsNoticeFor($0.agent) }
        let sound = pendingSounds.contains(where: wantsSoundFor)
        pendingNotices.removeAll()
        pendingSounds.removeAll()
        if sound { onSound() }
        guard let first = notices.first else { return }
        noticeGeneration &+= 1
        if notices.count > 1 {
            onNotice(.group(notices, first: first))
            return
        }
        let generation = noticeGeneration
        queue.async { [weak self] in
            let notice = FinishNotice.read(first)
            Task { @MainActor in
                guard let self, self.noticeGeneration == generation, self.wantsNoticeFor(notice.agent) else { return }
                self.onNotice(notice)
            }
        }
    }
}
