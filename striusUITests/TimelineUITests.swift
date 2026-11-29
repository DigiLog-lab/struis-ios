import XCTest

/// 学習タイムライン(Issue #46)の画面: 起動したらタイムラインが出る、単元ホームを重ねて戻る、撮る・指で書く・飛ばす・
/// やめどき・2択カード。モデルの応答はモック(`STRUIS_DEVICE_TURNS=mock`)で、次の5枚・採点・知識グラフも固定の応答。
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
        XCTAssertTrue(app.descendants(matching: .any)["timeline-next-strip"].firstMatch.exists, "下の帯に次の問題が無い")
        app.buttons["timeline-units-button"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workbook-home"].firstMatch.appears(timeout: 10), "単元ホームが重ならない")
        XCTAssertTrue(app.buttons["workbook-question-pill"].exists, "単元ホームの質問が無い")
        XCTAssertTrue(app.buttons["workbook-open-settings"].exists, "単元ホームの設定が無い")
        app.buttons["workbook-close-timeline"].tap()
        XCTAssertTrue(app.buttons["timeline-units-button"].appears(timeout: 10), "タイムラインに戻らない")
    }

    /// 初めて撮る時は、撮るを引いている途中ではカメラの許可を聞かず、カメラの枠が開いてから聞く。
    @MainActor
    func testCameraAsksPermissionOnlyAfterTheFrameOpens() throws {
        let app = launchTimeline(realCamera: true)
        waitForProblem(app)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let capture = app.buttons["timeline-capture"]
        // 途中まで引いて戻す: 許可は聞かない。
        let start = capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -30, dy: -50)), withVelocity: 200, thenHoldForDuration: 0.5)
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 3), "引いている途中でカメラの許可を聞いた")
        // 引いて開く: 枠が開いてから許可を聞く。
        capture.drag(by: Self.toCamera)
        let alert = springboard.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "枠が開いてもカメラの許可を聞かない")
        XCTAssertTrue(app.descendants(matching: .any)["chat-camera-panel"].firstMatch.exists, "カメラの枠が開く前に許可を聞いた")
        alert.buttons.element(boundBy: alert.buttons.count - 1).tap()
    }

    /// 質問と単元のチップは、押しただけでは開かず、引っぱると開く。
    @MainActor
    func testAskAndScopeOpenOnlyWhenPulled() throws {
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
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(auto.exists, "押しただけで単元の一覧が開いた")
        app.buttons["timeline-scope-chip"].drag(by: CGVector(dx: 0, dy: 380))
        XCTAssertTrue(auto.appears(timeout: 6), "引いても単元の一覧が開かない")
        auto.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(auto.exists, "選んでも単元の一覧が閉じない")
    }


    /// 撮って採点されたら、すぐ次へ。結果の画面の右下は 質問・解説・次へ。
    @MainActor
    func testCaptureGradesAndMovesToTheNextProblem() throws {
        let app = launchTimeline()
        waitForProblem(app)
        let first = app.descendants(matching: .any)["timeline-question"].firstMatch.label
        app.buttons["timeline-capture"].drag(by: Self.toCamera)
        let shutter = app.buttons["chat-camera-shutter"]
        XCTAssertTrue(shutter.appears(timeout: 10))
        shutter.tap()
        XCTAssertTrue(app.descendants(matching: .any)["timeline-result-correct"].firstMatch.appears(timeout: 30), "採点の結果が出ない")
        XCTAssertTrue(app.buttons["timeline-explain"].exists)
        XCTAssertTrue(app.buttons["timeline-ask"].exists)
        XCTAssertTrue(app.buttons["timeline-today-count"].label.contains("1"), "今日の問題数が増えない")
        app.buttons["timeline-next"].tap()
        XCTAssertTrue(app.buttons["timeline-capture"].appears(timeout: 10))
        XCTAssertNotEqual(app.descendants(matching: .any)["timeline-question"].firstMatch.label, first, "次の問題に進まない")
        XCTAssertTrue(app.descendants(matching: .any)["timeline-chain-bar"].firstMatch.label.contains("2"), "さっきの続きの2問目ではない")
    }

    /// 誤答の画面: 「あなたの答え」と「正しい答え」をラベル付きで並べ、「質問」から判定に納得できないと伝えられる。
    @MainActor
    func testWrongAnswerShowsBothAnswersAndOffersADisputeFromAsk() throws {
        let app = launchTimeline(wrong: true)
        waitForProblem(app)
        app.buttons["timeline-capture"].drag(by: Self.toCamera)
        let shutter = app.buttons["chat-camera-shutter"]
        XCTAssertTrue(shutter.appears(timeout: 10))
        shutter.tap()
        XCTAssertTrue(app.descendants(matching: .any)["timeline-result-wrong"].firstMatch.appears(timeout: 30), "誤答の結果が出ない")
        XCTAssertTrue(app.descendants(matching: .any)["timeline-learner-answer"].firstMatch.exists, "「あなたの答え」が無い")
        XCTAssertTrue(app.descendants(matching: .any)["timeline-answer-key"].firstMatch.exists, "「正しい答え」が無い")
        XCTAssertTrue(app.staticTexts["あなたの答え"].exists)
        XCTAssertTrue(app.staticTexts["正しい答え"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "timeline-wrong-result"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["timeline-ask"].tap()
        let dispute = app.buttons["判定に納得できない"]
        XCTAssertTrue(dispute.appears(timeout: 5), "「質問」から判定に納得できないと伝えられない")
        dispute.tap()
        let send = app.buttons["見直してもらう"]
        XCTAssertTrue(send.appears(timeout: 5))
        send.tap()
        XCTAssertTrue(app.descendants(matching: .any)["timeline-dispute-sent"].firstMatch.appears(timeout: 10), "見直しを頼んだことが出ない")
    }

    /// 余白に指で書いたら、大きいボタンが「送る」に変わる。送ると採点される。
    @MainActor
    func testWritingInTheMarginTurnsTheBigButtonIntoSend() throws {
        let app = launchTimeline()
        waitForProblem(app)
        XCTAssertFalse(app.buttons["timeline-send"].exists)
        let ink = app.descendants(matching: .any)["timeline-ink"].firstMatch
        XCTAssertTrue(ink.appears(timeout: 5))
        let start = ink.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.4))
        start.press(forDuration: 0.05, thenDragTo: ink.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        XCTAssertTrue(app.buttons["timeline-send"].appears(timeout: 5), "書いたのに「送る」にならない")
        XCTAssertTrue(app.buttons["timeline-ink-undo"].exists)
        // 誤って送らないように、押しただけでは送らない(上に引くと送る)。
        app.buttons["timeline-send"].tap()
        let result = app.descendants(matching: .any)["timeline-result-correct"].firstMatch
        XCTAssertFalse(result.waitForExistence(timeout: 2), "押しただけで送った")
        app.buttons["timeline-send"].pullUp()
        XCTAssertTrue(result.appears(timeout: 30))
    }

    /// 書く面に書いた誤答: 結果の画面に出た時点で、判定と一緒に赤ペンがもう入っている(後から別に入れない)。
    /// iPad は結果の画面でも書く面が残るので、書き足しはできないが1本指でスクロールできる(2026-11-09)。
    @MainActor
    func testWrongInkAnswerShowsTheRedPenWithTheVerdictAndTheInkStillScrolls() throws {
        let app = launchTimeline(wrong: true)
        waitForProblem(app)
        let ink = app.descendants(matching: .any)["timeline-ink"].firstMatch
        XCTAssertTrue(ink.appears(timeout: 5))
        // iPad は左に問題のパネルが浮いていて、その上には書けない(#176)。パネルの右に書く。
        let onPad: Bool = app.descendants(matching: .any)["timeline-problem-panel"].firstMatch.exists
        ink.coordinate(withNormalizedOffset: CGVector(dx: onPad ? 0.65 : 0.2, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: ink.coordinate(withNormalizedOffset: CGVector(dx: onPad ? 0.85 : 0.55, dy: 0.5)))
        XCTAssertTrue(app.buttons["timeline-send"].appears(timeout: 5))
        app.buttons["timeline-send"].pullUp()
        XCTAssertTrue(app.descendants(matching: .any)["timeline-result-wrong"].firstMatch.appears(timeout: 30), "誤答の結果が出ない")
        let redPen = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "赤ペン: ")).firstMatch
        XCTAssertTrue(redPen.appears(timeout: 2), "結果と一緒に赤ペンが出ていない")
        XCTAssertFalse(app.descendants(matching: .any)["timeline-marking"].firstMatch.exists, "「赤ペンを入れています」を後から出さない")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "timeline-wrong-ink-result"
        shot.lifetime = .keepAlways
        add(shot)
        // iPad: 結果の画面にも書く面が残る。1本指で動かすと、書いた線と赤ペンが一緒に動き、線は増えない。
        let resultInk = app.descendants(matching: .any)["timeline-ink"].firstMatch
        guard resultInk.exists else { return }  // iPhone は結果の画面で書く面を出さない(送った手書きの画像に赤ペンを重ねる)。
        let before = try XCTUnwrap(inkCenter(resultInk))
        let markBefore = redPen.frame
        resultInk.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7))
            .press(forDuration: 0.05, thenDragTo: resultInk.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.4)))
        let after = try XCTUnwrap(inkCenter(resultInk))
        XCTAssertGreaterThan(after.y - before.y, 50, "結果の画面で書く面をスクロールできない")
        XCTAssertEqual(redPen.frame.minY, markBefore.minY - (after.y - before.y), accuracy: 8, "赤ペンが書いた線と一緒に動かない")
        let moved = XCTAttachment(screenshot: app.screenshot())
        moved.name = "timeline-wrong-ink-result-scrolled"
        moved.lifetime = .keepAlways
        add(moved)
        XCTAssertTrue(app.descendants(matching: .any)["timeline-result-wrong"].firstMatch.exists, "スクロールで結果の画面から離れた")
        // 書く面が上に乗っていても、結果の画面のボタンは押せる。
        app.buttons["timeline-next"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["timeline-result-wrong"].firstMatch.waitForNonExistence(timeout: 10), "「次へ」が書く面に遮られた")
    }

    /// 結果の列が上の帯と下の帯の間に入りきらない時は、列の上を指で動かすと列がスクロールし、解説の続きが読める。
    /// iPad は結果の画面でも書く面が上に乗るので、前は指を書く面が受け、列が動かなかった(2026-11-11)。
    @MainActor
    func testLongResultScrollsUnderTheFingerEvenWithTheInkOnTop() throws {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let app = launchTimeline(wrong: true, longComment: true, orientation: isPad ? .landscapeLeft : .portrait)
        waitForProblem(app)
        let ink = app.descendants(matching: .any)["timeline-ink"].firstMatch
        XCTAssertTrue(ink.appears(timeout: 5))
        // 書く面の右寄り(横向きの iPad では紙の側)に書いて送る。
        ink.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: ink.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        if app.buttons["timeline-send"].appears(timeout: 5) {
            app.buttons["timeline-send"].pullUp()
        } else {
            app.buttons["timeline-capture"].drag(by: Self.toCamera)
        }
        let verdict = app.descendants(matching: .any)["timeline-result-wrong"].firstMatch
        XCTAssertTrue(verdict.appears(timeout: 30), "誤答の結果が出ない")
        let comment = app.descendants(matching: .any)["timeline-comment"].firstMatch
        XCTAssertTrue(comment.appears(timeout: 5), "講評が出ない")
        let before = verdict.frame
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "timeline-long-result"
        shot.lifetime = .keepAlways
        add(shot)
        // 結果の列の上(判定の行の少し下)を上に送る。
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: before.minX + 40, dy: before.maxY + 260))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -220)))
        let after = verdict.frame
        let moved = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        moved.name = "timeline-long-result-scrolled"
        moved.lifetime = .keepAlways
        add(moved)
        XCTAssertLessThan(after.minY, before.minY - 80, "結果の列がスクロールしない(書く面が指を受けている)")
    }

    /// 書く面は、上の帯と下の帯の間を画面の端から端まで覆う。問題文の上にも書け、指が触れただけでは「送る」にならない。
    /// 2本指でつまむと、つまんだ所を中心に拡大・縮小でき、「元の大きさ」で戻せる。
    @MainActor
    func testInkCoversTheWholeWidthAndTheProblemTextAndZoomsAroundThePinch() throws {
        let app = launchTimeline()
        waitForProblem(app)
        let ink = app.descendants(matching: .any)["timeline-ink"].firstMatch
        XCTAssertTrue(ink.appears(timeout: 5))
        let window = app.windows.firstMatch.frame
        XCTAssertEqual(ink.frame.minX, window.minX, accuracy: 1, "書く面が画面の左端まで無い")
        XCTAssertEqual(ink.frame.maxX, window.maxX, accuracy: 1, "書く面が画面の右端まで無い")
        let question = app.descendants(matching: .any)["timeline-question"].firstMatch
        XCTAssertTrue(ink.frame.contains(CGPoint(x: question.frame.midX, y: question.frame.midY)), "問題文の上に書けない")
        // 指が触れただけの点は、書いたものに数えない。
        ink.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        XCTAssertFalse(app.buttons["timeline-send"].waitForExistence(timeout: 1), "触れただけで「送る」になった")
        // 問題文の上を横切って書く。
        let origin = ink.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: 8, dy: question.frame.midY - ink.frame.minY))
        let to = origin.withOffset(CGVector(dx: ink.frame.width - 8, dy: question.frame.midY - ink.frame.minY + 10))
        from.press(forDuration: 0.05, thenDragTo: to)
        XCTAssertTrue(app.buttons["timeline-send"].appears(timeout: 5), "問題文の上に書いたのに「送る」にならない")
        XCTAssertTrue(app.buttons["timeline-skip"].exists == false, "書いた後も「飛ばす」が残っている")
        // 指を広げると、つまんだ所(書く面の真ん中)を中心に拡大する。左上へ跳ばない。
        let center = try XCTUnwrap(inkCenter(ink))
        ink.pinch(withScale: 2, velocity: 2)
        let reset = app.buttons["timeline-ink-zoom-reset"]
        XCTAssertTrue(reset.appears(timeout: 5), "指を広げても拡大できない")
        let zoomedIn = try XCTUnwrap(inkCenter(ink))
        XCTAssertEqual(zoomedIn.x, center.x, accuracy: ink.frame.width * 0.1, "拡大したら、つまんだ所から横にずれた")
        XCTAssertEqual(zoomedIn.y, center.y, accuracy: ink.frame.height * 0.1, "拡大したら、つまんだ所から縦にずれた")
        reset.tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 5), "「元の大きさ」で戻らない")
        let resetCenter = try XCTUnwrap(inkCenter(ink))
        XCTAssertEqual(resetCenter.x, center.x, accuracy: 2, "「元の大きさ」で最初の位置に戻らない(横)")
        XCTAssertEqual(resetCenter.y, center.y, accuracy: 2, "「元の大きさ」で最初の位置に戻らない(縦)")
        // 指を狭めても、つまんだ所を中心に縮小する(前は紙が右と下にしか無く、左上へ吸い寄せられていた)。
        ink.pinch(withScale: 0.5, velocity: -1)
        XCTAssertTrue(reset.appears(timeout: 5), "つまんでも縮小できない")
        let zoomedOut = try XCTUnwrap(inkCenter(ink))
        XCTAssertEqual(zoomedOut.x, center.x, accuracy: ink.frame.width * 0.1, "縮小したら、つまんだ所から横にずれた")
        XCTAssertEqual(zoomedOut.y, center.y, accuracy: ink.frame.height * 0.1, "縮小したら、つまんだ所から縦にずれた")
        reset.tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 5), "「元の大きさ」で戻らない")
        XCTAssertTrue(app.buttons["timeline-send"].exists, "縮小して戻したら書いたものが消えた")
    }

    /// 書く面の真ん中に見えている紙の位置(等倍の座標)。
    private func inkCenter(_ ink: XCUIElement) -> CGPoint? {
        guard let parts = (ink.value as? String)?.split(separator: ","), parts.count == 2,
              let x = Double(parts[0]), let y = Double(parts[1]) else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// 飛ばしたら、画面の上に「飛ばしました」と理由の2択。2回続けて飛ばしても2択カードは出さず、次の問題へ進む。
    @MainActor
    func testSkippingShowsReasonsAndTwoSkipsGoToTheNextProblem() throws {
        let app = launchTimeline()
        waitForProblem(app)
        app.buttons["timeline-skip"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["timeline-skip-banner"].firstMatch.appears(timeout: 5))
        app.buttons["timeline-skip-too-hard"].tap()
        XCTAssertTrue(app.buttons["timeline-skip"].appears(timeout: 10))
        app.buttons["timeline-skip"].tap()
        XCTAssertTrue(app.buttons["timeline-skip"].appears(timeout: 10), "2回続けて飛ばした後に次の問題が出ない")
        XCTAssertFalse(app.descendants(matching: .any)["timeline-dip"].firstMatch.exists, "2回続けて飛ばしたら2択カードが出た")
    }

    /// 進みの見せ方の画面(スクショだけ。持ち主に前後で見せる): 計算だけの誤答 → 数値を変えた類題で直す → 不意打ちで解ける → 今日はここまで。
    /// `STRUIS_SHOTS_DIR`(`TEST_RUNNER_` を付けて渡す)があれば、そこに PNG を書く。
    @MainActor
    func testProgressShots() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-onboarding", "-timeline-progress-demo"]
        app.launchEnvironment["STRUIS_MOCK_TIMELINE_PROGRESS"] = "1"
        app.launchEnvironment["STRUIS_MOCK_TIMELINE_CALC_SLIP"] = "平方完成の計算"
        app.launchEnvironment["STRUIS_MOCK_TIMELINE_LEARNER_ANSWER"] = "最小値 -3(x = 2)"
        app.launchEnvironment["STRUIS_DEVICE_TURNS"] = "mock"
        app.launchEnvironment["STRUIS_DEVICE_RUNTIME"] = "0"
        app.launchEnvironment["STRUIS_TEST_CAMERA_IMAGE"] = UITestSupport.paperImagePath
        app.launchEnvironment["STRUIS_TEST_CAPTURE_FINISH_SECONDS"] = UITestSupport.captureFinishSecondsWithoutRace
        app.launch()
        waitForProblem(app)
        let directory = ProcessInfo.processInfo.environment["STRUIS_SHOTS_DIR"].map { URL(fileURLWithPath: $0) }
        if let directory { try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        func shot(_ name: String) {
            Thread.sleep(forTimeInterval: 1.5)
            let screenshot = XCUIScreen.main.screenshot()
            if let directory { try? screenshot.pngRepresentation.write(to: directory.appendingPathComponent("\(name).png")) }
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func answer(_ name: String) {
            XCTAssertTrue(app.buttons["timeline-capture"].appears(timeout: 15), "撮るが出ない")
            app.buttons["timeline-capture"].drag(by: Self.toCamera)
            let shutter = app.buttons["chat-camera-shutter"]
            XCTAssertTrue(shutter.appears(timeout: 10))
            shutter.tap()
            let result = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'timeline-result-'")).firstMatch
            XCTAssertTrue(result.appears(timeout: 30), "採点の結果が出ない")
            shot(name)
        }
        answer("1-calculation-slip")
        app.buttons["timeline-next"].tap()
        answer("2-fixed-with-variant")
        app.buttons["timeline-next"].tap()
        answer("3-surprise")
        app.buttons["timeline-today-count"].tap()
        XCTAssertTrue(app.buttons["timeline-stop-today"].appears(timeout: 5))
        app.buttons["timeline-stop-today"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["timeline-finished"].firstMatch.appears(timeout: 5))
        shot("4-today")
    }

    /// やめようとしたときのシート: 今日の問題数と時間、「あと 1 つ」と「今日はここまで」。
    @MainActor
    func testStopSheetOffersOneMoreOrStop() throws {
        let app = launchTimeline()
        waitForProblem(app)
        app.buttons["timeline-today-count"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["timeline-stop-sheet"].firstMatch.appears(timeout: 5))
        let more = app.buttons["timeline-one-more"], stop = app.buttons["timeline-stop-today"]
        XCTAssertTrue(more.exists && stop.exists)
        XCTAssertEqual(more.frame.height, stop.frame.height, accuracy: 1, "2つのボタンを同じ大きさで並べる")
        stop.tap()
        XCTAssertTrue(app.descendants(matching: .any)["timeline-finished"].firstMatch.appears(timeout: 5))
        app.buttons["timeline-resume"].tap()
        XCTAssertTrue(app.buttons["timeline-capture"].appears(timeout: 10))
    }
}
