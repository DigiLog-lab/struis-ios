import UIKit
import XCTest

/// iPhone のページ単位の撮影(2026-12-14): 5 問を紙に解いて、⑸ で 1 枚撮り、このページの結果へ(AI はモック)。
/// `STRUIS_PAGE_SHOTS` に場所を渡すと、途中の画面をそこへ撮る(前後比較の画像に使う)。
final class TimelinePageCaptureUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testFivePagesProblemsThenOnePhotoShowsThePageResult() throws {
        try driveTimelinePage(reachingGoal: false)
    }
}

extension XCTestCase {
    /// 区切りの回帰テストでも、iPhone では実際のページ採点から次のページまで通す。
    @MainActor
    func driveTimelinePage(reachingGoal: Bool) throws {
        let app = UITestSupport.deviceApp(arguments: ["-skip-onboarding"])
        if reachingGoal {
            app.launchEnvironment["STRUIS_MOCK_TIMELINE_SEED_MARKS"] = "quad.vertex_form:oxoo"
            app.launchEnvironment["STRUIS_MOCK_TIMELINE_GRADED_SKILL"] = "quad.vertex_form"
        }
        // 起動の画面はタイムライン(ほかの UI テストは単元のホームから始める)。
        app.launchEnvironment["STRUIS_START_SCREEN"] = nil
        app.launchEnvironment["STRUIS_TEST_CAPTURE_FINISH_SECONDS"] = UITestSupport.captureFinishSecondsWithoutRace
        // 番号ごとの判定(`TEST_RUNNER_STRUIS_MOCK_TIMELINE_PAGE_GRADES=correct,wrong,partial,...`)。結果の行の × と途中に誤りを撮る時。
        let grades: String? = ProcessInfo.processInfo.environment["STRUIS_MOCK_TIMELINE_PAGE_GRADES"].flatMap { $0.isEmpty ? nil : $0 }
        if let grades { app.launchEnvironment["STRUIS_MOCK_TIMELINE_PAGE_GRADES"] = grades }
        app.launch()
        let out: String? = ProcessInfo.processInfo.environment["STRUIS_PAGE_SHOTS"].flatMap { $0.isEmpty ? nil : $0 }
        if let out { try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true) }
        func shot(_ name: String) {
            let screenshot = XCUIScreen.main.screenshot()
            let image = XCTAttachment(screenshot: screenshot)
            image.name = name
            image.lifetime = .keepAlways
            add(image)
            if let out { try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png")) }
        }
        func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

        // ⑴: ページの器(1 / 5)と「あとで」。自分で丸付けの「答え」は出ない。
        let vessel = element("timeline-page-vessel")
        XCTAssertTrue(vessel.appears(timeout: 40), "ページの器が出ない")
        XCTAssertEqual(vessel.label, "このページは全5問、現在1問目")
        XCTAssertTrue(app.buttons["timeline-later"].exists, "「あとで」が出ない")
        XCTAssertFalse(app.buttons["timeline-answer"].exists, "iPhone のページの間に自分で丸付けの「答え」が出た")
        XCTAssertTrue(element("timeline-page-number").exists, "番号のチップが出ない")
        XCTAssertTrue(element("timeline-prompt").appears(timeout: 20), "⑴ の問題が出ない")
        sleep(1)
        shot("1-first")

        // ⑵ は「あとで」、ほかは下の帯を上に送って ⑸ まで進む。タップで答えるカードはページの外なので飛ばす。
        let strip = element("timeline-next-strip")
        var postponed = false
        var shotNumbers: Set<Int> = [1]
        for _ in 0..<20 {
            if app.buttons["timeline-capture"].exists { break }
            if vessel.exists {
                // ⑵〜⑷ の画面も撮る(⑴ は上で撮った)。
                if let number = (2...4).first(where: { vessel.label.contains("現在\($0)問目") }), !shotNumbers.contains(number) {
                    shotNumbers.insert(number)
                    sleep(1)
                    shot("1-page-\(number)")
                }
                if !postponed, vessel.label.contains("現在2問目") {
                    app.buttons["timeline-later"].tap()
                    postponed = true
                } else {
                    strip.swipeUp()
                }
            } else if app.buttons["timeline-skip"].exists {
                app.buttons["timeline-skip"].tap()
            }
            _ = app.buttons["timeline-capture"].waitForExistence(timeout: 2)
        }
        let capture = app.buttons["timeline-capture"]
        XCTAssertTrue(capture.appears(timeout: 5), "⑸ で「撮る」に変わらない")
        XCTAssertTrue(postponed, "⑵ で「あとで」を押せなかった")
        XCTAssertTrue(element("timeline-strip-capture-next").exists, "⑸ の帯が「撮ると次のページ」にならない")
        shot("2-fifth")

        // 撮る: 引いてカメラを開く。案内は「1ページ全体を撮ってください」。
        addUIInterruptionMonitor(withDescription: "カメラの許可") { alert in
            let allow = alert.buttons.matching(NSPredicate(format: "label IN %@", ["許可", "OK", "Allow"])).firstMatch
            guard allow.exists else { return false }
            allow.tap()
            return true
        }
        capture.drag(by: CGVector(dx: -150, dy: -260))
        let shutter = app.buttons["chat-camera-shutter"]
        XCTAssertTrue(shutter.appears(timeout: 10), "カメラが開かない")
        if !shutter.isEnabled { app.tap() }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: shutter)], timeout: 15), .completed)
        XCTAssertTrue(app.staticTexts["chat-camera-hint"].label.contains("1ページ全体"), "撮る案内が出ない")
        shot("3-camera")
        shutter.tap()

        // 採点が終わると、このページの結果(全画面)。あとでの ⑵ は「あとで」と出る。
        let result = element("timeline-page-result")
        XCTAssertTrue(result.appears(timeout: 60), "このページの結果が出ない")
        XCTAssertTrue(element("timeline-page-score").label.contains("4問のうち"), "撮った 4 問の数が出ない")
        XCTAssertTrue(element("timeline-page-row-2").label.contains("あとで"), "あとでの行が出ない")
        sleep(2)
        shot("4-page-result")

        // 行を押すと、その問題の結果のシート。
        app.buttons["timeline-page-row-1"].tap()
        XCTAssertTrue(element("timeline-page-detail-close").appears(timeout: 5), "行から結果が開かない")
        shot("5-row-detail")
        app.buttons["timeline-page-detail-close"].tap()
        // 判定を混ぜた時は、○ でない行の結果のシートも撮る。
        if grades != nil {
            XCTAssertTrue(element("timeline-page-detail-close").waitForNonExistence(timeout: 5), "結果のシートが閉じない")
            for number in [3, 4] where app.buttons["timeline-page-row-\(number)"].exists {
                app.buttons["timeline-page-row-\(number)"].tap()
                XCTAssertTrue(element("timeline-page-detail-close").appears(timeout: 5), "行から結果が開かない")
                sleep(1)
                shot("5-row-detail-\(number)")
                app.buttons["timeline-page-detail-close"].tap()
                XCTAssertTrue(element("timeline-page-detail-close").waitForNonExistence(timeout: 5), "結果のシートが閉じない")
            }
        }

        // 次へ: 次のページの ⑴(区切りの画面が出たら、その「次へ」も押す)。
        // シートが閉じ切る前に押すと、押したことにならない。
        XCTAssertTrue(element("timeline-page-detail-close").waitForNonExistence(timeout: 5), "結果のシートが閉じない")
        app.buttons["timeline-page-next"].tap()
        let next = app.buttons["timeline-goal-next"]
        if reachingGoal { XCTAssertTrue(next.appears(timeout: 15), "区切りに届いていない") }
        if next.waitForExistence(timeout: 3) {
            if out != nil { sleep(7); shot("goal-result") }
            next.tap()
            let resume = app.buttons["timeline-goal-continue"]
            if reachingGoal { XCTAssertTrue(resume.appears(timeout: 10), "予告が出ない") }
            if resume.waitForExistence(timeout: 3) {
                XCTAssertTrue(element("timeline-goal-description").appears(timeout: 10))
                shot("goal-intro")
                resume.tap()
                XCTAssertTrue(resume.waitForNonExistence(timeout: 10))
            }
        }
        // タップで答えるカード(ページの外)が先に出たら飛ばす。
        var advanced = false
        for _ in 0..<8 {
            if vessel.appears(timeout: 5) { advanced = true; break }
            if app.buttons["timeline-skip"].exists { app.buttons["timeline-skip"].tap() }
        }
        if !advanced {
            shot("6-next-page-failed")
            if let out { try? app.debugDescription.write(toFile: out + "/6-tree.txt", atomically: true, encoding: .utf8) }
        }
        XCTAssertTrue(advanced, "次のページに進まない")
        XCTAssertEqual(vessel.label, "このページは全5問、現在1問目")
        shot("6-next-page")
    }
}

extension TimelinePageCaptureUITests {
    @MainActor
    func testReviewWalkthroughSkipsToAnnouncedProblem() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = UITestSupport.deviceApp()
        app.launchEnvironment["STRUIS_START_SCREEN"] = nil
        app.launchEnvironment.merge([
            "STRUIS_LEDGER": "memory", "STRUIS_IOS_USE_FIXTURES": "1", "STRUIS_PREVIEW_SCREEN": "first",
            "STRUIS_REVIEW_INTRO": "1", "STRUIS_MOCK_TIMELINE_SEED_MARKS": "quad.vertex_form:oxoo",
            "STRUIS_MOCK_TIMELINE_GRADED_SKILL": "quad.vertex_form",
            "STRUIS_MOCK_TIMELINE_PAGE_GRADES": "correct,correct,wrong,partial,correct"
        ]) { _, new in new }
        app.launch()
        defer { app.terminate() }
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        let number = element("timeline-page-number")
        XCTAssertTrue(number.appears(timeout: 40))
        XCTAssertTrue(element("timeline-unit-chip").exists)
        XCTAssertFalse(element("timeline-review-chip").exists)
        for index in 1...4 {
            XCTAssertTrue(number.label.contains("\(index) 問目"), number.label)
            element("timeline-next-strip").swipeUp()
            let changed = NSPredicate(format: "label CONTAINS %@", "\(index + 1) 問目")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: number)], timeout: 20), .completed)
        }
        let grade = app.buttons["review-preview-submit"]
        XCTAssertTrue(grade.appears(timeout: 10))
        grade.tap()
        let next = app.buttons["timeline-goal-next"]
        XCTAssertTrue(next.appears(timeout: 45))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
        XCTAssertTrue(element("timeline-review-next").appears(timeout: 5))
        UITestSupport.saveProbe(app, name: "review-skipped")
        next.tap()
        XCTAssertTrue(element("timeline-review-chip").appears(timeout: 25))
        XCTAssertTrue(number.label.contains("1 問目"))
        XCTAssertEqual(element("timeline-unit-chip").label, "二次関数、展開")
        XCTAssertEqual(element("timeline-math").label, "2 かける かっこ エックス ひく 2 かっことじ の二乗 ひく 5")
        XCTAssertTrue(element("timeline-prompt").label.contains("展開"))
        XCTAssertEqual(element("timeline-page-vessel").value as? String, "復習の水位、50パーセント")
        UITestSupport.saveProbe(app, name: "review-first")
    }
}

extension TimelinePageCaptureUITests {
    @MainActor
    func testReviewAnnouncementAndProblemOnPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let app = UITestSupport.deviceApp()
        app.launchEnvironment["STRUIS_START_SCREEN"] = nil
        app.launchEnvironment.merge([
            "STRUIS_LEDGER": "memory", "STRUIS_IOS_USE_FIXTURES": "1", "STRUIS_PREVIEW_SCREEN": "review-goal",
            "STRUIS_REVIEW_INTRO": "1", "STRUIS_MOCK_TIMELINE_SEED_MARKS": "quad.vertex_form:oxoo",
            "STRUIS_MOCK_TIMELINE_GRADED_SKILL": "quad.vertex_form"
        ]) { _, new in new }
        app.launch()
        defer { app.terminate() }
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(element("timeline-review-next").appears(timeout: 80))
        UITestSupport.saveProbe(app, name: "review-announced")
        app.buttons["timeline-goal-next"].firstMatch.tap()
        XCTAssertTrue(element("timeline-review-chip").appears(timeout: 25))
        XCTAssertEqual(element("timeline-unit-chip").label, "二次関数、展開")
        XCTAssertEqual(element("timeline-math").label, "2 かける かっこ エックス ひく 2 かっことじ の二乗 ひく 5")
        XCTAssertTrue(element("timeline-prompt").label.contains("展開"))
        UITestSupport.saveProbe(app, name: "review-problem")
    }

    @MainActor
    func testTrialPreviewFinishesWithTwoRemaining() throws {
        let app = UITestSupport.deviceApp(arguments: ["-reset-onboarding", "-workbook-empty"])
        app.launchEnvironment["STRUIS_START_SCREEN"] = nil
        app.launchEnvironment.merge([
            "STRUIS_LEDGER": "memory", "STRUIS_IOS_USE_FIXTURES": "1", "STRUIS_PREVIEW_SCREEN": "on-grading",
            "STRUIS_AGE_RANGE": "adult", "STRUIS_ONBOARDING_START": "grading", "STRUIS_TRIAL_USED": "1"
        ]) { _, new in new }
        app.launch()
        defer { app.terminate() }
        let another = app.buttons["onboarding-another"].firstMatch
        XCTAssertTrue(another.appears(timeout: 35))
        XCTAssertTrue(another.label.contains("あと2問"), another.label)
        UITestSupport.saveProbe(app, name: "trial-result")
        another.tap()
        XCTAssertTrue(app.buttons["onboarding-trial-capture"].firstMatch.appears(timeout: 10))
    }
}
