import XCTest

final class FluencyLabUITests: XCTestCase {
    @MainActor
    func testParityAndNumericAnswersAdvance() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-fluency-lab"]
        app.launchEnvironment["STRUIS_DEVICE_RUNTIME"] = "0"
        app.launch()
        let correct = app.buttons["fluency-option-偶関数"]
        XCTAssertTrue(correct.waitForExistence(timeout: 20))
        correct.tap()
        let progress = app.staticTexts["fluency-progress"]
        let advanced = NSPredicate(format: "label == %@", "2 / 12")
        expectation(for: advanced, evaluatedWith: progress)
        waitForExpectations(timeout: 10)
        app.terminate()
        app.launchArguments = ["-fluency-lab", "-fluency-number"]
        app.launch()
        let key = app.buttons["fluency-key-2"]
        XCTAssertTrue(key.waitForExistence(timeout: 20))
        key.tap()
        app.buttons["fluency-submit"].tap()
        expectation(for: advanced, evaluatedWith: app.staticTexts["fluency-progress"])
        waitForExpectations(timeout: 10)
    }
}
