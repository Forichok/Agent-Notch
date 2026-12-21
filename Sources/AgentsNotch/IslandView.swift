import SwiftUI
import NotchCore

/// Only the labels already visible in the list. Never put a command or prompt in a hover preview.
struct IslandSummary: Equatable {
    let title: String
    let project: String
    let vendor: Vendor
    let isLight: Bool
    let state: AgentState
    let counts: [AgentState: Int]

    init?(agents: [Agent], useBranch: Bool) {
        let live = agents.filter { $0.state.isLive }
        guard let agent = live.first(where: { $0.state == .waiting && $0.hasPendingAsk })
            ?? live.min(by: { $0.state < $1.state }) else { return nil }
        title = useBranch ? agent.branch ?? agent.vendor.title : agent.vendor.title
        vendor = agent.vendor
        isLight = agent.isLight
        project = agent.project
        state = agent.state
        counts = Dictionary(grouping: live, by: \.state).mapValues(\.count)
    }
}

/// A slim black lip connects even the light paper and metal finishes to the camera.
struct IslandSkin: ViewModifier {
    let theme: Theme?
    var artwork: ThemeArtwork = .islandMuted

    @ViewBuilder func body(content: Content) -> some View {
        if let theme {
            content
                .themeSurface(theme, radius: min(15.5, max(9, theme.radius)), artwork: artwork)
                .themed(theme)
                .padding(1.5)
                .background(.black, in: RoundedRectangle(cornerRadius: 17))
        } else {
            content.padding(1.5).background(.black, in: RoundedRectangle(cornerRadius: 17))
                .themed(.terminal)
        }
    }
}

struct IslandPreview: View {
    let summary: IslandSummary
    @EnvironmentObject private var settings: AppSettings
    private var theme: Theme? { settings.islandTheme }

    static func signal(_ state: AgentState) -> (symbol: String, label: String, role: InkRole) {
        switch state {
        case .working: ("waveform", Loc.t("Working", "В работе"), .working)
        case .waiting: ("bell.fill", Loc.t("Waiting for you", "Ждёт ответа"), .waiting)
        case .error: ("exclamationmark.triangle.fill", Loc.t("Error", "Ошибка"), .error)
        case .done: ("checkmark", Loc.t("Done", "Готово"), .working)
        }
    }

    private func color(_ state: AgentState) -> Color {
        theme?.color(Self.signal(state).role) ?? state.color
    }

    /// The full illustration lives at 62–80% of the width. Multiple counts need that space.
    private var showsIllustration: Bool {
        guard let theme, IllustratedMotif(theme.id) != nil else { return false }
        return summary.counts.count == 1 && (summary.counts.values.first ?? 0) < 100
    }

    var body: some View {
        let primary = Self.signal(summary.state)
        let accent = color(summary.state)
        HStack(spacing: 10) {
            Group {
                if theme?.id.hasMark == true || settings.vendorIcons[summary.vendor] != .auto {
                    ResolvedVendorMark(vendor: summary.vendor, state: summary.state, isLight: summary.isLight,
                                       size: 22, icon: settings.islandIcon(summary.vendor))
                } else {
                    Image(systemName: primary.symbol)
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(accent)
                }
            }
            .frame(width: 31, height: 31)
            .background(accent.opacity(theme == nil ? 0.16 : 0.11), in: Circle())
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.title).font(.system(size: 12.5, weight: .semibold, design: theme?.design ?? .default))
                    .foregroundStyle(Ink.strong)
                HStack(spacing: 5) {
                    Text(primary.label).foregroundStyle(accent).fixedSize()
                    Text(summary.project).foregroundStyle(theme?.color(.secondary) ?? Color(white: 0.69))
                }
                .font(.system(size: 11.5, weight: .medium))
            }
            .truncationMode(.middle)
            .frame(maxWidth: showsIllustration ? 158 : .infinity, alignment: .leading)
            Spacer(minLength: 0)
            if summary.counts.values.reduce(0, +) > 1 {
                totals
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 13.5)
        .frame(width: 349, height: 51)
        .modifier(IslandSkin(theme: theme, artwork: showsIllustration ? .island : .islandMuted))
    }

    private var totals: some View {
        HStack(spacing: 8) {
            ForEach([AgentState.working, .waiting, .error], id: \.self) { state in
                if let count = summary.counts[state] {
                    let signal = Self.signal(state)
                    HStack(spacing: 3) {
                        Image(systemName: signal.symbol)
                            .symbolRenderingMode(.monochrome)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(color(state))
                        Text("\(count)").monospacedDigit()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(signal.label + " " + String(count))
                }
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Ink.strong)
        .fixedSize()
        .padding(.horizontal, theme == nil ? 0 : 8).padding(.vertical, 5)
        .background(theme?.color(.option) ?? .clear, in: Capsule())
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
