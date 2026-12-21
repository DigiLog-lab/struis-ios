import XCTest

/// ホームの「単元を作る」(#132): 会話ではなく、選んで計画を作り、「はじめる」で作った単元を開く。AI はモック。
/// 画面の写真は持ち主に見せるためのもの(`STRUIS_PROBE_DIR` があればそこにも残す)。
final class UnitCreationUITests: XCTestCase {
    @MainActor
    private func app() -> XCUIApplication {
        let app = UITestSupport.deviceApp()
        app.launchEnvironment["STRUIS_LEDGER"] = "memory"
        app.launchEnvironment["STRUIS_IOS_USE_FIXTURES"] = "0"
        // フィクスチャを切るとシミュレータの認証の迂回も切れるので、迂回だけを明示する。学年は飛ばしたオンボーディングの中3。
        app.launchEnvironment["STRUIS_DEV_AUTH_BYPASS"] = "1"
        app.launchEnvironment["STRUIS_PLAN"] = "light"
        app.launchEnvironment["STRUIS_USAGE_PERCENT"] = "0"
        return app
    }

    /// 利用枠に数える単元づくりは、作る前に今週の枠を使う割合を見せて確かめる(2026-11-17)。
    @MainActor
    func testACountedUnitAsksBeforeStarting() throws {
        let app = app()
        app.launchEnvironment["STRUIS_UNIT_COST_NOTICE"] = "1"
        app.launch()
        let create = app.buttons["workbook-create-unit"].firstMatch
        XCTAssertTrue(create.appears(timeout: 30), "単元を作るボタンが無い")
        create.tap()
        let alert = app.alerts["今週の無料の単元づくりは使い終わりました"].firstMatch
        XCTAssertTrue(alert.appears(timeout: 5), "確かめずに単元づくりを始めた")
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "今週の利用枠をほぼすべて使います")).firstMatch.exists, "ライトの割合が出ていない")
        UITestSupport.saveProbe(app, name: "unit-cost-notice")
        alert.buttons["やめる"].tap()
        XCTAssertFalse(app.buttons["onboarding-intent-range"].firstMatch.appears(timeout: 2), "やめても単元づくりが始まった")
        create.tap()
        app.alerts.firstMatch.buttons["作る"].tap()
        XCTAssertTrue(app.buttons["onboarding-intent-range"].firstMatch.appears(timeout: 10), "作るを選んでも単元づくりが始まらない")
    }

    /// 質問の会話から単元を頼んだ時も、利用枠に数えるなら全体像を組む前にカードで確かめる(Codex の指摘、#161)。
    @MainActor
    func testACountedUnitFromAQuestionAsksBeforeBuilding() throws {
        let app = app()
        app.launchEnvironment["STRUIS_UNIT_COST_NOTICE"] = "1"
        app.launch()
        guard app.openQuestionSheet() else { return }
        let field = app.textViews.matching(identifier: "chat-page").firstMatch
        field.tap()
        field.typeText("二次関数を一から学びたい")
        let send = app.buttons.matching(NSPredicate(format: "label == %@", "送信")).allElementsBoundByIndex.first { $0.isHittable && $0.frame.minX >= 0 }
        XCTAssertNotNil(send, "表示中の送信ボタンが無い")
        send?.tap()
        let confirm = app.buttons["workbook-proposal-confirm"].firstMatch
        if !confirm.appears(timeout: 60) { UITestSupport.saveProbe(app, name: "unit-cost-card-missing") }
        XCTAssertTrue(confirm.exists, "確かめずに全体像を組み始めた")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "今週の利用枠をほぼすべて使います")).firstMatch.exists, "ライトの割合が出ていない")
        XCTAssertFalse(app.buttons["workbook-proposal-start"].firstMatch.exists, "確かめる前に全体像ができている")
        UITestSupport.saveProbe(app, name: "unit-cost-card")
        confirm.tap()
        XCTAssertTrue(app.buttons["workbook-proposal-start"].firstMatch.appears(timeout: 60), "作るを押しても全体像ができない")
        UITestSupport.saveProbe(app, name: "unit-cost-card-confirmed")
    }

    @MainActor
    func testChoosingAUnitAndDeadlineCreatesTheUnitAndOpensIt() throws {
        let app = app()
        app.launch()
        let create = app.buttons["workbook-create-unit"].firstMatch
        XCTAssertTrue(create.appears(timeout: 30), "単元を作るボタンが無い")
        create.tap()

        let range = app.buttons["onboarding-intent-range"].firstMatch
        XCTAssertTrue(range.appears(timeout: 10), "「ここから何をしますか」が出ない(会話が開いている)")
        UITestSupport.saveProbe(app, name: "unit-creation-1-intent")
        range.tap()

        let unit = app.buttons["unit-creation-unit-二次方程式"].firstMatch
        if !unit.appears(timeout: 10) { UITestSupport.saveProbe(app, name: "unit-creation-2-missing") }
        XCTAssertTrue(unit.exists, "単元の一覧が出ない")
        XCTAssertTrue(app.buttons["unit-creation-grade-中2"].exists && app.buttons["unit-creation-grade-高1"].exists, "前後の学年を選べない")
        unit.tap()
        app.buttons["unit-creation-until-休みが終わるまで"].firstMatch.tap()
        UITestSupport.saveProbe(app, name: "unit-creation-2-unit")
        app.buttons["unit-creation-plan"].firstMatch.tap()

        let start = app.buttons["onboarding-plan-start"].firstMatch
        XCTAssertTrue(start.appears(timeout: 60), "計画が出ない")
        let deadline = app.buttons["onboarding-plan-deadline"].firstMatch
        XCTAssertTrue(deadline.exists, "期限のボタンが無い")
        XCTAssertTrue(deadline.label.hasSuffix("日まで"), deadline.label)
        UITestSupport.saveProbe(app, name: "unit-creation-3-plan")
        deadline.tap()
        let done = app.buttons["完了"].firstMatch
        XCTAssertTrue(done.appears(timeout: 5), "日付を直す画面が出ない")
        UITestSupport.saveProbe(app, name: "unit-creation-4-deadline")
        done.tap()

        XCTAssertTrue(start.appears(timeout: 5))
        start.tap()
        XCTAssertTrue(app.navigationBars["二次方程式"].appears(timeout: 20), "作った単元が開かない")
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.descendants(matching: .any)["unit-creation"].firstMatch)
        XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 10), .completed, "単元を作る画面が閉じない")
        UITestSupport.saveProbe(app, name: "unit-creation-5-unit")

        // 計画の後に教科書を撮り足すと、小単元にページが付く(確認の画面は挟まない)。
        let add = app.buttons["workbook-unit-add-material"].firstMatch
        XCTAssertTrue(add.appears(timeout: 5), "「教科書を撮る」が無い")
        XCTAssertTrue(add.label.contains("教科書を撮る"), add.label)
        shootOnePage(app, camera: "workbook-unit-add-material")
        let ref = app.staticTexts["workbook-subunit-ref"].firstMatch
        XCTAssertTrue(ref.appears(timeout: 30), "小単元にページが付かない")
        XCTAssertTrue(ref.label.hasPrefix("p."), ref.label)
        XCTAssertTrue(app.buttons["workbook-unit-add-material"].firstMatch.label.contains("撮り足す"))
        UITestSupport.saveProbe(app, name: "unit-creation-6-pages")
    }

    /// 本物の Claude で、単元を作る時の計画づくり(期限の日付・すでにある単元を渡す)が計画を返すか。
    /// Dev Box で `TEST_RUNNER_STRUIS_REAL_CLAUDE_KEY_FILE` を渡した時だけ走る(費用がかかるので手動)。
    @MainActor
    func testRealClaudeMakesAPlanForTheChosenUnitAndDeadline() throws {
        let key = ProcessInfo.processInfo.environment["STRUIS_REAL_CLAUDE_KEY_FILE"] ?? ""
        try XCTSkipIf(key.isEmpty, "TEST_RUNNER_STRUIS_REAL_CLAUDE_KEY_FILE が無い (実 Claude 検証は手動)")
        let app = app()
        app.launchEnvironment["STRUIS_DEVICE_TURNS"] = nil
        app.launchEnvironment["STRUIS_DEVICE_RUNTIME"] = "1"
        app.launchEnvironment["STRUIS_DEBUG_ANTHROPIC_KEY_FILE"] = key
        app.launch()
        let create = app.buttons["workbook-create-unit"].firstMatch
        XCTAssertTrue(create.appears(timeout: 30))
        create.tap()
        app.buttons["onboarding-intent-range"].firstMatch.tap()
        let unit = app.buttons["unit-creation-unit-平方根"].firstMatch
        XCTAssertTrue(unit.appears(timeout: 10))
        unit.tap()
        app.buttons["unit-creation-until-休みが終わるまで"].firstMatch.tap()
        app.buttons["unit-creation-plan"].firstMatch.tap()
        let start = app.buttons["onboarding-plan-start"].firstMatch
        if !start.appears(timeout: 300) { UITestSupport.saveProbe(app, name: "unit-creation-real-missing") }
        XCTAssertTrue(start.exists, "本物の Claude の計画が出ない")
        XCTAssertTrue(app.buttons["onboarding-plan-deadline"].exists, "期限の日付が無い")
        UITestSupport.saveProbe(app, name: "unit-creation-real-plan")
        start.tap()
        XCTAssertTrue(app.navigationBars.element(boundBy: 0).appears(timeout: 20))
        UITestSupport.saveProbe(app, name: "unit-creation-real-unit")
    }

    /// カメラで1枚撮って「完了」を押す(写真はシミュレータの差し替えの紙)。
    @MainActor
    private func shootOnePage(_ app: XCUIApplication, camera: String = "onboarding-material-camera") {
        addUIInterruptionMonitor(withDescription: "カメラの許可") { alert in
            let allow = alert.buttons.matching(NSPredicate(format: "label IN %@", ["許可", "OK", "Allow"])).firstMatch
            guard allow.exists else { return false }
            allow.tap()
            return true
        }
        app.buttons[camera].firstMatch.tap()
        let shutter = app.buttons["chat-camera-shutter"]
        if !shutter.appears(timeout: 10) { app.tap() }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: shutter)], timeout: 15), .completed)
        shutter.tap()
        let done = app.buttons["chat-camera-done"]
        XCTAssertTrue(done.appears(timeout: 10), "カメラの「完了」が無い")
        done.tap()
    }

    /// 中高生: 範囲表を撮って読み取り、読み取った範囲で計画を作る(#132)。
    @MainActor
    func testShootingARangeSheetReadsTheRangeAndMakesThePlan() throws {
        let app = app()
        app.launch()
        let create = app.buttons["workbook-create-unit"].firstMatch
        XCTAssertTrue(create.appears(timeout: 30))
        create.tap()
        app.buttons["onboarding-intent-range"].firstMatch.tap()
        let capture = app.buttons["unit-creation-capture"].firstMatch
        XCTAssertTrue(capture.appears(timeout: 10), "「範囲表・教科書を撮って選ぶ」が無い")
        capture.tap()
        UITestSupport.saveProbe(app, name: "capture-1-school")
        shootOnePage(app)
        let read = app.buttons["unit-creation-read"].firstMatch
        XCTAssertTrue(read.appears(timeout: 10), "撮った後に「読み取る」が無い")
        read.tap()
        let confirm = app.buttons["unit-creation-read-confirm"].firstMatch
        XCTAssertTrue(confirm.appears(timeout: 30), "読み取った範囲が出ない")
        XCTAssertTrue(app.staticTexts["p.62〜p.96"].exists, "範囲のページが無い")
        UITestSupport.saveProbe(app, name: "capture-2-school-result")
        confirm.tap()
        let start = app.buttons["onboarding-plan-start"].firstMatch
        XCTAssertTrue(start.appears(timeout: 60), "計画が出ない")
        XCTAssertTrue(app.buttons["onboarding-plan-deadline"].exists, "テストの日付が期限にならない")
        UITestSupport.saveProbe(app, name: "capture-3-school-plan")
    }

    /// 大学生: 最初にカメラ、シラバスを読み取り、授業がどこまで進んだかを選んで計画を作る(#132)。
    @MainActor
    func testUniversityShootsTheSyllabusAndChoosesHowFarTheLecturesWent() throws {
        let app = app()
        app.launchEnvironment["STRUIS_UNIT_CREATION_GRADE"] = "大学生・それ以外"
        app.launch()
        let create = app.buttons["workbook-create-unit"].firstMatch
        XCTAssertTrue(create.appears(timeout: 30))
        create.tap()
        XCTAssertTrue(app.buttons["unit-creation-no-material"].firstMatch.appears(timeout: 10), "大学生が撮る画面から始まらない")
        UITestSupport.saveProbe(app, name: "capture-4-university")
        shootOnePage(app)
        app.buttons["unit-creation-read"].firstMatch.tap()
        let lecture = app.buttons["unit-creation-lecture-7"].firstMatch
        XCTAssertTrue(lecture.appears(timeout: 30), "授業の回が出ない")
        let confirm = app.buttons["unit-creation-read-confirm"].firstMatch
        XCTAssertFalse(confirm.isEnabled, "回を選ぶ前に作れてしまう")
        lecture.tap()
        XCTAssertTrue(confirm.isEnabled)
        UITestSupport.saveProbe(app, name: "capture-5-university-result")
        confirm.tap()
        XCTAssertTrue(app.buttons["onboarding-plan-start"].firstMatch.appears(timeout: 60), "計画が出ない")
        UITestSupport.saveProbe(app, name: "capture-6-university-plan")
    }

    /// 大学生で資料が無い時: 科目・何のために・いつまでにをタップで選んで計画を作る(#132)。
    @MainActor
    func testUniversityWithoutMaterialChoosesEverythingByTapping() throws {
        let app = app()
        app.launchEnvironment["STRUIS_UNIT_CREATION_GRADE"] = "大学生・それ以外"
        app.launch()
        let create = app.buttons["workbook-create-unit"].firstMatch
        XCTAssertTrue(create.appears(timeout: 30))
        create.tap()
        let none = app.buttons["unit-creation-no-material"].firstMatch
        XCTAssertTrue(none.appears(timeout: 10))
        none.tap()
        let topic = app.buttons["unit-creation-topic-線形代数"].firstMatch
        XCTAssertTrue(topic.appears(timeout: 10), "科目の候補が無い")
        topic.tap()
        app.buttons["unit-creation-purpose-次の学期の予習"].firstMatch.tap()
        app.buttons["unit-creation-until-休みが終わるまで"].firstMatch.tap()
        XCTAssertFalse(app.textFields["unit-creation-topic-field"].exists, "候補を選んだのに文字の欄が出ている")
        UITestSupport.saveProbe(app, name: "capture-7-university-choices")
        app.buttons["unit-creation-plan"].firstMatch.tap()
        XCTAssertTrue(app.buttons["onboarding-plan-start"].firstMatch.appears(timeout: 60), "計画が出ない")
        UITestSupport.saveProbe(app, name: "capture-8-university-choices-plan")
    }

    /// 本物の Claude で、撮った写真の読み取りから計画まで(手動、Dev Box)。写真は `TEST_RUNNER_STRUIS_CAPTURE_IMAGE`。
    @MainActor
    private func realClaudeCaptureApp(grade: String) throws -> XCUIApplication {
        let key = ProcessInfo.processInfo.environment["STRUIS_REAL_CLAUDE_KEY_FILE"] ?? ""
        let image = ProcessInfo.processInfo.environment["STRUIS_CAPTURE_IMAGE"] ?? ""
        try XCTSkipIf(key.isEmpty || image.isEmpty, "TEST_RUNNER_STRUIS_REAL_CLAUDE_KEY_FILE と TEST_RUNNER_STRUIS_CAPTURE_IMAGE が無い (実 Claude 検証は手動)")
        let app = app()
        app.launchEnvironment["STRUIS_DEVICE_TURNS"] = nil
        app.launchEnvironment["STRUIS_DEVICE_RUNTIME"] = "1"
        app.launchEnvironment["STRUIS_DEBUG_ANTHROPIC_KEY_FILE"] = key
        app.launchEnvironment["STRUIS_TEST_CAMERA_IMAGE"] = image
        app.launchEnvironment["STRUIS_UNIT_CREATION_GRADE"] = grade
        app.launch()
        let create = app.buttons["workbook-create-unit"].firstMatch
        XCTAssertTrue(create.appears(timeout: 30))
        create.tap()
        return app
    }

    @MainActor
    func testRealClaudeReadsARangeSheetAndPlansByPage() throws {
        let app = try realClaudeCaptureApp(grade: "高2")
        app.buttons["onboarding-intent-range"].firstMatch.tap()
        app.buttons["unit-creation-capture"].firstMatch.tap()
        shootOnePage(app)
        app.buttons["unit-creation-read"].firstMatch.tap()
        let confirm = app.buttons["unit-creation-read-confirm"].firstMatch
        if !confirm.appears(timeout: 120) { UITestSupport.saveProbe(app, name: "real-range-missing") }
        UITestSupport.saveProbe(app, name: "real-range-result")
        confirm.tap()
        let start = app.buttons["onboarding-plan-start"].firstMatch
        if !start.appears(timeout: 300) { UITestSupport.saveProbe(app, name: "real-range-plan-missing") }
        XCTAssertTrue(start.exists, "本物の Claude の計画が出ない")
        UITestSupport.saveProbe(app, name: "real-range-plan")
    }

    @MainActor
    func testRealClaudeReadsASyllabusAndPlansByLecture() throws {
        let app = try realClaudeCaptureApp(grade: "大学生・それ以外")
        shootOnePage(app)
        app.buttons["unit-creation-read"].firstMatch.tap()
        let lecture = app.buttons["unit-creation-lecture-7"].firstMatch
        if !lecture.appears(timeout: 120) { UITestSupport.saveProbe(app, name: "real-syllabus-missing") }
        lecture.tap()
        UITestSupport.saveProbe(app, name: "real-syllabus-result")
        app.buttons["unit-creation-read-confirm"].firstMatch.tap()
        let start = app.buttons["onboarding-plan-start"].firstMatch
        if !start.appears(timeout: 300) { UITestSupport.saveProbe(app, name: "real-syllabus-plan-missing") }
        XCTAssertTrue(start.exists, "本物の Claude の計画が出ない")
        UITestSupport.saveProbe(app, name: "real-syllabus-plan")
    }
}

extension UnitCreationUITests {
    @MainActor
    func testTwoWeakUnitsAndSelectionLimit() throws {
        continueAfterFailure = false
        let app = app()
        app.launch()
        defer { app.terminate() }
        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
        XCTAssertTrue(button("workbook-create-unit").appears(timeout: 30))
        button("workbook-create-unit").tap()
        XCTAssertTrue(button("onboarding-intent-weak").appears(timeout: 10))
        button("onboarding-intent-weak").tap()
        let first = button("平方根")
        let second = button("二次方程式")
        let third = button("相似な図形")
        let next = button("onboarding-weak-next")
        XCTAssertTrue(first.appears(timeout: 10))
        XCTAssertEqual(button("関数 y = ax²").label, "関数 ワイ イコール エー かける エックス の二乗")
        XCTAssertFalse(next.isEnabled)
        first.tap()
        second.tap()
        UITestSupport.saveProbe(app, name: "weak-selected")
        XCTAssertTrue(first.isSelected && second.isSelected && !third.isEnabled)
        first.tap()
        XCTAssertTrue(third.isEnabled && !first.isSelected && second.isSelected)
        first.tap()
        next.tap()
        let start = button("onboarding-plan-start")
        XCTAssertTrue(start.appears(timeout: 40))
        UITestSupport.saveProbe(app, name: "weak-plan")
        let check = button("onboarding-plan-subunit-7")
        if !check.isHittable { app.swipeUp() }
        XCTAssertTrue(check.exists)
        check.tap()
        XCTAssertTrue(check.isSelected)
        check.tap()
        XCTAssertFalse(check.isSelected)
        start.tap()
        XCTAssertTrue(button("workbook-unit-add-material").appears(timeout: 25))
        UITestSupport.saveProbe(app, name: "weak-created")
    }

    @MainActor
    func testNotificationExampleTracksHour() throws {
        continueAfterFailure = false
        let app = UITestSupport.deviceApp(arguments: ["-reset-onboarding", "-workbook-empty"])
        app.launchEnvironment["STRUIS_START_SCREEN"] = nil
        app.launchEnvironment["STRUIS_LEDGER"] = "memory"
        app.launchEnvironment["STRUIS_ONBOARDING_START"] = "notify"
        app.launchEnvironment["STRUIS_AGE_RANGE"] = "adult"
        app.launch()
        defer { app.terminate() }
        let hour = app.buttons["17:00"].firstMatch
        XCTAssertTrue(hour.appears(timeout: 20))
        hour.tap()
        let example = app.descendants(matching: .any)["onboarding-notification-example"].firstMatch
        XCTAssertTrue(example.label.contains("17:00"), example.label)
        UITestSupport.saveProbe(app, name: "notification-17")
        app.buttons["21:00"].firstMatch.tap()
        XCTAssertTrue(example.label.contains("21:00"), example.label)
    }
}
