import SwiftUI
import NotchCore

/// A one-second measurement, taken once when opening a card and again only on request.
struct ProcessReading {
    struct Source: Equatable {
        let session: Agent.ID
        let vendor: Vendor
        let log: String
        let start: Double

        init?(_ agent: Agent, enabled: Bool) {
            guard enabled, agent.state.isLive, !agent.interrupted, !agent.turnEnded, agent.vendor != .glm,
                  let path = agent.logPath, path.hasPrefix("/"), !path.contains("\0") else { return nil }
            session = agent.id
            vendor = agent.vendor
            log = path
            start = agent.startedAt
        }
    }

    let source: Source
    let time: Date
    let sample: SessionResources.Measurement
}

struct SessionResourceLine: View {
    let reading: ProcessReading
    let updating: Bool
    let refresh: () -> Void

    var body: some View {
        let whole = reading.sample.scope == .sharedCodexProcess
        let name = whole ? Loc.t("Whole Codex process", "Весь процесс Codex")
                         : Loc.t("Claude process", "Процесс Claude")
        let time = reading.time.formatted(date: .omitted, time: .standard)
        let cpu = reading.sample.cpuPercent.formatted(.number.precision(.fractionLength(1))) + "%"
        let memory = ByteCountFormatter.string(fromByteCount: Int64(clamping: reading.sample.residentBytes), countStyle: .memory)
        let details = Loc.t("Sample at \(time). CPU over one second, 100% per core. Memory is the resident size.",
                            "Замер в \(time). CPU за секунду, 100% на ядро. Память показана по RSS.")
            + (whole ? Loc.t(" Several sessions can share this process.", " Процесс могут делить несколько сессий.") : "")
        return Button(action: refresh) {
            HStack(spacing: 5) {
                Text(name).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Text("CPU \(cpu)").monospacedDigit()
                Text("·")
                Text(memory).monospacedDigit()
                Image(systemName: updating ? "hourglass" : "arrow.clockwise").fontWeight(.semibold)
                    .frame(width: 14)
            }
            .font(.system(size: 10.5)).foregroundStyle(Ink.secondary)
            .frame(minHeight: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(updating).help(details + Loc.t(" Click to resample.", " Нажмите для нового замера."))
        .accessibilityLabel(Loc.t("Measure CPU and memory again", "Измерить нагрузку и память снова"))
        .accessibilityValue("\(name) · CPU \(cpu) · \(memory) · \(time)")
    }
}
