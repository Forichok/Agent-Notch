import SwiftUI

struct RowActivityLine: LayoutValueKey { static let defaultValue = false }

/// Wrap small metadata fields instead of squeezing titles and branch names out of a narrow list.
struct RowPartsLayout: Layout {
    var packActivity = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: positions(subviews, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan = positions(subviews, width: bounds.width)
        for (i, view) in subviews.enumerated() {
            let frame = plan.frames[i]
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func positions(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var lineStart = 0
        let gap: CGFloat = 6
        // Small marks and bars sit on the middle of their line, not at its top.
        func centerLine() {
            for i in lineStart..<frames.count where frames[i] != .zero {
                frames[i].origin.y += (rowHeight - frames[i].height) / 2
            }
            lineStart = frames.count
        }
        // In the list, let short trailing metrics share the activity line. Keep the
        // saved order and fall back to wrapping if the activity would become unreadable.
        var trailingStart: CGFloat?
        let ideals = subviews.map { $0.sizeThatFits(.unspecified) }
        for (index, view) in subviews.enumerated() {
            let line = view[RowActivityLine.self]
            let ideal = ideals[index]
            if ideal == .zero { frames.append(.zero); continue }
            var room = line ? width : min(width, ideal.width)
            if packActivity && line {
                let metrics = ideals.dropFirst(index + 1).filter { $0 != .zero }
                let reserve = metrics.reduce(CGFloat(0)) { $0 + $1.width + gap }
                if reserve > 0 && width - reserve >= 128 {
                    room = width - reserve
                    trailingStart = room + gap
                }
            }
            let size = view.sizeThatFits(ProposedViewSize(width: room, height: nil))
            if x > 0 && (line || x + size.width > width) {
                centerLine()
                x = 0; y += rowHeight + 2; rowHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: min(width, size.width), height: size.height))
            rowHeight = max(rowHeight, size.height)
            x += size.width + gap
            if line {
                if let trailingStart { x = trailingStart }
                else { centerLine(); x = 0; y += rowHeight + 2; rowHeight = 0 }
            }
        }
        centerLine()
        return (frames, max(0, y + rowHeight))
    }
}
