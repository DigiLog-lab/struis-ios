import XCTest

final class UnitDeletionUITests: XCTestCase {
    @MainActor
    func testLongPressCancelDeleteLastUnitAndEmptyState() throws {
        let app = UITestSupport.deviceApp()
        app.launchEnvironment["STRUIS_LEDGER"] = "memory"
        app.launchEnvironment["STRUIS_UNIT_DELETION_UI_TEST"] = "1"
        app.launchEnvironment["STRUIS_IOS_USE_FIXTURES"] = "0"
        // フィクスチャを切るとシミュレータの認証の迂回も切れる。CI の `STRUIS_AUTH_REQUIRED=YES` のビルドでも
        // サインイン済みとして台帳(メモリ)の単元を開けるよう、迂回だけを明示する。
        app.launchEnvironment["STRUIS_DEV_AUTH_BYPASS"] = "1"
        app.launch()
        let card = app.buttons["workbook-unit-card-unit-1"].firstMatch
        XCTAssertTrue(card.appears(timeout: 20))
        card.tap()
        XCTAssertTrue(app.navigationBars["二次関数"].appears(timeout: 5), "短いタップで単元が開く")
        app.navigationBars.buttons["単元"].tap()
        card.press(forDuration: 1)
        let delete = app.buttons["削除"].firstMatch
        XCTAssertTrue(delete.appears(timeout: 5))
        delete.tap()
        let alert = app.alerts["単元を削除しますか？"]
        XCTAssertTrue(alert.appears(timeout: 5))
        XCTAssertTrue(alert.staticTexts.element(matching: NSPredicate(format: "label CONTAINS %@", "二次関数")).exists)
        record(app, "削除確認")
        alert.buttons["キャンセル"].tap()
        XCTAssertTrue(card.appears(timeout: 5))
        card.press(forDuration: 1)
        app.buttons["削除"].firstMatch.tap()
        XCTAssertTrue(alert.appears(timeout: 5))
        alert.buttons["削除"].tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: card)
        waitForExpectations(timeout: 20)
        XCTAssertTrue(app.buttons["単元を作る"].firstMatch.appears(timeout: 5))
        XCTAssertFalse(app.buttons["workbook-subunit-sub-1"].exists)
        record(app, "最後の単元を削除")
    }

    @MainActor
    func testLargeTextConfirmationAndCancel() throws {
        let app = UITestSupport.deviceApp(arguments: ["-skip-onboarding", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        app.launchEnvironment["STRUIS_LEDGER"] = "memory"
        app.launchEnvironment["STRUIS_UNIT_DELETION_UI_TEST"] = "1"
        app.launchEnvironment["STRUIS_IOS_USE_FIXTURES"] = "0"
        // フィクスチャを切るとシミュレータの認証の迂回も切れる。CI の `STRUIS_AUTH_REQUIRED=YES` のビルドでも
        // サインイン済みとして台帳(メモリ)の単元を開けるよう、迂回だけを明示する。
        app.launchEnvironment["STRUIS_DEV_AUTH_BYPASS"] = "1"
        app.launch()
        let card = app.buttons["workbook-unit-card-unit-1"].firstMatch
        XCTAssertTrue(card.appears(timeout: 20))
        // 大きな文字では下端に一部だけ見えたカードも isHittable になる。ツールバーを避けて長押しする。
        for _ in 0..<8 where !card.isHittable || card.frame.midY > app.frame.height * 0.75 { app.swipeUp() }
        XCTAssertTrue(card.isHittable)
        record(app, "大きい文字の長押し前")
        card.press(forDuration: 1)
        let delete = app.buttons["削除"].firstMatch
        XCTAssertTrue(delete.appears(timeout: 5))
        record(app, "大きい文字の削除メニュー")
        delete.tap()
        let alert = app.alerts["単元を削除しますか？"]
        XCTAssertTrue(alert.appears(timeout: 5))
        XCTAssertTrue(alert.buttons["キャンセル"].isHittable)
        XCTAssertTrue(alert.buttons["削除"].isHittable)
        record(app, "大きい文字の削除確認")
        alert.buttons["キャンセル"].tap()
        XCTAssertTrue(card.exists)
    }

    @MainActor
    private func record(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
