import XCTest

@MainActor
final class AgentNotchUITests: XCTestCase {
    let app = XCUIApplication()
    private let mac = "54782679ab58231640e435541fb73558"
    private let studio = "2b0fc4df5891edabe797aa2abf8ee3d8"
    private let atlas = "707bb73b5d7623998eff75d15ded084c"
    private let beacon = "b8ceff3aea8b274ca4dd322b6a397266"
    private let north = "c86da9eacc65fb215a0e43fde8a4d2ab"
    private let helper = "497ded5764fcb09513f6e678a7c31a50"

    private func start(_ scene: String? = "demo", language: String = "en") throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Simulated fixtures only")
        #else
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "ru" ? "ru_RU" : "en_US"]
        if let scene { app.launchArguments += ["-NotchFixture", scene] }
        app.launch()
        #endif
    }

    private func shot(_ name: String) {
        let photo = XCTAttachment(screenshot: app.screenshot())
        photo.name = name
        photo.lifetime = .keepAlways
        add(photo)
    }

    private func row(_ host: String, _ id: String) -> XCUIElement {
        app.buttons["agent.\(host).\(id)"].firstMatch
    }

    private func open(_ route: String) {
        app.open(URL(string: "agentnotch://" + route)!)
    }

    func testOnboardingAndExample() throws {
        try start("reset", language: "ru")
        let example = app.buttons["welcome.example"]
        XCTAssertTrue(example.waitForExistence(timeout: 12))
        shot("connect")
        example.tap()
        XCTAssertTrue(row(mac, atlas).waitForExistence(timeout: 6))
        shot("overview")
        app.buttons["agents.settings"].tap()
        let widgets = app.buttons["settings.widgets"]
        XCTAssertTrue(widgets.waitForExistence(timeout: 6))
        widgets.tap()
        XCTAssertTrue(app.navigationBars["Виджеты"].waitForExistence(timeout: 6))
        let home = app.buttons["guide.home"]
        let lock = app.buttons["guide.lock"]
        XCTAssertTrue(home.waitForExistence(timeout: 6))
        XCTAssertTrue(home.isSelected)
        shot("widgetHelp")
        lock.tap()
        let counts = app.buttons["guide.attention"]
        XCTAssertTrue(counts.waitForExistence(timeout: 6))
        XCTAssertTrue(lock.isSelected)
        XCTAssertTrue(counts.label.contains("2"))
        XCTAssertTrue(counts.label.contains("5"))
        XCTAssertFalse(counts.label.contains("Atlas"))
        XCTAssertFalse(counts.label.contains("MacBook"))
        shot("widgetCounts")
        home.tap()
        XCTAssertTrue(counts.waitForNonExistence(timeout: 6))
        lock.tap()
        XCTAssertTrue(counts.waitForExistence(timeout: 6))
        counts.tap()
        XCTAssertTrue(row(mac, atlas).waitForExistence(timeout: 6))
        XCTAssertTrue(row(studio, beacon).exists)
        XCTAssertFalse(row(mac, north).exists)
    }

    func testKeychainAndReopen() throws {
        try start("keychain")
        XCTAssertTrue(row(mac, atlas).waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        try start(nil)
        XCTAssertTrue(row(studio, beacon).waitForExistence(timeout: 10))
    }

    func testOpeningAWidgetLinkAndSeeingChanges() throws {
        try start("reset", language: "ru")
        XCTAssertTrue(app.buttons["welcome.example"].waitForExistence(timeout: 10))
        try start("demo", language: "ru")
        XCTAssertTrue(row(mac, atlas).waitForExistence(timeout: 12))
        row(mac, atlas).tap()
        XCTAssertTrue(app.staticTexts["card.firstVisit"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["card.copy"].exists)
        shot("agent")
        try start("advanced", language: "ru")
        open("agent/\(mac)/\(atlas)")
        XCTAssertTrue(app.staticTexts["card.delta"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["card.delta"].label, "Ждёт ответа  →  Тестирует")
        shot("delta")
        open("agent/\(studio)/\(atlas)")
        XCTAssertTrue(app.buttons["Все агенты"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["card.copy"].exists)
        open("agent/\(studio)/\(beacon)")
        XCTAssertTrue(app.buttons["card.copy"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["card.task"].label, "Выбрать звук сигнала")
    }

    func testMachineAndAttention() throws {
        try start()
        XCTAssertTrue(row(mac, atlas).waitForExistence(timeout: 12))
        open("host/\(studio)")
        XCTAssertTrue(row(studio, beacon).waitForExistence(timeout: 5))
        XCTAssertTrue(row(mac, atlas).waitForNonExistence(timeout: 5))
        open("attention")
        XCTAssertTrue(row(mac, atlas).waitForExistence(timeout: 5))
        XCTAssertTrue(row(studio, beacon).exists)
        XCTAssertFalse(row(mac, north).exists)
        open("attention/\(studio)")
        XCTAssertTrue(row(studio, beacon).waitForExistence(timeout: 5))
        XCTAssertTrue(row(mac, atlas).waitForNonExistence(timeout: 5))
    }

    func testHelperAndSearch() throws {
        try start()
        XCTAssertTrue(row(mac, north).waitForExistence(timeout: 12))
        XCTAssertFalse(row(mac, helper).exists)
        app.buttons["agents.search"].tap()
        let query = app.textFields["agents.query"]
        XCTAssertTrue(query.waitForExistence(timeout: 6))
        query.tap()
        query.typeText("deep links")
        XCTAssertTrue(row(mac, helper).waitForExistence(timeout: 5))
        row(mac, helper).tap()
        XCTAssertTrue(app.staticTexts["card.task"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["card.task"].label, "Test deep links")
        XCTAssertFalse(app.buttons["card.copy"].exists)
    }

    func testNoSessionIDAndPrivacy() throws {
        try start("long")
        XCTAssertTrue(row(mac, atlas).waitForExistence(timeout: 12))
        row(mac, atlas).tap()
        XCTAssertTrue(app.staticTexts["card.task"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["card.copy"].exists)
        shot("temporary")
        try start("masked")
        XCTAssertTrue(row(mac, atlas).waitForExistence(timeout: 12))
        let page = app.debugDescription
        for word in ["Atlas","MacBook Pro","Studio PC","Review the map export","Beacon"] {
            XCTAssertFalse(page.contains(word))
        }
        shot("masked")
    }
}
