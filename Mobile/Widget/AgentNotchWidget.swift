import AppIntents
import SwiftUI
import WidgetKit

struct RosterOptions: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Agents"
    static var description = IntentDescription("Show all computers or one selected computer.")
    @Parameter(title: "Computer") var computer: Computer?
}

struct RequestUpdate: AppIntent {
    static var title: LocalizedStringResource = "Refresh agents"
    static var isDiscoverable: Bool { false }
    static var openAppWhenRun: Bool { false }

    func perform() async throws -> some IntentResult {
        _ = try await Pocket.shared.refresh()
        WidgetCenter.shared.reloadTimelines(ofKind: "AgentNotch.Roster")
        return .result()
    }
}

struct RosterEntry: TimelineEntry {
    let date: Date
    let feed: Feed
    let machine: String?
}

struct RosterProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> RosterEntry {
        RosterEntry(date: .now, feed: HarborSample.feed(), machine: nil)
    }

    func snapshot(for configuration: RosterOptions, in context: Context) async -> RosterEntry {
        if context.isPreview { return placeholder(in: context) }
        return RosterEntry(date: .now, feed: (try? await Pocket.shared.load()) ?? .empty,
                           machine: configuration.computer?.machine)
    }

    func timeline(for configuration: RosterOptions, in context: Context) async -> Timeline<RosterEntry> {
        var feed = (try? await Pocket.shared.load()) ?? .empty
        let now = Date()
        // A button or the containing app may just have fetched the shared snapshot.
        let elapsed = now.timeIntervalSince1970 - (feed.snapshot?.generatedAt ?? 0)
        if feed.paired && !(0..<15).contains(elapsed) {
            do {
                feed = try await Pocket.shared.refresh()
                if feed.mode == .revoked {
                    WidgetCenter.shared.reloadTimelines(ofKind: "AgentNotch.Roster")
                }
            } catch {
                feed = (try? await Pocket.shared.load()) ?? .empty
                feed.offline = true
            }
        }
        let machine = configuration.computer?.machine
        let current = RosterEntry(date: now, feed: feed, machine: machine)
        var entries = [current]
        if let captured = feed.snapshot?.generatedAt, feed.paired && !feed.offline {
            let stale = Date(timeIntervalSince1970: captured + 3600)
            if stale > now { entries.append(RosterEntry(date: stale, feed: feed, machine: machine)) }
        }
        let next = now.addingTimeInterval(feed.paired ? 1200 : 3600)
        return Timeline(entries: entries, policy: .after(next))
    }
}

struct RosterWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var rendering
    let entry: RosterEntry

    var body: some View {
        Glance(feed: entry.feed, machine: entry.machine, family: family, date: entry.date) {
            Button(intent: RequestUpdate()) {
                Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(rendering == .fullColor ? Harbor.text : Color.primary)
                    .frame(width: 30, height: 30)
                    .background(Harbor.night.opacity(0.65), in: Circle())
                    .frame(width: 44, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Refresh agents", "Обновить список"))
        }
        .containerBackground(for: .widget) {
            switch family {
            case .accessoryInline, .accessoryCircular, .accessoryRectangular: Color.clear
            default: Harbor.night
            }
        }
    }
}

@main
struct AgentNotchWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "AgentNotch.Roster", intent: RosterOptions.self,
                               provider: RosterProvider()) { RosterWidgetView(entry: $0) }
            .configurationDisplayName(Text(tr("Agents", "Агенты")))
            .description(Text(tr("See who needs you and open an agent’s card.",
                                 "Кто ждёт ответа и чем заняты остальные. Нажмите на агента, чтобы открыть карточку.")))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge,
                                .accessoryInline, .accessoryCircular, .accessoryRectangular])
            .contentMarginsDisabled()
    }
}
