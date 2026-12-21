import SwiftUI
import NotchCore

/// Only the labels already visible in the list. Never put a command or prompt in a hover preview.
struct IslandSummary: Equatable {
    let title: String
    let project: String
    let state: AgentState
    let counts: [AgentState: Int]

    init?(agents: [Agent], useBranch: Bool) {
        let live = agents.filter { $0.state.isLive }
        guard let agent = live.first(where: { $0.state == .waiting && $0.hasPendingAsk })
            ?? live.min(by: { $0.state < $1.state }) else { return nil }
        title = useBranch ? agent.branch ?? agent.vendor.title : agent.vendor.title
        project = agent.project
        state = agent.state
        counts = Dictionary(grouping: live, by: \.state).mapValues(\.count)
    }
}

struct IslandPreview: View {
    let summary: IslandSummary

    private func signal(_ state: AgentState) -> (symbol: String, label: String) {
        switch state {
        case .working: ("waveform", Loc.t("Working", "В работе"))
        case .waiting: ("bell.fill", Loc.t("Waiting for you", "Ждёт ответа"))
        case .error: ("exclamationmark.triangle.fill", Loc.t("Error", "Ошибка"))
        case .done: ("checkmark", Loc.t("Done", "Готово"))
        }
    }

    var body: some View {
        let primary = signal(summary.state)
        HStack(spacing: 10) {
            Image(systemName: primary.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(summary.state.color)
                .frame(width: 31, height: 31)
                .background(summary.state.color.opacity(0.16), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                HStack(spacing: 5) {
                    Text(primary.label).foregroundStyle(summary.state.color).fixedSize()
                    Text(summary.project).foregroundStyle(Color(white: 0.69))
                }
                .font(.system(size: 11))
            }
            .truncationMode(.middle)
            Spacer(minLength: 0)
            if summary.counts.values.reduce(0, +) > 1 {
                HStack(spacing: 9) {
                    ForEach([AgentState.working, .waiting, .error], id: \.self) { state in
                        if let count = summary.counts[state] {
                            HStack(spacing: 3) {
                                Image(systemName: signal(state).symbol)
                                    .symbolRenderingMode(.monochrome)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(state.color)
                                Text("\(count)").monospacedDigit()
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(signal(state).label + " " + String(count))
                        }
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(white: 0.93))
                .fixedSize()
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 15)
        .frame(width: 352, height: 54)
    }
}

/// The bridge tucks behind the upper corners. Text rises from behind the camera without stretching.
struct IslandReveal: AnimatableModifier {
    var progress: CGFloat
    let bridge: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let fraction = min(1, max(0, progress))
        content
            .opacity(max(0, (Double(fraction) - 0.8) * 5))
            .offset(y: (fraction - 1) * 14)
            .background(.black, in: RoundedRectangle(cornerRadius: 17))
            .padding(.top, bridge > 0 ? 8 : 0)
            .background(alignment: .top) {
                if bridge > 0 {
                    IslandBridge().fill(.black).frame(maxWidth: min(bridge + 16, 300), maxHeight: 8)
                }
            }
            .mask(alignment: .top) {
                GeometryReader { proxy in
                    let size = proxy.size
                    let h = size.height * fraction
                    let w = size.width * (0.56 + 0.44 * fraction)
                    let neck: CGFloat = bridge > 0 ? 8 : 0
                    let radius = min(17, max(0, (h - neck) / 2))
                    RoundedRectangle(cornerRadius: radius)
                        .frame(width: w, height: max(0, h - neck))
                        .offset(x: (size.width - w) / 2, y: neck)
                    if bridge > 0 {
                        Rectangle().frame(width: min(w, bridge + 16), height: min(h, neck))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
    }
}

private struct IslandBridge: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        return Path { p in
            p.move(to: CGPoint(x: 0, y: h))
            p.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: 10, y: h), control2: CGPoint(x: 10, y: 0))
            p.addLine(to: CGPoint(x: w, y: 0))
            p.addCurve(to: CGPoint(x: w, y: h), control1: CGPoint(x: w - 10, y: 0), control2: CGPoint(x: w - 10, y: h))
            p.closeSubpath()
        }
    }
}
