import SwiftUI
import NotchCore

struct WingView: View {
    let layout: WingLayout
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 0) {
            if layout.groups.isEmpty {
                Circle().fill(Color(white: 0.25)).frame(width: 4, height: 4)
            }
            ForEach(Array(layout.groups.enumerated()), id: \.offset) { i, group in
                if i > 0 { Rectangle().fill(Color(white: 0.17)).frame(width: 1, height: 10).padding(.horizontal, 7) }
                content(group)
            }
        }
        .padding(.leading, 11).padding(.trailing, 9)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func content(_ group: WingGroup) -> some View {
        let metrics = settings.wingDisplay
        switch group {
        case let .detailed(label, sessions):
            HStack(spacing: metrics.sessionGap) {
                if let label { WingLabel(text: label, width: metrics.labelWidth(label)) }
                ForEach(Array(sessions.enumerated()), id: \.offset) { _, marks in
                    HStack(spacing: metrics.childGap) {
                        ForEach(Array(marks.enumerated()), id: \.offset) { i, mark in
                            WingStatusMark(mark: mark, small: i > 0)
                        }
                    }
                }
            }
        case let .counters(label, counts, exceptions):
            HStack(spacing: metrics.sessionGap) {
                if let label { WingLabel(text: label, width: metrics.labelWidth(label)) }
                ForEach(Vendor.allCases, id: \.self) { WingCounter(vendor: $0, count: counts[$0] ?? 0) }
                ForEach(Array(exceptions.enumerated()), id: \.offset) { _, mark in WingStatusMark(mark: mark) }
            }
        }
    }
}

private struct WingLabel: View {
    let text: String
    let width: CGFloat
    var body: some View {
        Text(String(text.prefix(12))).font(.system(size: 9, weight: .medium)).foregroundStyle(Color(white: 0.39))
            .lineLimit(1).truncationMode(.tail).frame(width: width, alignment: .leading)
    }
}

private struct WingCounter: View {
    let vendor: Vendor
    let count: Int
    var body: some View {
        if count > 0 {
            HStack(spacing: 2) {
                WingStatusMark(mark: Mark(vendor: vendor, light: false, state: .working))
                Text("\(count)").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundStyle(Color(white: 0.91))
            }
        }
    }
}

private struct WingStatusMark: View {
    let mark: Mark
    var small = false
    @EnvironmentObject private var settings: AppSettings
    var body: some View {
        let size = small ? settings.wingDisplay.childSize : settings.appearance.markSize.points
        ResolvedVendorMark(vendor: mark.vendor, state: mark.state, isLight: mark.light, size: size, onDark: true)
    }
}

/// A send may be a hand-back. Its neutral blue tick never promises delivery or approval.
struct WingSignal {
    private var last: [Int: AnswerDelivery]?

    mutating func update(_ pending: [PendingAsk]) -> NSColor? {
        let next = Dictionary(pending.map { ($0.ticket, $0.delivery) }, uniquingKeysWith: { _, latest in latest })
        defer { last = next }
        guard let last else { return nil }
        let changes = next.filter { last[$0.key] != $0.value }.values
        if changes.contains(.notDelivered) { return .systemRed }
        if changes.contains(.waiting) { return .systemOrange }
        if changes.contains(.sent) { return .systemTeal }
        return nil
    }
}

extension ClickHost {
    /// An independent layer keeps the marks and the click target stationary during the pulse.
    func pulse(_ color: NSColor) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer else { return }
        let line = CAGradientLayer()
        let ink = color.usingColorSpace(.sRGB) ?? color
        line.colors = [ink.withAlphaComponent(0).cgColor, ink.cgColor, ink.withAlphaComponent(0).cgColor]
        line.startPoint = CGPoint(x: 0, y: 0.5)
        line.endPoint = CGPoint(x: 1, y: 0.5)
        line.frame = CGRect(x: 3, y: isFlipped ? bounds.height - 4 : 2, width: max(1, visibleWingWidth - 6), height: 2)
        line.shadowColor = ink.cgColor
        line.shadowOffset = .zero
        line.shadowRadius = 3
        line.shadowOpacity = 0.65
        let pulse = CAKeyframeAnimation(keyPath: "opacity")
        pulse.values = [0, 1, 0]
        pulse.keyTimes = [0, 0.22, 1]
        pulse.duration = 0.85
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { line.removeFromSuperlayer() }
        line.opacity = 0
        layer.addSublayer(line)
        line.add(pulse, forKey: "signal")
        CATransaction.commit()
    }
}
