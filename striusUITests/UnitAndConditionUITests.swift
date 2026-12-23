import UIKit
import XCTest

/// 実際の画面で、使い捨ての台帳とモックの出題だけを使う。
final class UnitAndConditionUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["STRUIS_PAGE_SHOTS"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // タイムラインのカード切替とガラスの動きが収まった画面を残す。
        Thread.sleep(forTimeInterval: 1)
        try app.screenshot().pngRepresentation.write(to: directory.appendingPathComponent(name + ".png"))
    }

    @MainActor
    func testRangeSelection() throws { try selectRange(large: false) }

    @MainActor
    func testLargeRangeSelection() throws { try selectRange(large: true) }

    @MainActor
    private func selectRange(large: Bool) throws {
        let app = UITestSupport.deviceApp(arguments: large ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : [])
        app.launchEnvironment["STRUIS_START_SCREEN"] = nil
        app.launchEnvironment["STRUIS_LEDGER"] = "memory"
        app.launchEnvironment["STRUIS_ONBOARDING_START"] = "intent"
        app.launchEnvironment["STRUIS_ONBOARDING_GRADE"] = "中3"
        app.launch()
        let range = app.buttons["onboarding-intent-range"].firstMatch
        XCTAssertTrue(range.appears(timeout: 20))
        range.tap()
        let next = app.buttons["onboarding-unit-next"].firstMatch
        XCTAssertTrue(next.appears(timeout: 10))
        XCTAssertFalse(next.isEnabled)
        let prefix = large ? "large" : "on-unit"
        try shot(app, prefix + "-empty")
        var previous: XCUIElement?
        for (index, title) in ["式の展開と因数分解", "相似な図形", "標本調査"].enumerated() {
            let row = app.buttons[title].firstMatch
            for _ in 0..<5 where !row.isHittable { app.swipeUp() }
            XCTAssertTrue(row.isHittable)
            row.tap()
            XCTAssertTrue(row.isSelected)
            if let previous, previous.exists { XCTAssertFalse(previous.isSelected) }
            XCTAssertTrue(next.isEnabled)
            try shot(app, prefix + "-\(index)")
            previous = row
        }
        next.tap()
        XCTAssertTrue(app.buttons["2週間くらい"].firstMatch.appears(timeout: 5))
        app.buttons["onboarding-back"].firstMatch.tap()
        XCTAssertTrue(next.appears(timeout: 5))
        XCTAssertTrue(next.isEnabled)
    }

    @MainActor
    func testHeavyScroll() throws {
        let app = UITestSupport.deviceApp(arguments: ["-skip-onboarding", "-persona-heavy"])
        app.launchEnvironment["STRUIS_LEDGER"] = "memory"
        app.launch()
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'workbook-subunit-'"))
        XCTAssertTrue(rows.firstMatch.appears(timeout: 35))
        try shot(app, "heavy")
        // iPad は中央が 2 列の間。見えている小単元の上を縦に動かし、同じ行の移動量を測る。
        let gap = rows.element(boundBy: 1).frame.minY - rows.firstMatch.frame.maxY
        XCTAssertEqual(gap, 10, accuracy: 1)
        let fourth = rows.element(boundBy: 3)
        XCTAssertTrue(fourth.isHittable)
        let anchor = app.descendants(matching: .any)[fourth.identifier].firstMatch
        let y = anchor.frame.midY
        let start = anchor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -180)),
                    withVelocity: 400, thenHoldForDuration: 0.3)
        XCTAssertLessThan(anchor.frame.midY, y - 80)
        let cards = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'workbook-unit-card-'"))
        func visibleCard() -> Bool { cards.allElementsBoundByIndex.contains { $0.isHittable } }
        for _ in 0..<6 where !visibleCard() { app.swipeUp() }
        XCTAssertTrue(visibleCard())
        try shot(app, "heavy-scroll")
    }

    @MainActor
    func testHeavySwipeUsesSelectedParent() throws {
        let app = UITestSupport.deviceApp(arguments: ["-skip-onboarding", "-persona-heavy"])
        app.launchEnvironment["STRUIS_LEDGER"] = "memory"
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS '微分法の小単元1'")).firstMatch
        XCTAssertTrue(row.appears(timeout: 35))
        row.swipeLeft()
        try shot(app, "heavy-swipe")
        app.buttons["削除"].firstMatch.tap()
        let alert = app.alerts["単元を削除しますか？"]
        XCTAssertTrue(alert.appears(timeout: 5))
        XCTAssertTrue(alert.staticTexts.element(matching: NSPredicate(format: "label CONTAINS '「微分法」'")).exists)
        try shot(app, "heavy-confirm")
        alert.buttons["キャンセル"].tap()
        XCTAssertTrue(row.exists)
    }

    @MainActor
    func testSwipeBetweenListsAndDeleteParent() throws {
        let app = UITestSupport.deviceApp()
        app.launchEnvironment["STRUIS_LEDGER"] = "memory"
        app.launchEnvironment["STRUIS_UNIT_DELETION_UI_TEST"] = "1"
        app.launchEnvironment["STRUIS_IOS_USE_FIXTURES"] = "0"
        app.launchEnvironment["STRUIS_DEV_AUTH_BYPASS"] = "1"
        app.launch()
        let card = app.buttons["workbook-unit-card-unit-1"].firstMatch
        let now = app.buttons["workbook-subunit-sub-1"].firstMatch
        let delete = app.buttons.matching(identifier: "削除")
        let alert = app.alerts["単元を削除しますか？"]
        XCTAssertTrue(card.appears(timeout: 20))
        XCTAssertTrue(now.isHittable)
        try shot(app, "swipe-0")
        let closedX = card.frame.minX
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        // 長押しにならない時間で 20pt 動かし、減速が終わった位置とボタンの両方を確認する。
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -20, dy: 0)),
                    withVelocity: 200, thenHoldForDuration: 0.15)
        try shot(app, "swipe-short")
        XCTAssertTrue(delete.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertEqual(delete.count, 0)
        XCTAssertEqual(card.frame.minX, closedX, accuracy: 1)
        card.swipeLeft()
        XCTAssertTrue(delete.firstMatch.isHittable)
        XCTAssertFalse(alert.exists)
        try shot(app, "swipe-1")
        card.swipeRight()
        try shot(app, "swipe-2")
        XCTAssertTrue(delete.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertEqual(delete.count, 0)
        XCTAssertEqual(card.frame.minX, closedX, accuracy: 1)
        card.swipeLeft()
        now.swipeLeft()
        XCTAssertEqual(delete.count, 1)
        XCTAssertTrue(now.frame.contains(CGPoint(x: now.frame.midX, y: delete.firstMatch.frame.midY)))
        try shot(app, "swipe-3")
        delete.firstMatch.tap()
        XCTAssertTrue(alert.appears(timeout: 5))
        XCTAssertTrue(alert.staticTexts.element(matching: NSPredicate(format: "label CONTAINS '二次関数'")).exists)
        try shot(app, "swipe-4")
        alert.buttons["キャンセル"].tap()
        XCTAssertTrue(card.exists && now.exists)
        try shot(app, "swipe-5")
        now.swipeLeft()
        delete.firstMatch.tap()
        alert.buttons["削除"].tap()
        // 「単元を作る」は削除前のヘッダーにもある。台帳更新による両方の行の消失を待つ。
        XCTAssertTrue(card.waitForNonExistence(timeout: 20))
        XCTAssertTrue(now.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["単元を作る"].firstMatch.appears(timeout: 5))
        XCTAssertFalse(card.exists || now.exists)
        try shot(app, "swipe-6")
    }

    @MainActor
    func testNextProblemAndHowto() throws { try openHowto(number: 2) }

    @MainActor
    func testThirdProblemAndHowto() throws { try openHowto(number: 3) }

    @MainActor
    private func openHowto(number: Int) throws {
        let app = UITestSupport.deviceApp()
        app.launchEnvironment["STRUIS_START_SCREEN"] = nil
        app.launchEnvironment["STRUIS_LEDGER"] = "memory"
        app.launch()
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        func advance() {
            if UIDevice.current.userInterfaceIdiom == .pad {
                let ink = element("timeline-ink")
                XCTAssertTrue(ink.appears(timeout: 10))
                ink.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.45))
                    .press(forDuration: 0.05, thenDragTo: ink.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
                app.buttons["timeline-send"].pullUp()
                let next = app.buttons["timeline-next"]
                XCTAssertTrue(next.appears(timeout: 40))
                next.tap()
            } else {
                element("timeline-next-strip").swipeUp()
            }
        }
        XCTAssertTrue(element("timeline-prompt").appears(timeout: 40))
        if number == 2 { try shot(app, "first") }
        advance()
        XCTAssertTrue(element("timeline-previous").appears(timeout: 10))
        if number == 2 {
            try shot(app, "second")
        } else {
            advance()
            try shot(app, "third")
        }
        let open = app.buttons["timeline-howto-open"].firstMatch
        XCTAssertTrue(open.appears(timeout: 5))
        open.tap()
        let solve = app.buttons["timeline-howto-solve"].firstMatch
        XCTAssertTrue(solve.appears(timeout: 5))
        try shot(app, "howto-\(number)")
        XCTAssertTrue(solve.isHittable)
        XCTAssertLessThanOrEqual(solve.frame.maxY, app.frame.maxY)
        if number == 3, app.frame.height < 750 {
            let steps = app.scrollViews["timeline-howto-steps"].firstMatch
            let before = solve.frame
            steps.swipeUp()
            XCTAssertEqual(solve.frame, before)
            try shot(app, "howto-scrolled")
        }
        solve.tap()
        XCTAssertTrue(element("timeline-prompt").appears(timeout: 10))
        XCTAssertFalse(solve.exists)
        try shot(app, "same-form-\(number)")
    }
}
