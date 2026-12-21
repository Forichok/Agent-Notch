import SwiftUI
import NotchCore

/// Copy the original text, even while the card shows a shortened preview.
struct CardCopyButton: View {
    let value: String
    let label: String
    @State private var hovered = false
    @State private var feedback: UUID?

    var body: some View {
        let hint = feedback != nil ? Loc.t("Copied", "Скопировано") : label
        Button {
            PromptPaster.copy(value)
            feedback = UUID()
        } label: {
            Image(systemName: feedback != nil ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(feedback != nil ? Ink.working : hovered ? Ink.strong : Ink.secondary)
                .frame(width: 23, height: 23)
                .background(RoundedRectangle(cornerRadius: 5).fill(Ink.optionOn.opacity(hovered ? 1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hint).help(hint)
        .onHover { hovered = $0 }
        .task(id: feedback) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1.3)) } catch { return }
            feedback = nil
        }
        .onChange(of: value) { feedback = nil }
    }
}

struct CardTime: View {
    let at: Double?

    var body: some View {
        if let at, at.isFinite {
            let date = Date(timeIntervalSince1970: at)
            let time = Calendar.current.isDateInToday(date) ? Text(date, format: .dateTime.hour().minute())
                : Text(date, format: .dateTime.day().month(.abbreviated).hour().minute())
            time.font(.system(size: 10.5)).monospacedDigit().foregroundStyle(Ink.secondary)
                .fixedSize().help(date.formatted())
        }
    }
}

struct CardExcerpt: View {
    let value: String
    var lines = 3
    var webLinks = false
    @State private var expanded = false
    @State private var clipped = false

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private var displayedText: Text {
        guard webLinks else { return Text(value) }
        var attributed = (try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(value)
        let plain = String(attributed.characters)
        let range = NSRange(plain.startIndex..., in: plain)
        for match in Self.detector?.matches(in: plain, range: range) ?? [] {
            guard let url = match.url, let bounds = Range(match.range, in: plain),
                  let bounds = Range(bounds, in: attributed), attributed[bounds].link == nil else { continue }
            attributed[bounds].link = url
        }
        // Only web destinations from a transcript are interactive on this surface.
        for run in attributed.runs {
            if let url = run.link, !["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                attributed[run.range].link = nil
            }
        }
        return Text(attributed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            displayedText.lineLimit(expanded ? nil : lines).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay {
                    if !expanded {
                        GeometryReader { shown in
                            // Just one extra line answers whether the preview was cut.
                            displayedText.lineLimit(lines + 1).fixedSize(horizontal: false, vertical: true)
                                .frame(width: shown.size.width, alignment: .leading).hidden()
                                .background(GeometryReader { full in
                                    Color.clear.preference(key: CardClipped.self, value: full.size.height > shown.size.height + 1)
                                })
                        }
                        .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .onPreferenceChange(CardClipped.self) { clipped = $0 }
            if clipped || expanded {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 4) {
                        Text(expanded ? Loc.t("Collapse", "Свернуть") : Loc.t("Show all", "Показать целиком"))
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").imageScale(.small).accessibilityHidden(true)
                    }
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.text)
                    .frame(minHeight: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct CardClipped: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
