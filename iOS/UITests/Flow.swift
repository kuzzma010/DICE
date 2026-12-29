import XCTest

final class Flow: XCTestCase {
    let app = XCUIApplication()
    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-testing", "-clear"]
        app.launch()
    }
    func tap(_ key: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.buttons[key].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 8), "Missing \(key)", file: file, line: line)
        element.tap()
    }
    func capture(_ label: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = label
        shot.lifetime = .keepAlways
        add(shot)
    }
    func testPlay() {
        tap("new")
        tap("kuzma")
        tap("offline")
        tap("count6")
        let name = app.textFields["name0"]
        name.tap()
        name.typeText("Alice\n")
        tap("start")
        tap("roll")
        XCTAssertTrue(app.buttons["die0"].waitForExistence(timeout: 8))
        capture("Throw")
        tap("die0")
        tap("die2")
        capture("Selection")
        tap("roll")
        XCTAssertTrue(app.buttons["die0"].waitForExistence(timeout: 8))
        tap("die3")
        tap("roll")
        XCTAssertTrue(app.buttons["die0"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["roll"].exists)
        tap("scores")
        capture("Scores")
        let pair = app.buttons["cell0_pair"]
        XCTAssertTrue(pair.waitForExistence(timeout: 5))
        if !pair.isHittable { app.swipeUp() }
        tap("cell0_pair")
        tap("confirm")
        XCTAssertTrue(app.buttons["roll"].waitForExistence(timeout: 6))
        tap("home")
        app.terminate()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        tap("resume")
        tap("scores")
        XCTAssertTrue(app.buttons["rename1"].waitForExistence(timeout: 5))
        tap("closeSheet")
    }
    func testResultsAndNewGame() {
        app.terminate()
        app.launchArguments = ["-ui-testing", "-clear", "-last-turn"]
        app.launch()
        tap("resume")
        tap("scores")
        tap("cell0_ones")
        tap("confirm")
        XCTAssertTrue(app.staticTexts["ПОБЕДИТЕЛЬ"].waitForExistence(timeout: 5))
        capture("Results")
        tap("another")
        XCTAssertTrue(app.buttons["koro"].waitForExistence(timeout: 5))
    }

    func testSetup() {
        tap("guide")
        app.navigationBars.buttons.firstMatch.tap()
        tap("settings")
        for key in ["sound", "haptics", "quality"] {
            let item = app.switches[key].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 4))
            item.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        app.navigationBars.buttons.firstMatch.tap()
        tap("join")
        XCTAssertTrue(app.textFields["code"].waitForExistence(timeout: 3))
        app.navigationBars.buttons.firstMatch.tap()
        tap("new")
        tap("koro")
        tap("online")
        tap("count4")
        tap("start")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8))
        app.alerts.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        tap("offline")
        for i in 2...6 { tap("count\(i)") }
        tap("count2")
        tap("start")
        tap("scores")
        tap("cell0_ones")
        let field = app.alerts.textFields.firstMatch
        field.typeText("-2")
        app.alerts.buttons["Сохранить"].tap()
        XCTAssertTrue(app.staticTexts["-52"].firstMatch.waitForExistence(timeout: 3))
        tap("closeSheet")
        tap("player")
        app.buttons["Игрок 2"].firstMatch.tap()
        tap("roll")
        XCTAssertTrue(app.buttons["die0"].waitForExistence(timeout: 8))
        tap("scores")
        XCTAssertFalse(app.buttons["cell1_pair"].isEnabled)
    }
}
