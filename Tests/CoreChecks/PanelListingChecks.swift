import Foundation

struct PanelListingChecks {
    private let agents = [
        Agent(id: "main", vendor: .claude, title: "Upload", state: .working, project: "Café", branch: "feature/video"),
        Agent(id: "child", vendor: .codex, title: "Types", state: .working, project: "Café", parentId: "main", activity: "check schema"),
        Agent(id: "done", vendor: .glm, title: "Docs", state: .done, project: "Café", parentId: "main"),
        Agent(id: "review", vendor: .claude, title: "Review", state: .waiting, project: "Library", ask: "git status"),
        Agent(id: "bad", vendor: .codex, title: "Build", state: .error, project: "Library"),
    ]
    private func list(_ scope: PanelScope = .all, _ text: String = "", pinned: [String] = []) -> PanelListing {
        PanelListing(projects: Tree.build(agents), scope: scope, query: text, pinned: pinned)
    }
    func attention() {
        let all = list()
        XCTAssertEqual(all.attention.map(\.agent.id), ["bad", "review"])
        XCTAssertEqual(all.projects.flatMap(\.all).map(\.id), ["main", "child", "done"])
        XCTAssertEqual(list(.attention).projects.count, 0)
        XCTAssertEqual(list(.working).projects.flatMap(\.all).map(\.id), ["main", "child"])
        XCTAssertEqual(list(.done).projects.flatMap(\.all).map(\.id), ["main", "done"])
        XCTAssertEqual(list(.done).firstMatch?.id, "done")
        XCTAssertEqual(list(.working, "missing", pinned: ["review"]).attention.map(\.agent.id), ["review"])
        XCTAssertNil(list(.working, "missing", pinned: ["review"]).firstMatch)
    }
    func search() {
        let sub = list(.all, "   CAFE  schema codex ")
        XCTAssertEqual(sub.projects.flatMap(\.all).map(\.id), ["main", "child"])
        XCTAssertEqual(sub.firstMatch?.id, "child")
        XCTAssertEqual(list(.all, "video").firstMatch?.id, "main")
        XCTAssertEqual(list(.all, "git status").firstMatch?.id, "review")
        XCTAssertEqual(list(.all, " GLM ").firstMatch?.id, "done")
        XCTAssertEqual(list(.all, "  ").projects, list().projects)
    }
    func orderAndHidden() {
        let queue = list(.all, "", pinned: ["review", "bad"])
        XCTAssertEqual(queue.firstMatch?.id, "review")
        XCTAssertEqual(list(.all, "Build", pinned: ["review", "bad"]).firstMatch?.id, "bad")
        let hidden = PanelListing(projects: Tree.build(agents), scope: .all, query: "schema", pinned: [], hideChildren: true)
        XCTAssertNil(hidden.firstMatch)
        XCTAssertTrue(hidden.projects.isEmpty)
        let held = PanelListing(projects: Tree.build(agents), scope: .all, query: "none", pinned: ["child"], hideChildren: true)
        XCTAssertEqual(held.attention.map(\.id), ["child"])
    }
    func nestedRequests() {
        var source = agents
        source[1].state = .waiting
        let listed = PanelListing(projects: Tree.build(source), scope: .all, query: "", pinned: ["child"])
        XCTAssertEqual(listed.attention.first(where: { $0.agent.id == "child" })?.parent, "Upload")
        XCTAssertEqual(listed.projects.flatMap(\.all).map(\.id), ["main", "done"])
        source[0].state = .waiting
        source[0].hasPendingAsk = true
        let family = PanelListing(projects: Tree.build(source), scope: .all, query: "", pinned: ["main", "child"])
        XCTAssertEqual(family.projects.first?.sessions.first?.kids.map(\.id), ["done"])
        XCTAssertEqual(family.attention.filter { $0.agent.id == "main" }.count, 1)
        XCTAssertNil(family.treeSelection("main"))
        XCTAssertEqual(family.treeSelection("done"), "done")
    }
}

extension PanelListingChecks {
    func focusAndKeyboard() {
        let projects = Tree.build(agents)
        for source in [projects, ListFilter.sections(projects, grouped: false, order: .attention)] {
            let focus = PanelListing(projects: source, scope: .all, query: "", pinned: ["review"], focus: "Café")
            XCTAssertEqual(focus.attention.map(\.id), ["review", "bad"])
            XCTAssertEqual(focus.matches.map(\.id), ["main", "child", "done"])
            XCTAssertEqual(focus.target(after: "main", step: -1)?.id, "done")
            XCTAssertEqual(focus.target(after: "done", step: 1)?.id, "main")
            XCTAssertEqual(focus.target(after: "gone", step: 0)?.id, "main")
            let elsewhere = PanelListing(projects: source, scope: .all, query: "", pinned: [], focus: "Library")
            XCTAssertTrue(elsewhere.projects.isEmpty)
            XCTAssertEqual(elsewhere.matches.map(\.id), ["bad", "review"])
        }
        let kids = list(.all, "schema", pinned: ["review"])
        XCTAssertEqual(kids.matches.map(\.id), ["child"])
        XCTAssertNil(list(.all, "zzz", pinned: ["bad"]).target(after: nil, step: 1))
        XCTAssertEqual(list(.all, "", pinned: ["review"]).matches.map(\.id), ["review", "bad", "main", "child", "done"])
    }
}
