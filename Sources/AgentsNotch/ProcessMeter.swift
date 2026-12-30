import NotchCore
import SwiftUI

struct ProcessMeter: View {
    let agent: Agent
    @ObservedObject var monitor: ListResourceMonitor
    var inline = false
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if let current = monitor.trend(for: agent) {
                measured(current)
            } else {
                let missing = monitor.unavailable(agent)
                HStack(spacing: 4) {
                    Image(systemName: missing ? "minus" : "ellipsis")
                    Text(missing ? Loc.t("No reading", "Нет замера") : Loc.t("Measuring", "Замер"))
                }
                .font(.system(size: 10)).foregroundStyle(Ink.dim)
                .help(missing ? Loc.t("Couldn’t match this session to a running process.",
                                      "Не удалось связать эту сессию с запущенным процессом.")
                              : Loc.t("Measuring CPU and memory…", "Измеряем CPU и память…"))
            }
        }
        // Values and even scope may change while the pointer is over an approval.
        .frame(width: inline ? nil : 105, height: inline ? 16 : 28, alignment: inline ? .leading : .trailing)
        .frame(maxWidth: inline ? .infinity : nil, alignment: .leading)
        .fixedSize(horizontal: !inline, vertical: true)
        .background(ProcessRowArea(agent: agent))
        .lineLimit(1)
        .monospacedDigit()
    }

    private func measured(_ current: ListResourceMonitor.Trend) -> some View {
        let sample = current.reading.measurement
        let locale = Locale(identifier: Loc.isRussian ? "ru_RU" : "en_US")
        let percent = Self.percent(sample.cpuPercent, locale: locale)
        let memory = Self.memory(sample.residentBytes, locale: locale)
        let time = current.time.formatted(date: .omitted, time: .standard)
        let scope = current.number.map {
            Loc.t("Codex process \($0). Rows with this number share one measurement. Count it once.",
                  "Процесс Codex №\($0). В строках с этим номером один и тот же замер. Считайте его один раз.")
        } ?? Loc.t("Claude process for this session.", "Процесс Claude этой сессии.")
        let explanation = Loc.t("CPU over one second. One busy core is 100%. RAM is resident memory (RSS).",
                                 "CPU за секунду. Одно загруженное ядро даёт 100%. RAM — резидентная память (RSS).")
        let summary = "CPU \(percent)  ·  RAM \(memory)  ·  \(time)"
        let tint = sample.cpuPercent >= 100 ? Ink.usageAmber : Ink.working
        let cpuLabel = Text("CPU").font(.system(size: 9, weight: .medium)).foregroundStyle(Ink.dim)
        let graph = history(current.history).frame(height: 11)
        let cpuValue = Text(percent).font(.system(size: inline ? 10.5 : 11, weight: .medium))
            .foregroundStyle(sample.cpuPercent >= 100 ? tint : Ink.text)
            .minimumScaleFactor(0.83)
        let ramLabel = Text("RAM").font(.system(size: 9, weight: .medium)).foregroundStyle(Ink.dim)
        let ramValue = Text(memory).font(.system(size: 10.5)).foregroundStyle(Ink.secondary)
            .minimumScaleFactor(0.83)
        return Group {
            if inline {
                HStack(spacing: 3) {
                    cpuLabel.fixedSize()
                    // In a narrow child row the chart can yield a few points.
                    // A clipped process badge would make different rows look shared.
                    graph.frame(minWidth: 14, idealWidth: 29, maxWidth: 29)
                    cpuValue.frame(width: 35, alignment: .trailing)
                    ramLabel.fixedSize().padding(.leading, 3)
                    ramValue.frame(width: 50, alignment: .trailing)
                    if let number = current.number { badge(number).fixedSize() }
                }
            } else {
                VStack(spacing: 1) {
                    HStack(spacing: 4) {
                        cpuLabel
                        graph.frame(width: 29)
                        Spacer(minLength: 0)
                        cpuValue
                    }
                    HStack(spacing: 2) {
                        ramLabel
                        if let number = current.number { badge(number) }
                        Spacer(minLength: 0)
                        ramValue
                    }
                }
            }
        }
        .help([scope, summary, explanation].joined(separator: "\n"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(scope)
        .accessibilityValue(summary)
        .accessibilityHint(explanation)
    }

    private func badge(_ number: Int) -> some View {
        HStack(spacing: 2) {
            if !inline || number < 100 {
                Image(systemName: "link").font(.system(size: 8, weight: .semibold))
            }
            Text(number < 100 || !inline ? String(number) : "#\(number)")
                .font(.system(size: 9, weight: .semibold)).minimumScaleFactor(0.75)
        }
        .foregroundStyle(Ink.secondary)
        .padding(.horizontal, 3)
        .background(theme.color(.option), in: Capsule())
    }

    private func history(_ values: [Double]) -> some View {
        let regular = theme.color(Ink.working.role)
        let high = theme.color(Ink.usageAmber.role)
        let peak = max(100, values.max() ?? 100)
        return Canvas { context, size in
            let count = min(10, values.count)
            let pitch = (size.width + 1) / 10
            for i in 0..<10 {
                let j = i - (10-count)
                let value = j < 0 ? 0 : values[j]
                let fraction = CGFloat(max(0, value / peak).squareRoot())
                let h = max(1.5, (fraction * size.height * 2).rounded() / 2)
                let tint = value >= 100 ? high : regular
                let shape = CGRect(x: CGFloat(i)*pitch, y: size.height-h, width: max(0.75, pitch-1), height: h)
                let opacity = j < 0 ? 0.13 : (value == 0 ? 0.37 : 0.46 + Double(i) * 0.06)
                context.fill(Path(roundedRect: shape, cornerRadius: 0.75), with: .color(tint.opacity(opacity)))
            }
        }
        .accessibilityHidden(true)
    }

    static func percent(_ value: Double, locale: Locale) -> String {
        let small = value > 0 && value < 0.1
        let digits = value >= 100 || value == 0 ? 0 : 1
        let text = (small ? 0.1 : value).formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(digits)))
        return (small ? "<" : "") + text + "%"
    }

    static func memory(_ bytes: UInt64, locale: Locale) -> String {
        let mb = Double(bytes)/1_048_576
        let large = mb >= 1024
        let value = large ? mb/1024 : mb
        let unit = large ? Loc.t("GB","ГБ") : Loc.t("MB","МБ")
        let text = value.formatted(.number.locale(locale).precision(.fractionLength(large ? 2 : 0)))
        return (mb < 1 ? "<1" : text) + " " + unit
    }
}

struct ProcessLoadToggle: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme
    @State private var hovered = false

    var body: some View {
        let enabled = settings.showProcessLoad
        Button { settings.showProcessLoad.toggle() } label: {
            Image(systemName: "cpu")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovered ? Ink.strong : enabled ? Ink.accent : Ink.secondary)
                .frame(width: 26, height: 26)
                .background(hovered || enabled ? theme.color(.option) : .clear,
                            in: RoundedRectangle(cornerRadius: min(6,theme.pillRadius)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(enabled ? Loc.t("Hide CPU and memory", "Скрыть CPU и память") : Loc.t("Show CPU and memory", "Показать CPU и память"))
        .accessibilityLabel(SettingsText.processLoad)
        .accessibilityValue(enabled ? Loc.t("On", "Включено") : Loc.t("Off", "Выключено"))
        .accessibilityIdentifier("list-process-load")
    }
}
