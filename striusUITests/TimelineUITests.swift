import XCTest

/// 学習タイムライン(Issue #46)の画面: 起動したらタイムラインが出る、単元ホームを重ねて戻る、質問は引いて開き、範囲はタップでも開く。
/// iPhone のページ単位の撮影は `TimelinePageCaptureUITests`。モデルの応答はモック(`STRUIS_DEVICE_TURNS=mock`)。
final class TimelineUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 撮るは、カメラの方(画面の真ん中)へ引いて開く(タップでは開かない)。
    static let toCamera = CGVector(dx: -150, dy: -260)

    /// タイムラインから始める起動(単元ホームを重ねない)。`realCamera` なら、撮る画面は試験用の写真ではなく本物のカメラを使う。
    @MainActor
    private func launchTimeline(wrong: Bool = false, longComment: Bool = false,
                                orientation: UIDeviceOrientation = .portrait, realCamera: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["-skip-onboarding"]
        if wrong { app.launchEnvironment["STRUIS_MOCK_TIMELINE_WRONG"] = "1" }
        if longComment { app.launchEnvironment["STRUIS_MOCK_TIMELINE_LONG_COMMENT"] = "1" }
        // 答えの欄の文の差し替え(`TEST_RUNNER_` を付けて渡すと届く。答えの欄の書き方を画面で確かめる時)。
        for key in ["STRUIS_MOCK_TIMELINE_ANSWER_KEY", "STRUIS_MOCK_TIMELINE_LEARNER_ANSWER"] {
            if let value = ProcessInfo.processInfo.environment[key] { app.launchEnvironment[key] = value }
        }
        app.launchEnvironment["STRUIS_DEVICE_TURNS"] = "mock"
        app.launchEnvironment["STRUIS_DEVICE_RUNTIME"] = "0"
        if !realCamera { app.launchEnvironment["STRUIS_TEST_CAMERA_IMAGE"] = UITestSupport.paperImagePath }
        app.launchEnvironment["STRUIS_TEST_CAPTURE_FINISH_SECONDS"] = UITestSupport.captureFinishSecondsWithoutRace
        if realCamera { app.resetAuthorizationStatus(for: .camera) }
        app.launch()
        return app
    }

    @MainActor
    private func waitForProblem(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.otherElements["timeline-screen"].firstMatch.appears(timeout: 30) || app.descendants(matching: .any)["timeline-screen"].firstMatch.appears(timeout: 5),
                      "起動してタイムラインが出ない", file: file, line: line)
        XCTAssertTrue(app.descendants(matching: .any)["timeline-prompt"].firstMatch.appears(timeout: 30)
                      || app.descendants(matching: .any)["timeline-question"].firstMatch.appears(timeout: 5),
                      "1問目が出ない", file: file, line: line)
    }

    /// 起動したらタイムライン。左上の「単元」で単元ホームを全画面で重ね、単元ホームの左上の「タイムライン」で戻る。
    @MainActor
    func testLaunchShowsTimelineAndUnitsHomeCoversIt() throws {
        let app = launchTimeline()
        waitForProblem(app)
        XCTAssertFalse(app.staticTexts["Struis"].exists, "タイムラインにブランド名を出さない")
        XCTAssertTrue(app.buttons["timeline-units-button"].exists)
        XCTAssertTrue(app.buttons["timeline-today-count"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["timeline-next-strip"].firstMatch.exists, "下に「上にスワイプ」の目印が無い")
        app.buttons["timeline-units-button"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workbook-home"].firstMatch.appears(timeout: 10), "単元ホームが重ならない")
        XCTAssertTrue(app.buttons["workbook-question-pill"].exists, "単元ホームの質問が無い")
        XCTAssertTrue(app.buttons["workbook-open-settings"].exists, "単元ホームの設定が無い")
        app.buttons["workbook-close-timeline"].tap()
        XCTAssertTrue(app.buttons["timeline-units-button"].appears(timeout: 10), "タイムラインに戻らない")
    }

    /// 質問は引いて開く。解く範囲はタップと下へのドラッグで開き、見出しと行の選択で閉じる。
    @MainActor
    func testAskRequiresPullAndScopeOpensByTapOrPull() throws {
        let app = launchTimeline()
        waitForProblem(app)
        let close = app.buttons["question-close"]
        app.buttons["timeline-ask"].tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(close.exists, "押しただけで質問が開いた")
        app.buttons["timeline-ask"].drag(by: CGVector(dx: -240, dy: 0))
        XCTAssertTrue(close.appears(timeout: 6), "引いても質問が開かない")
        close.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(close.exists, "閉じても質問が残っている")
        let auto = app.buttons["timeline-scope-auto"]
        XCTAssertTrue(app.buttons["timeline-scope-chip"].appears(timeout: 5))
        app.buttons["timeline-scope-chip"].tap()
        XCTAssertTrue(auto.appears(timeout: 6), "タップしても単元の一覧が開かない")
        app.buttons["解く範囲を閉じる"].coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(auto.waitForNonExistence(timeout: 5), "見出しの右端で閉じない")
        XCTAssertTrue(app.buttons["timeline-scope-chip"].appears(timeout: 5))
        app.buttons["timeline-scope-chip"].drag(by: CGVector(dx: 0, dy: 380))
        XCTAssertTrue(auto.appears(timeout: 6), "引いても単元の一覧が開かない")
        auto.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(auto.exists, "選んでも単元の一覧が閉じない")
    }
}
