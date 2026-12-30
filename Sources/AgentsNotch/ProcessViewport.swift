import NotchCore
import SwiftUI

struct ProcessViewport {
    var viewport: CGRect?
    private var rows: [(Agent, CGRect)] = []

    init(viewport: CGRect? = nil) { self.viewport = viewport }

    mutating func add(_ agent: Agent, in rect: CGRect) {
        rows.append((agent, rect))
    }

    mutating func merge(_ next: Self) {
        if let frame = next.viewport { viewport = frame }
        rows.append(contentsOf: next.rows)
    }

    var visible: [Agent] {
        guard let viewport, !viewport.isEmpty else { return [] }
        var seen = Set<Agent.ID>()
        return rows.compactMap { agent, rect in
            guard !viewport.intersection(rect).isEmpty,
                  ProcessReading.Source(agent, enabled: true) != nil,
                  seen.insert(agent.id).inserted else { return nil }
            return agent
        }
    }
}

private struct ProcessAreaKey: PreferenceKey {
    static let defaultValue = ProcessViewport()
    static func reduce(value: inout ProcessViewport, nextValue: () -> ProcessViewport) {
        value.merge(nextValue())
    }
}

extension EnvironmentValues {
    @Entry var listMonitor: ListResourceMonitor? = nil
}

struct ObserveVisibleProcesses: ViewModifier {
    let model: ListResourceMonitor
    let enabled: Bool

    func body(content: Content) -> some View {
        content
            .background {
                if enabled {
                    GeometryReader { geo in
                        Color.clear.preference(key: ProcessAreaKey.self,
                                               value: ProcessViewport(viewport: geo.frame(in: .global)))
                    }
                }
            }
            .overlayPreferenceValue(ProcessAreaKey.self) { areas in
                if enabled {
                    ProcessObservation(model: model, visible: areas.visible)
                        .id(ObjectIdentifier(model))
                }
            }
    }
}

/// An outgoing overlay can disappear after its replacement has submitted rows.
private struct ProcessObservation: View {
    let model: ListResourceMonitor
    let visible: [Agent]
    @State private var observer = UUID()

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { model.observe(visible, from: observer) }
            .onChange(of: visible.compactMap { ProcessReading.Source($0, enabled: true) }) { _, _ in
                model.observe(visible, from: observer)
            }
            .onDisappear { model.observe(nil, from: observer) }
    }
}

struct AgentProcessColumn: View {
    let agent: Agent
    @Environment(\.listMonitor) private var monitor

    var body: some View {
        if let monitor, ProcessReading.Source(agent, enabled: true) != nil {
            ProcessMeter(agent: agent, monitor: monitor)
        }
    }
}

struct ProcessRowArea: View {
    let agent: Agent
    var body: some View {
        GeometryReader { geo in
            let area: ProcessViewport = {
                var value = ProcessViewport()
                value.add(agent, in: geo.frame(in: .global))
                return value
            }()
            Color.clear.preference(key: ProcessAreaKey.self, value: area)
        }
    }
}
