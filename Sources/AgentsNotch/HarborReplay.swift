import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import NotchCore

struct HarborReplay: View {
    private let day: Workday
    private let now: Date
    private let reel: HarborReel
    @Environment(\.theme) private var theme
    @Environment(\.surfaceActive) private var active
    @State private var frame = HarborReel.last
    @State private var playing = false
    @State private var focused: String?
    @State private var exporting = false
    @State private var error: String?

    init(day: Workday, now: Date) {
        self.day = day
        self.now = now
        reel = HarborReel(day: day, now: now)
    }

    var body: some View {
        let date = reel.dates[frame]
        let projects = Tree.build(day.agents(at: date), includeFinished: true)
        let play = playing ? Loc.t("Pause", "Пауза") : Loc.t("Play the day", "Воспроизвести день")
        let time = date.formatted(.dateTime.hour().minute())
        VStack(spacing: 8) {
            ProjectPanorama(projects: projects, focused: focused, replayDate: date,
                            replayFrame: frame, replayBursts: reel.bursts[frame]) { project in
                focused = focused == project ? nil : project
            }
            .frame(height: 128)
            .clipShape(RoundedRectangle(cornerRadius: theme.id == .pixel ? 0 : 8))
            HStack(spacing: 10) {
                Button {
                    if frame == HarborReel.last { frame = 0 }
                    playing.toggle()
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .frame(width: 26, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(play).accessibilityLabel(play)
                Text(time).monospacedDigit().frame(minWidth: 48, alignment: .leading)
                Slider(value: Binding(get: { Double(frame) }, set: {
                    playing = false
                    frame = Int($0.rounded())
                }), in: 0...Double(HarborReel.last))
                .accessibilityLabel(Loc.t("Time of day", "Время дня")).accessibilityValue(time)
                Button(action: save) {
                    if exporting {
                        ProgressView().controlSize(.small).frame(width: 54)
                    } else {
                        Label("GIF", systemImage: "square.and.arrow.up")
                    }
                }
                .disabled(exporting)
                .help(Loc.t("Save without project names or task text", "Сохранить без названий проектов и текста задач"))
                .accessibilityLabel(Loc.t("Save GIF", "Сохранить GIF"))
            }
            .font(.system(size: 12, weight: .medium, design: theme.design))
            .foregroundStyle(theme.color(.strong))
            .tint(theme.color(.accent))
            .disabled(day.archive.isEmpty)
            if let peak = reel.loads.max(), peak > 0, reel.loads.min() != peak {
                HStack(spacing: 12) {
                    Text(Loc.t("Working", "В работе") + " · " + String(reel.loads[frame]))
                        .monospacedDigit().foregroundStyle(theme.color(.secondary))
                        .font(.system(size: 11.5, weight: .medium, design: theme.design))
                        .frame(minWidth: 86, alignment: .leading)
                    activityTrack(peak)
                }
                .padding(.top, 2)
            }
        }
        .task(id: playing && active) {
            guard playing && active else { return }
            while frame < HarborReel.last {
                do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
                guard !Task.isCancelled, playing else { return }
                frame += 1
            }
            playing = false
        }
        .onChange(of: active) { if !active { playing = false } }
        .onChange(of: day.started) { playing = false; frame = HarborReel.last; focused = nil }
        .alert(Loc.t("Couldn’t save GIF", "Не удалось сохранить GIF"), isPresented:
            Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(verbatim: error ?? "") }
    }

    private func activityTrack(_ peak: Int) -> some View {
        let accent = theme.color(.accent)
        let values = reel.loads
        let selected = frame
        return GeometryReader { geometry in
            Canvas { context, size in
                let step = size.width / CGFloat(values.count)
                for (i, load) in values.enumerated() {
                    let height = max(2, (size.height * CGFloat(load) / CGFloat(peak)).rounded())
                    let bar = CGRect(x: CGFloat(i) * step, y: size.height - height,
                                     width: max(1, step - 1.5), height: height)
                    let opacity: Double = i == selected ? 1 : (i < selected ? 0.64 : 0.22)
                    context.fill(Path(bar), with: .color(accent.opacity(opacity)))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                playing = false
                let fraction = value.location.x / max(1, geometry.size.width)
                frame = min(HarborReel.last, max(0, Int(fraction * CGFloat(values.count))))
            })
        }
        .frame(height: 22)
        .help(Loc.t("Working agents over time. Click to jump.", "Сколько агентов работало. Нажмите, чтобы перейти к этому моменту."))
        .accessibilityHidden(true)
    }

    private func save() {
        playing = false
        exporting = true
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gif]
        panel.nameFieldStringValue = "Agent Notch.gif"
        panel.message = Loc.t("Only the harbor and time will be visible.", "В GIF будут видны только гавань и часы.")
        let style = theme.id
        let finished: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { exporting = false; return }
            Task {
                defer { exporting = false }
                do { try await HarborGIF.write(day: day, now: now, to: url, theme: style) }
                catch let failure { error = failure.localizedDescription }
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: finished)
        } else {
            panel.begin(completionHandler: finished)
        }
    }
}

/// Reserve a frame for each change before distributing the rest over elapsed time.
/// A quick task between two long idle stretches should still appear in a twelve-second replay.
struct HarborReel {
    static let last = 96
    let dates: [Date]
    let loads: [Int]
    private(set) var bursts = Array(repeating: [String: Int](), count: last + 1)

    init(day: Workday, now: Date) {
        dates = Self.sample(day: day, now: now)
        let stops = day.times, counts = day.loads
        var position = 0
        loads = dates.map { date in
            while position + 1 < stops.count && stops[position + 1] <= date { position += 1 }
            return counts.isEmpty ? 0 : counts[position]
        }
        // Seeking backward should replay just the recorded completions at that point in the day.
        var launch = 0
        for completion in day.completions {
            while launch < Self.last && dates[launch] < completion.at { launch += 1 }
            guard launch > 0, dates[launch] >= completion.at else { continue }
            let project = completion.project
            for frame in launch..<min(Self.last, launch + Harbor.burstLength) {
                bursts[frame][project] = launch
            }
        }
    }

    private static func sample(day: Workday, now: Date) -> [Date] {
        let end = max(day.started, now)
        var stops = day.times.filter { $0 <= end }
        if stops.last != end { stops.append(end) }
        // Let the last launch finish even if the replay starts immediately after a completion.
        let tail = day.completions.last?.at == stops.last ? Harbor.burstLength : 0
        let last = Self.last - tail
        let hold = Array(repeating: end, count: tail)
        let count = stops.count - 1
        if count >= last {
            return (0...last).map { stops[$0 * count / last] } + hold
        }
        let start = stops[0]
        let duration = end.timeIntervalSince(start)
        guard duration > 0 else {
            return Array(repeating: end, count: Self.last + 1)
        }
        var result = [start]
        for (i, stop) in stops.enumerated().dropFirst() {
            let ratio = stop.timeIntervalSince(start) / duration
            let length = i + Int((ratio * Double(last - count)).rounded()) - result.count + 1
            let previous = stops[i - 1]
            let delta = stop.timeIntervalSince(previous) / Double(length)
            for j in 1..<length { result.append(previous.addingTimeInterval(delta * Double(j))) }
            result.append(stop)
        }
        return result + hold
    }
}

enum HarborGIF {
    static func write(day: Workday, now: Date, to url: URL, theme: ThemeID = .pixel) async throws {
        try await Task.detached(priority: .utility) {
            let bytes = NSMutableData()
            let reel = HarborReel(day: day, now: now)
            let calendar = Calendar.current
            guard let gif = CGImageDestinationCreateWithData(
                bytes, UTType.gif.identifier as CFString, reel.dates.count, nil
            ) else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationSetProperties(gif, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
            ] as CFDictionary)
            for (index, date) in reel.dates.enumerated() {
                try autoreleasepool {
                    let projects = Tree.build(day.agents(at: date), includeFinished: true)
                    let palette = HarborPalette(theme: theme, calendar: calendar, date: date)
                    let clock = calendar.dateComponents([.hour, .minute], from: date)
                    let image = try render(projects, palette, index, reel.bursts[index], clock)
                    // GIF stores centiseconds. Alternate 12 and 13 to match the 8 fps player.
                    let delay = index == HarborReel.last ? 1.0 : (index.isMultiple(of: 2) ? 0.12 : 0.13)
                    CGImageDestinationAddImage(gif, image, [
                        kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]
                    ] as CFDictionary)
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            try (bytes as Data).write(to: url, options: .atomic)
        }.value
    }

    // Render only the pixel art. View overlays, hover text and user-supplied strings never enter the image.
    private static func render(_ projects: [ProjectNode], _ colors: HarborPalette,
                               _ frame: Int, _ bursts: [String: Int], _ clock: DateComponents) throws -> CGImage {
        let width = 216, height = 48, scale = 3
        guard let cg = CGContext(
            data: nil, width: width * scale, height: height * scale, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw CocoaError(.fileWriteUnknown) }
        cg.translateBy(x: 0, y: CGFloat(height * scale))
        cg.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        cg.setShouldAntialias(false)
        let harbor = Harbor(cg: cg, width: width, colors: colors)
        let pages = max(1, (projects.count + Harbor.capacity - 1) / Harbor.capacity)
        let page = frame * pages / (HarborReel.last + 1)
        let visible = projects.sorted { $0.id < $1.id }.dropFirst(page * Harbor.capacity).prefix(Harbor.capacity)
        let spacing = CGFloat(width) / CGFloat(max(1, visible.count))
        let houses = Harbor.piers(visible, spacing: spacing)
        let reach = Harbor.reach(spacing: spacing)
        harbor.draw(houses, reach: reach)
        harbor.animated(houses, reach: reach, frame: frame, bursts: bursts)
        harbor.clock(hour: clock.hour ?? 0, minute: clock.minute ?? 0)
        guard let image = cg.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }
}

private extension Harbor {
    func clock(hour: Int, minute: Int) {
        let digits = [
            [7, 5, 5, 5, 7], [2, 6, 2, 2, 7], [7, 1, 7, 4, 7], [7, 1, 7, 1, 7], [5, 5, 7, 1, 1],
            [7, 4, 7, 1, 7], [7, 4, 7, 5, 7], [7, 1, 2, 2, 2], [7, 5, 7, 5, 7], [7, 5, 7, 1, 7],
        ]
        box(ink, 1, 40, 21, 7, 0.85)
        for (x, value) in [(3, hour / 10), (7, hour % 10), (13, minute / 10), (17, minute % 10)] {
            for (y, mask) in digits[value].enumerated() {
                for b in 0...2 where mask & (4 >> b) != 0 { box(cream, x + b, y + 41) }
            }
        }
        box(cream, 11, 42)
        box(cream, 11, 44)
    }
}
