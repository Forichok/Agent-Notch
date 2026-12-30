import Foundation

@main
struct TitleChecks {
    static func main() throws {
        func expect(_ ok: Bool, _ why: String) {
            if !ok { print("FAIL \(why)"); exit(1) }
        }
        let now = 1_755_015_000.0
        for vendor in Vendor.allCases {
            var log = SessionLog(id: "example", vendor: vendor)
            log.touch(now - 33)
            log.prompt = "Private sentence"
            log.desktopPrompt = "Another private sentence"
            let fallback = log.agent(now: now) { _ in "Project" }!
            expect(fallback.title == "Another private sentence", "desktop title changed")
            expect(fallback.explicitTitle == nil, "first message used as title")
            log.customTitle = "Trip planner"
            let custom = log.agent(now: now) { _ in "Project" }!
            expect(custom.explicitTitle == "Trip planner", "explicit task title lost")
            log.customTitle = nil
            log.subTitle = "Layout verifier"
            let helper = log.agent(now: now) { _ in "Project" }!
            expect(helper.explicitTitle == "Layout verifier", "missing helper name")
            log.subTitle = nil
            log.branch = "main"
            let onMain = log.agent(now: now) { _ in "Project" }!
            expect(onMain.explicitTitle == nil, "unhelpful default branch")
            var old = SessionLog(id: "old", vendor: vendor)
            old.touch(now - SessionLog.longTool - 1)
            old.turnEnded = false
            let inferred = old.agent(now: now, finishedRetention: 86_400) { _ in "Project" }!
            let unconfirmed = MobileSources.notchHost(agents: [inferred], name: "Mac", now: now)
            expect(unconfirmed.agents[0].state == .unknown, "retention inflates the number of active agents")
            old.live = ClaudeLive(status: "busy", waitingFor: nil, name: nil, alive: true)
            let running = old.agent(now: now, finishedRetention: 86_400) { _ in "Project" }!
            let confirmed = MobileSources.notchHost(agents: [running], name: "Mac", now: now)
            expect(confirmed.agents[0].state == .working, "healthy long-running process hidden")
        }
        var hooks = HookState()
        var oldestLog = Agent(id: "a", vendor: .claude, title: "One", state: .working, project: "P")
        oldestLog.lastAt = now - 1_200
        let newerLog = Agent(id: "b", vendor: .claude, title: "Two", state: .working, project: "P")
        _ = hooks.receive(HookEvent(vendor: .claude, name: "PermissionRequest", sessionId: "b",
                                    tool: "Bash"), ticket: 2, now: now - 600)
        _ = hooks.receive(HookEvent(vendor: .claude, name: "Notification", sessionId: "a",
                                    notificationType: "permission_prompt"), ticket: nil, now: now - 10)
        let agents = hooks.apply(to: [oldestLog, newerLog], now: now) { _ in "P" }
        let host = MobileSources.notchHost(agents: agents, name: "Mac", now: now)
        expect(host.agents[0].updatedAt == oldestLog.lastAt, "overwrote the time of the last log entry")
        expect(host.agents[0].waitingSince == now - 10 && host.agents[1].waitingSince == now - 600,
               "pending requests and on-screen permission prompts should use their own times")
        expect(host.agents[1].priority < host.agents[0].priority, "old log activity should not move a new request to the top")
        print("OK mobile task provenance, active status, request times and desktop fallback")
    }
}
