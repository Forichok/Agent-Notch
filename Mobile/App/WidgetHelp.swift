import SwiftUI
import UIKit
import WidgetKit

struct WidgetHelp: View {
    private enum Screen { case home, lock }

    @Environment(Roster.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var screen = Screen.home

    var body: some View {
        GeometryReader { geometry in
            let wide = UIDevice.current.userInterfaceIdiom == .pad && geometry.size.width >= 480
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    let options = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
                    options {
                        tab(.home, tr("Home", "Домой"), icon: "house")
                        tab(.lock, tr("Lock Screen", "Блокировка"), icon: "lock")
                    }
                    .padding(4)
                    .background(Harbor.rule, in: RoundedRectangle(cornerRadius: 18))

                    if screen == .home {
                        homePreview(wide: wide)
                        Text(homeInstructions)
                    } else {
                        lockPreview
                        Text(tr("Touch and hold the Lock Screen, tap Customize and choose Lock Screen. Tap the widget area and select Agent Notch.",
                                "Удерживайте экран блокировки. Нажмите «Настроить» и выберите экран блокировки. Коснитесь области виджетов и добавьте Agent Notch."))
                    }
                    Label {
                        if screen == .home {
                            Text(tr("This preview includes every computer. To follow one, select it in the widget settings.",
                                    "Здесь выбраны «Все машины». Чтобы следить за одной машиной, выберите её в настройках виджета."))
                        } else {
                            Text(tr("The Lock Screen hides names and tasks. A clock marks data that may be out of date.",
                                    "Имена агентов и задачи скрыты. Часы означают, что данные могли устареть."))
                        }
                    } icon: {
                        Image(systemName: screen == .home ? "desktopcomputer" : "eye.slash").accessibilityHidden(true)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Harbor.secondary)
                }
                .frame(maxWidth: 700)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(tr("Widgets", "Виджеты"))
        .navigationBarTitleDisplayMode(.inline)
        .background(Harbor.base.ignoresSafeArea())
    }

    private func tab(_ target: Screen, _ name: String, icon: String) -> some View {
        let selected = screen == target
        return Button {
            screen = target
        } label: {
            Label(name, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Harbor.accent : Harbor.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? Harbor.card : .clear, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(target == .home ? "guide.home" : "guide.lock")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var homeInstructions: String {
        let add: String
        if #available(iOS 18, *) {
            add = tr("Edit → Add Widget", "«Изменить» → «Добавить виджет»")
        } else {
            add = tr("+", "«+»")
        }
        return tr("Touch and hold an empty spot on the Home Screen. Tap \(add) and choose Agent Notch. Tap an agent to open its card.",
                  "Удерживайте пустое место на экране «Домой». Нажмите \(add) и выберите Agent Notch. Коснитесь агента, чтобы открыть карточку.")
    }

    private func homePreview(wide: Bool) -> some View {
        Glance(feed: model.feed, machine: nil, family: wide ? .systemExtraLarge : .systemMedium, date: .now) {
            Button {
                Task { await model.update() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 44, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.updating)
            .accessibilityLabel(tr("Refresh agents", "Обновить список"))
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let route = MobileRoute(url: url) else { return .discarded }
            model.open(route)
            return .handled
        })
        .tint(Harbor.text)
        .frame(height: wide ? 300 : 168)
        .background(Harbor.night, in: RoundedRectangle(cornerRadius: 22))
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private var lockPreview: some View {
        let board = model.fullBoard
        let summary = model.feed.snapshot == nil || board.groups.isEmpty
            ? tr("No data", "Нет данных")
            : tr("\(board.attention) need attention, \(board.working) working",
                 "Требуют внимания \(board.attention), в работе \(board.working)")
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 22))
        return Button {
            model.open(board.lockRoute)
        } label: {
            layout {
                Glance(feed: model.feed, machine: nil, family: .accessoryRectangular, date: .now) { EmptyView() }
                Glance(feed: model.feed, machine: nil, family: .accessoryCircular, date: .now) { EmptyView() }
                    .padding(12)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 140)
            .foregroundStyle(Harbor.text)
            .background(Harbor.night, in: RoundedRectangle(cornerRadius: 22))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(board.attention > 0
                           ? tr("Show agents that need attention", "Показать агентов, которым нужно внимание")
                           : tr("Show all agents", "Показать всех агентов"))
        .accessibilityIdentifier("guide.attention")
    }
}
