import Foundation
import NotchCore

@MainActor
func checkReturnToDesk() throws {
    let start = Date(timeIntervalSince1970: 1_798_500_000)
    func time(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
    func expect(_ success: Bool, _ why: String) throws {
        guard success else { throw NSError(domain: "Return", code: 1, userInfo: [NSLocalizedDescriptionKey: why]) }
    }
    let agents = [("1", "Maps"), ("2", "Tiles"), ("3", "Maps")]
        .map { Agent(id: $0.0, vendor: .codex, title: $0.0, state: .done, project: $0.1) }
    let grouped = DeskGroup.grouped(agents, by: \.project)
    try expect(grouped.map(\.id) == ["Maps", "Tiles"] && grouped.first?.items.map(\.id) == ["1", "3"],
               "Day groups changed the order of the latest results")
    var away = DeskAbsence()
    away.observe(now: start, idle: 0)
    away.observe(now: time(1_740), idle: 1_740)
    try expect(away.take(at: time(1_799), reviewed: start, events: [time(500)]) == nil,
               "A short coffee break intercepted search")
    away.observe(now: time(3_550), idle: 1_751)
    try expect(away.take(at: time(3_599), reviewed: start, events: [time(3_000)]) == time(1_799),
               "Return between samples missed the 30-minute threshold")
    try expect(away.take(at: time(3_600), reviewed: start, events: [time(3_000)]) == nil,
               "Reopening after a recap did not go straight to search")
    away.observe(now: time(5_460), idle: 1_860)
    away.observe(now: time(5_520), idle: 10)
    try expect(away.take(at: time(5_530), reviewed: start, events: [time(3_400)]) == nil,
               "An old unread event intercepted search on a quiet return")
    away.observe(now: time(7_460), idle: 1_930)
    away.observe(now: time(7_520), idle: 5)
    try expect(away.take(at: time(7_550), reviewed: time(6_900), events: [time(7_200)]) == time(6_900),
               "Activity already marked read was included, or a late event was missed")
    away.observe(now: time(9_350), idle: 1_800)
    try expect(away.take(at: time(9_351), reviewed: time(9_349), events: [time(9_349)]) == nil,
               "Acknowledged changes reopened the recap")
    var busy = DeskAbsence()
    for i in 0...45 { busy.observe(now: time(Double(i * 60)), idle: 3) }
    try expect(busy.take(at: time(2_710), reviewed: start, events: [time(2_705)]) == nil,
               "A long gap between shortcuts is not a break from the Mac")
    busy.observe(now: time(4_600), idle: 1_890)
    busy.observe(now: time(4_660), idle: 5)
    try expect(busy.take(at: time(5_100), reviewed: start, events: [time(5_005)]) == nil,
               "Activity after the return triggered an empty recap")
}
