import UIKit
import XCTest

/// 上の帯の「区切りまでの問題数」の点と知識グラフの画面を、実際のタイムラインの画面で撮る(持ち主に見せる確かめ用。CI では流さない)。
///
/// `STRUIS_SKILL_DROPS_SHOTS`(撮った画面を置く場所。`TEST_RUNNER_` を付けて渡す)が無ければ飛ばす。
/// モデルの応答はモック(`STRUIS_DEVICE_TURNS=mock`)で、知識グラフも固定のもの(点 5 つ、前提の線 4 本)。
final class TimelineSkillDropsShotsUITests: XCTestCase {
    private static let toCamera: CGVector = CGVector(dx: -150, dy: -260)

    @MainActor
    private func outputDirectory() throws -> URL {
        guard let out: String = ProcessInfo.processInfo.environment["STRUIS_SKILL_DROPS_SHOTS"], !out.isEmpty else {
            throw XCTSkip("STRUIS_SKILL_DROPS_SHOTS が無い")
        }
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        return URL(fileURLWithPath: out)
    }

    /// 起動して `count` 問を撮って送り、最後の結果の画面まで進める(その日の最初の 1 問はスキルの ○× に数えないので、実際の状態は 2 問目で撮る)。
    @MainActor
    private func answerFirstProblem(arguments: [String], wrong: Bool, count: Int = 1, environment: [String: String] = [:],
                                    orientation: UIDeviceOrientation = .portrait,
                                    onProblem: (@MainActor (Int) -> Void)? = nil) -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app: XCUIApplication = XCUIApplication()
        app.launchArguments = ["-skip-onboarding"] + arguments
        if wrong { app.launchEnvironment["STRUIS_MOCK_TIMELINE_WRONG"] = "1" }
        app.launchEnvironment["STRUIS_DEVICE_TURNS"] = "mock"
        // 採点が「平方完成」を 1 つ挙げた、という応答にする(挙げないと、スキルの ○× が付かず、粒が動かない)。
        app.launchEnvironment["STRUIS_MOCK_TIMELINE_GRADED_SKILL"] = "quad.vertex_form"
        app.launchEnvironment["STRUIS_DEVICE_RUNTIME"] = "0"
        app.launchEnvironment["STRUIS_TEST_CAMERA_IMAGE"] = UITestSupport.paperImagePath
        app.launchEnvironment["STRUIS_TEST_CAPTURE_FINISH_SECONDS"] = UITestSupport.captureFinishSecondsWithoutRace
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launch()
        let result: XCUIElement = app.descendants(matching: .any)[wrong ? "timeline-result-wrong" : "timeline-result-correct"].firstMatch
        let onPad: Bool = UIDevice.current.userInterfaceIdiom == .pad
        for index in 0..<count {
            if index > 0 { app.buttons["timeline-next"].tap() }
            if onPad {
                // iPad は、書く面に書いて、「送る」を上に引いて答える。問題のパネルの上には書けないので、右寄りに書く。
                let ink: XCUIElement = app.descendants(matching: .any)["timeline-ink"].firstMatch
                XCTAssertTrue(app.descendants(matching: .any)["timeline-question"].firstMatch.appears(timeout: 60), "\(index + 1)問目が出ない")
                XCTAssertTrue(ink.appears(timeout: 10), "書く面が出ない")
                sleep(2)
                onProblem?(index)
                ink.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.45))
                    .press(forDuration: 0.05, thenDragTo: ink.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
                XCTAssertTrue(app.buttons["timeline-send"].appears(timeout: 5), "書いたのに「送る」にならない")
                app.buttons["timeline-send"].pullUp()
                XCTAssertTrue(result.appears(timeout: 40), "採点の結果が出ない")
                continue
            }
            XCTAssertTrue(app.buttons["timeline-capture"].appears(timeout: 60), "\(index + 1)問目が出ない")
            if let onProblem {
                // 問題が出る動きが落ち着くまで待ってから撮る。
                sleep(2)
                onProblem(index)
            }
            app.buttons["timeline-capture"].drag(by: Self.toCamera)
            let shutter: XCUIElement = app.buttons["chat-camera-shutter"]
            XCTAssertTrue(shutter.appears(timeout: 10), "撮る画面が出ない")
            shutter.tap()
            XCTAssertTrue(result.appears(timeout: 40), "採点の結果が出ない")
        }
        // 1 問も答えない時は、1 問目が出るまで待つ。
        if count == 0 { XCTAssertTrue(app.descendants(matching: .any)["timeline-question"].firstMatch.appears(timeout: 60), "1問目が出ない") }
        XCTAssertTrue(app.descendants(matching: .any)["timeline-goal-dots"].firstMatch.appears(timeout: 10), "区切りまでの点が出ない")
        // 結果が出る動きが落ち着くまで待つ。
        sleep(3)
        return app
    }

    @MainActor
    private func shot(_ name: String, into directory: URL) throws {
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent(name + ".png"))
    }

    /// 上の帯の点の列を押して、知識グラフの画面を開く。
    @MainActor
    private func openTree(_ app: XCUIApplication) {
        app.descendants(matching: .any)["timeline-goal-dots"].firstMatch.tap()
        XCTAssertTrue(app.buttons["timeline-skill-tree-close"].appears(timeout: 10), "知識グラフの画面が開かない")
        // 開く動きが落ち着くまで待つ。
        sleep(2)
    }

    /// スキルが区切りに届いた結果の画面で「次へ」を押すと、区切りの結果の画面(iPhone は全画面、iPad はカード)が開く。
    /// 「次へ」で予告が出て「続ける」を押すと閉じ、次の問題が出る(閉じないと、先へ進めなくなる)。既定の設定のまま確かめる。
    @MainActor
    func testGoalScreenOpensAndItsNextGoesToTheNextProblem() throws {
        if UIDevice.current.userInterfaceIdiom == .phone {
            continueAfterFailure = false
            try driveTimelinePage(reachingGoal: true)
            return
        }
        let app: XCUIApplication = answerFirstProblem(
            arguments: [], wrong: false, count: 2, environment: ["STRUIS_MOCK_TIMELINE_SEED_MARKS": "quad.vertex_form:oxoo"]
        )
        app.buttons["timeline-next"].tap()
        let next: XCUIElement = app.buttons["timeline-goal-next"]
        XCTAssertTrue(next.appears(timeout: 20), "区切りの結果の画面が出ない")
        if let directory = try? outputDirectory() {
            sleep(7)
            try shot("goal-result", into: directory)
        }
        next.tap()
        let resume = app.buttons["timeline-goal-continue"]
        XCTAssertTrue(resume.appears(timeout: 10), "次のスキルの予告が出ない")
        XCTAssertTrue(app.staticTexts["timeline-goal-description"].appears(timeout: 10), "予告の説明が出ない")
        if let directory = try? outputDirectory() { try shot("goal-intro", into: directory) }
        resume.tap()
        XCTAssertTrue(resume.waitForNonExistence(timeout: 20), "区切りの結果の画面が閉じない")
        XCTAssertFalse(next.exists)
        // 結果の画面(○ の判定)が消えて、次の問題になっている。
        let verdict: XCUIElement = app.descendants(matching: .any)["timeline-result-correct"].firstMatch
        XCTAssertTrue(verdict.waitForNonExistence(timeout: 30), "次の問題へ進まない")
        XCTAssertEqual(app.state, XCUIApplication.State.runningForeground, "結果の画面を閉じた後、アプリが動いていない")
        // 撮る先がある時は、閉じた後の画面を撮る(iPad で、カードの後ろのぼかしが残っていないのを目で見る)。
        if let directory: URL = try? outputDirectory() {
            sleep(2)
            try shot("goal-after-next", into: directory)
        }
        // 次の問題が解ける状態になっている。次のカードは撮る問題とは限らない(区切りの直後は、次のスキルの仕分けカードなどが
        // 来る)ので、解いている間はどのカードにも出る「飛ばす」で確かめる。
        XCTAssertTrue(app.buttons["timeline-skip"].appears(timeout: 30), "次の問題が出ない")
        app.terminate()
    }

    /// 実際の状態(正解・誤答)と、全部の状態を並べた確かめ用の状態を、結果の画面(上の帯の点)と知識グラフの画面の両方で撮る。
    @MainActor
    func testSkillDropsOnTheResult() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        let cases: [(name: String, arguments: [String], wrong: Bool, count: Int)] = [
            ("real-correct", [], false, 2), ("real-wrong", [], true, 2), ("demo", ["-skill-drops-demo"], false, 1),
        ]
        for item in cases {
            let app: XCUIApplication = answerFirstProblem(arguments: item.arguments, wrong: item.wrong, count: item.count)
            try shot(item.name + "-result", into: directory)
            openTree(app)
            try shot(item.name + "-tree", into: directory)
            app.terminate()
        }
    }

    /// 区切りの直後の次の 1 枚(`-timeline-step-up YES`)。「平方完成」にきのうの ○ を 4 つ付けておき、今日の 2 問目の ○ で区切りに届かせる。
    /// 区切りに届いた結果の画面、その時の知識グラフ、「次へ」で進んだ次の問題を撮る。
    @MainActor
    func testStepUpAfterTheGoal() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        let app: XCUIApplication = answerFirstProblem(arguments: ["-timeline-step-up", "YES"], wrong: false, count: 2,
                                                      environment: ["STRUIS_MOCK_TIMELINE_SEED_MARKS": "quad.vertex_form:4"])
        try shot("stepup-result", into: directory)
        XCTAssertTrue(app.descendants(matching: .any)["timeline-step-up-label"].firstMatch.exists, "区切りの直後の 1 枚の名前が下の帯に出ていない")
        openTree(app)
        try shot("stepup-tree", into: directory)
        app.buttons["timeline-skill-tree-close"].tap()
        sleep(2)
        app.buttons["timeline-next"].tap()
        XCTAssertTrue(app.buttons["timeline-capture"].appears(timeout: 30), "次の問題が出ない")
        sleep(2)
        try shot("stepup-next", into: directory)
        app.terminate()
    }

    /// 区切りの結果の画面(`-timeline-goal-screen YES`)。区切りに届いた結果の画面で「次へ」を押すと全画面で開き、その画面の「次へ」で
    /// 次の問題へ進む。録画して動きを見る(`STRUIS_GOAL_SCREEN_SLOW` があれば、動きを遅くする)。
    @MainActor
    func testGoalReachedScreen() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        var environment: [String: String] = ["STRUIS_MOCK_TIMELINE_SEED_MARKS": "quad.vertex_form:4"]
        let slowText: String = ProcessInfo.processInfo.environment["STRUIS_GOAL_SCREEN_SLOW"] ?? ""
        let slow: Double = Double(slowText) ?? 1
        if slow != 1 { environment["STRUIS_GOAL_SCREEN_SLOW"] = slowText }
        let prefix: String = slow == 1 ? "goal" : "goal-slow"
        let app: XCUIApplication = answerFirstProblem(
            arguments: ["-timeline-step-up", "YES", "-timeline-goal-screen", "YES"], wrong: false, count: 2, environment: environment
        )
        try shot(prefix + "-0-result", into: directory)
        app.buttons["timeline-next"].tap()
        XCTAssertTrue(app.buttons["timeline-goal-next"].appears(timeout: 20), "区切りの結果の画面が出ない")
        // 動きが終わるまで待つ。
        sleep(UInt32((6 * slow).rounded(.up)))
        try shot(prefix + "-1-screen", into: directory)
        app.buttons["timeline-goal-next"].tap()
        XCTAssertTrue(app.staticTexts["timeline-goal-description"].appears(timeout: 10))
        try shot(prefix + "-intro", into: directory)
        app.buttons["timeline-goal-continue"].tap()
        XCTAssertTrue(app.buttons["timeline-capture"].appears(timeout: 30), "次の問題が出ない")
        sleep(2)
        try shot(prefix + "-2-next", into: directory)
        app.terminate()
    }

    /// 区切りの結果の画面で、区切りの判定に使った答案に × が 1 つある時(○×○○ の後に、今日の ○)。動きを 3 倍に遅くして、
    /// 点が落ちている途中と、終わった後を撮る。
    @MainActor
    func testGoalReachedScreenWithAMiss() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        let app: XCUIApplication = answerFirstProblem(arguments: ["-timeline-step-up", "YES", "-timeline-goal-screen", "YES"], wrong: false, count: 2,
                                                      environment: ["STRUIS_MOCK_TIMELINE_SEED_MARKS": "quad.vertex_form:oxoo", "STRUIS_GOAL_SCREEN_SLOW": "3"])
        try shot("goal-miss-0-result", into: directory)
        app.buttons["timeline-next"].tap()
        XCTAssertTrue(app.buttons["timeline-goal-next"].appears(timeout: 20), "区切りの結果の画面が出ない")
        for index in 1...4 {
            try shot("goal-miss-\(index)-falling", into: directory)
            usleep(900_000)
        }
        sleep(16)
        try shot("goal-miss-5-screen", into: directory)
        app.terminate()
    }

    /// 問題を解く画面と結果の画面を、続きの 1 問目・2 問目・3 問目で撮る(画面の部品を減らす前後を見比べる用)。
    @MainActor
    func testTimelineScreens() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        let app: XCUIApplication = answerFirstProblem(
            arguments: ["-timeline-step-up", "YES"], wrong: false, count: 2, environment: ["STRUIS_MOCK_TIMELINE_SEED_MARKS": "quad.vertex_form:4"],
            onProblem: { index in try? XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent("screen-\(index + 1)-solving.png")) }
        )
        try shot("screen-2-result", into: directory)
        app.buttons["timeline-next"].tap()
        XCTAssertTrue(app.buttons["timeline-capture"].appears(timeout: 30), "次の問題が出ない")
        sleep(2)
        try shot("screen-3-solving", into: directory)
        app.terminate()
    }

    /// iPad で、問題を解く画面を縦向きと横向きで撮る(画面の部品を減らした後に、並びが崩れていないかを見る)。iPad でだけ動く。
    @MainActor
    func testTimelineScreensOnPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad の並びだけ")
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        let app: XCUIApplication = XCUIApplication()
        app.launchArguments = ["-skip-onboarding"]
        app.launchEnvironment["STRUIS_DEVICE_TURNS"] = "mock"
        app.launchEnvironment["STRUIS_DEVICE_RUNTIME"] = "0"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["timeline-question"].firstMatch.appears(timeout: 60), "1問目が出ない")
        let turns: [(name: String, orientation: UIDeviceOrientation)] = [("portrait", .portrait), ("landscape", .landscapeLeft)]
        for turn in turns {
            XCUIDevice.shared.orientation = turn.orientation
            sleep(4)
            try shot("pad-1-solving-" + turn.name, into: directory)
        }
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
    }

    /// 銅色の丸いボタン(答え・次へ)の大きさを、72pt(今まで)・60pt・52pt(ほかのボタンと同じ)で撮って見比べる。
    @MainActor
    func testProminentButtonSizes() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        for size in ["72", "60", "52"] {
            let app: XCUIApplication = answerFirstProblem(
                arguments: ["-timeline-prominent-diameter", size], wrong: false, count: 1,
                onProblem: { _ in try? XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent("size-\(size)-solving.png")) }
            )
            try shot("size-\(size)-result", into: directory)
            app.terminate()
        }
    }

    /// 区切りの結果の画面が、知識グラフから粒へ寄って始まるのを撮る。録画して動きを見る。確かめたい条件は、テストの環境変数で渡す:
    /// 動きを遅くする倍率、スキルの多い知識グラフに差し替えるか(`STRUIS_GOAL_GRAPH_DEMO=big`)、続けて撮る枚数。
    @MainActor
    func testGoalZoomFromGraph() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        let runner: [String: String] = ProcessInfo.processInfo.environment
        var environment: [String: String] = ["STRUIS_MOCK_TIMELINE_SEED_MARKS": "quad.vertex_form:oxoo"]
        for key in ["STRUIS_GOAL_SCREEN_SLOW", "STRUIS_GOAL_GRAPH_DEMO", "STRUIS_GOAL_BACKDROP"] {
            if let value: String = runner[key], !value.isEmpty { environment[key] = value }
        }
        let name: String = "zoom" + (runner["STRUIS_GOAL_ZOOM_NAME"].map { "-" + $0 } ?? "")
        // iPad の横向きで撮る時は `STRUIS_GOAL_ORIENTATION=landscape`。
        let orientation: UIDeviceOrientation = runner["STRUIS_GOAL_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
        let app: XCUIApplication = answerFirstProblem(
            arguments: ["-timeline-step-up", "YES", "-timeline-goal-screen", "YES"], wrong: false, count: 2, environment: environment,
            orientation: orientation
        )
        defer { XCUIDevice.shared.orientation = .portrait }
        let count: Int = Int(runner["STRUIS_GOAL_ZOOM_SHOTS"] ?? "") ?? 14
        app.buttons["timeline-next"].tap()
        for index in 1...count {
            try shot("\(name)-\(String(format: "%02d", index))", into: directory)
        }
        XCTAssertTrue(app.buttons["timeline-goal-next"].appears(timeout: 20), "区切りの結果の画面が出ない")
        sleep(count > 14 ? 6 : 14)
        try shot("\(name)-end", into: directory)
        app.terminate()
    }

    /// 区切りの結果の画面の玉が、端末の傾きで動くのを撮る。シミュレータには傾きのセンサーが無いので、確かめ用の入口
    /// (`STRUIS_GOAL_TILT_DEMO`)から、左右に 30 度ずつ傾けたのと同じ値を流す。録画して動きを見る。
    @MainActor
    func testGoalBallTilt() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        // 確かめたい条件は、テストの環境変数で渡す: 傾きを流し始めるまでの秒(既定 7 = 玉が満ちた後)、動きを遅くする倍率、満ちた時の量。
        let runner: [String: String] = ProcessInfo.processInfo.environment
        var environment: [String: String] = [
            "STRUIS_MOCK_TIMELINE_SEED_MARKS": "quad.vertex_form:oxoo",
            "STRUIS_GOAL_TILT_DEMO": runner["STRUIS_GOAL_TILT_DEMO"] ?? "7",
        ]
        for key in ["STRUIS_GOAL_SCREEN_SLOW", "STRUIS_GOAL_FULL_LEVEL"] {
            if let value: String = runner[key], !value.isEmpty { environment[key] = value }
        }
        let name: String = "tilt" + (runner["STRUIS_GOAL_TILT_NAME"].map { "-" + $0 } ?? "")
        let app: XCUIApplication = answerFirstProblem(
            arguments: ["-timeline-step-up", "YES", "-timeline-goal-screen", "YES"], wrong: false, count: 2, environment: environment
        )
        app.buttons["timeline-next"].tap()
        XCTAssertTrue(app.buttons["timeline-goal-next"].appears(timeout: 20), "区切りの結果の画面が出ない")
        // 傾きの値が流れている間を、間を空けて撮る。
        for index in 1...16 {
            try shot("\(name)-\(String(format: "%02d", index))", into: directory)
            usleep(700_000)
        }
        sleep(8)
        try shot("\(name)-end", into: directory)
        app.terminate()
    }

    /// 自分で丸付けの問題で、銅色の「答え」が列のいちばん下に来るのを撮る(72pt と 52pt)。「答え」を押した後も撮る。
    @MainActor
    func testAnswerButtonAtTheBottom() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        for size in ["72", "52"] {
            let app: XCUIApplication = answerFirstProblem(arguments: ["-timeline-prominent-diameter", size], wrong: false, count: 0)
            try shot("swap-\(size)-solving", into: directory)
            XCTAssertTrue(app.buttons["timeline-answer"].appears(timeout: 10), "「答え」が出ない")
            app.buttons["timeline-answer"].tap()
            sleep(2)
            try shot("swap-\(size)-revealed", into: directory)
            app.terminate()
        }
    }

    /// 列を押して知識グラフの画面を開き、粒を指で引っぱり、閉じる(録画して動きを見る用)。練習中の粒を定着した塊に近づけ、次に、定着した粒を塊から引き離す。
    @MainActor
    func testPullingDrops() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        let app: XCUIApplication = answerFirstProblem(arguments: ["-skill-drops-demo"], wrong: false)
        sleep(1)
        openTree(app)
        func drop(_ id: String) -> XCUIElement { app.descendants(matching: .any)["timeline-skill-drop-" + id].firstMatch }
        let open: XCUIElement = drop("quad.axis_vs_range")
        let settled: XCUIElement = drop("quad.vertex_form")
        let root: XCUIElement = drop("quad.expand")
        XCTAssertTrue(open.exists && settled.exists && root.exists, "粒が見つからない")
        try shot("pull-0-before", into: directory)
        let middle: CGVector = CGVector(dx: 0.5, dy: 0.5)
        // 練習中の粒を、定着した粒のすぐ隣まで引いて止める。
        open.coordinate(withNormalizedOffset: middle).press(forDuration: 0.3, thenDragTo: settled.coordinate(withNormalizedOffset: CGVector(dx: 1.3, dy: 0.5)),
                                                             withVelocity: 110, thenHoldForDuration: 1.6)
        sleep(2)
        // 定着した粒を、つながった塊から横へ引き離して止める(くびれが細くなって切れる)。
        let start: XCUICoordinate = root.coordinate(withNormalizedOffset: middle)
        start.press(forDuration: 0.3, thenDragTo: start.withOffset(CGVector(dx: -130, dy: -70)), withVelocity: 70, thenHoldForDuration: 1.6)
        sleep(2)
        try shot("pull-1-after", into: directory)
        app.buttons["timeline-skill-tree-close"].tap()
        sleep(2)
        app.terminate()
    }
}

/// 数式の出る所の見切れ・記法の露出を撮る(持ち主に見せる確かめ用。CI では流さない)。
/// `STRUIS_MATH_SHOTS`(撮った画面を置く場所。`TEST_RUNNER_` を付けて渡す)が無ければ飛ばす。
final class TimelineMathShotsUITests: XCTestCase {
    @MainActor
    private func outputDirectory() throws -> URL {
        guard let out: String = ProcessInfo.processInfo.environment["STRUIS_MATH_SHOTS"], !out.isEmpty else {
            throw XCTSkip("STRUIS_MATH_SHOTS が無い")
        }
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        return URL(fileURLWithPath: out)
    }

    /// 空欄の枠(`\boxed{…}` など)の入った問題を 1 枚ずつ出して撮る。枠の書き方は実際の出題で見かけるものを並べる。
    static let blanks: [String] = [
        "\\int \\cos 8x\\,dx = \\boxed{\\phantom{0}}\\sin 8x + C",
        "\\int \\cos 8x\\,dx = \\boxed{\\phantom{\\dfrac{1}{8}}}\\sin 8x + C",
        "\\int \\cos 8x\\,dx = \\boxed{\\quad}\\,\\sin 8x + C",
        "\\int \\cos 8x\\,dx = \\square\\,\\sin 8x + C",
        "\\int \\cos 8x\\,dx = \\fbox{\\phantom{00}}\\sin 8x + C",
    ]

    @MainActor
    func testBlankBoxInTheProblem() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        let path: String = NSTemporaryDirectory() + "struis-blank-batch.json"
        let cards: [[String: Any]] = Self.blanks.map { ["prompt": "等式が成り立つように、空欄に入る数を答えなさい。", "math": $0, "answer_key": "1/8"] }
        try JSONSerialization.data(withJSONObject: ["cards": cards]).write(to: URL(fileURLWithPath: path))
        for index in Self.blanks.indices {
            let app: XCUIApplication = XCUIApplication()
            app.launchArguments = ["-skip-onboarding"]
            app.launchEnvironment["STRUIS_DEVICE_TURNS"] = "mock"
            app.launchEnvironment["STRUIS_DEVICE_RUNTIME"] = "0"
            app.launchEnvironment["STRUIS_MOCK_TIMELINE_BATCH_FILE"] = path
            app.launchEnvironment["STRUIS_MOCK_TIMELINE_CARD_START"] = String(index)
            app.launch()
            // 撮る問題のカードには「撮る」がある(問いの文が無いカードでは `timeline-question` が出ない)。
            _ = app.buttons["timeline-skip"].appears(timeout: 60)
            // WebView で描く数式(\boxed など)は、起動直後の初回は描き終わるまで時間がかかる。
            sleep(20)
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent("blank-\(index).png"))
            app.terminate()
        }
    }

    /// 名前に LaTeX が入った知識グラフを、問題を 2 問解いてから開いて撮る。
    @MainActor
    func testLatexSkillNamesInTheTree() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        let app: XCUIApplication = XCUIApplication()
        app.launchArguments = ["-skip-onboarding"]
        app.launchEnvironment["STRUIS_DEVICE_TURNS"] = "mock"
        app.launchEnvironment["STRUIS_DEVICE_RUNTIME"] = "0"
        app.launchEnvironment["STRUIS_MOCK_TIMELINE_LATEX_NAMES"] = "1"
        app.launchEnvironment["STRUIS_MOCK_TIMELINE_GRADED_SKILL"] = "quad.vertex_form"
        app.launchEnvironment["STRUIS_TEST_CAMERA_IMAGE"] = UITestSupport.paperImagePath
        app.launchEnvironment["STRUIS_TEST_CAPTURE_FINISH_SECONDS"] = UITestSupport.captureFinishSecondsWithoutRace
        app.launch()
        let result: XCUIElement = app.descendants(matching: .any)["timeline-result-correct"].firstMatch
        let ink: XCUIElement = app.descendants(matching: .any)["timeline-ink"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["timeline-question"].firstMatch.appears(timeout: 60), "問題が出ない")
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(ink.appears(timeout: 10), "書く面が出ない")
            sleep(2)
            ink.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.45))
                .press(forDuration: 0.05, thenDragTo: ink.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
            XCTAssertTrue(app.buttons["timeline-send"].appears(timeout: 5), "書いたのに「送る」にならない")
            app.buttons["timeline-send"].pullUp()
        } else {
            XCTAssertTrue(app.buttons["timeline-capture"].appears(timeout: 60), "問題が出ない")
            sleep(2)
            app.buttons["timeline-capture"].drag(by: CGVector(dx: -150, dy: -260))
            let shutter: XCUIElement = app.buttons["chat-camera-shutter"]
            XCTAssertTrue(shutter.appears(timeout: 10), "撮る画面が出ない")
            shutter.tap()
        }
        XCTAssertTrue(result.appears(timeout: 40), "採点の結果が出ない")
        sleep(3)
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent("names-result.png"))
        app.descendants(matching: .any)["timeline-goal-dots"].firstMatch.tap()
        XCTAssertTrue(app.buttons["timeline-skill-tree-close"].appears(timeout: 10), "知識グラフの画面が開かない")
        sleep(2)
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent("names-tree.png"))
        app.terminate()
    }
}
