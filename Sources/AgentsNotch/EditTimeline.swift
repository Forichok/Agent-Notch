import SwiftUI
import NotchCore

struct EditReview {
    let edit: LaterEdit
    let subject: Agent
    let editor: Agent
    var runner: Agent? = nil
}

struct EditTimeline: View {
    let items: [EditReview]
    let inspection: DeskInspection?
    let choose: (DeskItem.Route) -> Void
    @State private var expanded: Bool
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme

    init(items: [EditReview], inspection: DeskInspection?, initiallyExpanded: Bool = false,
         choose: @escaping (DeskItem.Route) -> Void) {
        self.items = items
        self.inspection = inspection
        self.choose = choose
        _expanded = State(initialValue: initiallyExpanded)
    }

    init(item: EditReview, inspection: DeskInspection?, choose: @escaping (DeskItem.Route) -> Void) {
        self.init(items: [item], inspection: inspection, choose: choose)
    }

    static func time(_ stamp: Double, test: Double, edit: Double) -> String {
        time(stamp, events: [test, edit])
    }

    private static func time(_ stamp: Double, events: [Double]) -> String {
        let date = Date(timeIntervalSince1970: stamp)
        let minute = events.filter { floor($0 / 60) == floor(stamp / 60) }
        guard minute.count > 1 else { return date.formatted(.dateTime.hour().minute()) }
        let clock = Date.FormatStyle.dateTime.hour().minute().second()
        let sameSecond = minute.filter { floor($0) == floor(stamp) }.count > 1
        return date.formatted(sameSecond ? clock.secondFraction(.fractional(3)) : clock)
    }

    var body: some View {
        if let latest = items.first {
            VStack(alignment: .leading, spacing: 0) {
                timeline(latest, first: true)
                if expanded {
                    ForEach(Array(items.dropFirst()), id: \.edit.id) { item in
                        Rectangle().fill(Ink.rule).frame(height: 1).padding(.horizontal, 12).padding(.top, 5)
                        timeline(item, first: false)
                    }
                }
            }
            .padding(.bottom, 5)
            .background(Ink.inset, in: RoundedRectangle(cornerRadius: min(theme.radius, 9)))
        }
    }

    private func timeline(_ item: EditReview, first: Bool) -> some View {
        let edit = item.edit
        let path = CardFormat.path(edit.file, cwd: item.subject.cwd, home: FileManager.default.homeDirectoryForCurrentUser.path)
        let rerun = item.runner.flatMap { runner in edit.rerun.map { (runner, $0) } }
        let times = [edit.finishedAt, edit.editedAt] + (rerun.map { [$0.1.finishedAt] } ?? [])
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "clock.arrow.circlepath").foregroundStyle(Ink.waiting)
                Text(verbatim: path).font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Ink.strong).lineLimit(1).truncationMode(.middle).help(edit.file)
                Spacer(minLength: 4)
                if first {
                    Text(item.subject.project).font(.system(size: 11.5)).foregroundStyle(Ink.secondary).lineLimit(1)
                    if items.count > 1 { disclosure }
                }
            }.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 6)
            event(item.subject, at: edit.finishedAt, times: times, action: Loc.t("Test passed", "Тест прошёл"),
                  icon: "checkmark.circle", ink: .working, focus: .test(edit))
            event(item.editor, at: edit.editedAt, times: times, action: Loc.t("File changed", "Файл изменён"),
                  icon: "pencil", ink: .waiting, focus: .file(edit.file))
            if let (runner, run) = rerun {
                event(runner, at: run.finishedAt, times: times, action: Loc.t("Rerun passed", "Повтор прошёл"),
                      icon: "arrow.clockwise.circle", ink: .working, focus: .rerun(edit))
            }
        }
    }

    private var disclosure: some View {
        let title = expanded ? Loc.t("Show latest edit", "Показать последнюю правку") : Loc.t("Show all edited files", "Показать все изменённые файлы")
        return Button { expanded.toggle() } label: {
            HStack(spacing: 5) {
                Text(String(items.count)).monospacedDigit()
                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.secondary)
            .padding(.horizontal, 7).frame(minHeight: 20)
            .background(theme.color(.optionOn), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(Loc.t("Files · \(items.count)", "Файлы · \(items.count)"))
    }

    private func event(_ agent: Agent, at stamp: Double, times: [Double], action: String, icon: String, ink: Ink, focus: CardFocus) -> some View {
        let selected = selected(agent.id, focus: focus)
        let title = settings.deskTitle(agent)
        let name = title == agent.vendor.title ? title : agent.vendor.title + " · " + title
        return Button { choose(.session(agent, focus: focus)) } label: {
            HStack(spacing: 8) {
                Text(Self.time(stamp, events: times))
                    .foregroundStyle(Ink.secondary).monospacedDigit().fixedSize()
                Image(systemName: icon).foregroundStyle(ink).frame(width: 14)
                Text(action).foregroundStyle(Ink.strong).fixedSize()
                Text(name).foregroundStyle(Ink.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Ink.dim).font(.system(size: 10))
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12).frame(height: 32)
            .background(selected ? theme.color(.optionOn) : .clear, in: RoundedRectangle(cornerRadius: min(theme.radius, 6)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(focus.tab == .log ? Loc.t("Show the test command", "Показать команду теста") :
                Loc.t("Show the edited file", "Показать изменённый файл"))
    }

    private func selected(_ agent: Agent.ID, focus: CardFocus) -> Bool {
        guard case let .session(id, current) = inspection, id == agent else { return false }
        if case let .test(opened)? = current, case let .test(edit) = focus {
            return edit.matchesOriginal(opened)
        }
        return current == focus
    }
}
