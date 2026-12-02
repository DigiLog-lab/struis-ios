import XCTest

/// 解いた後のカードの「知識グラフの粒」を、実際のタイムラインの画面で撮る(持ち主に見せる確かめ用。CI では流さない)。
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
    private func answerFirstProblem(arguments: [String], wrong: Bool, count: Int = 1) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app: XCUIApplication = XCUIApplication()
        app.launchArguments = ["-skip-onboarding"] + arguments
        if wrong { app.launchEnvironment["STRUIS_MOCK_TIMELINE_WRONG"] = "1" }
        app.launchEnvironment["STRUIS_DEVICE_TURNS"] = "mock"
        // 採点が「平方完成」を 1 つ挙げた、という応答にする(挙げないと、スキルの ○× が付かず、粒が動かない)。
        app.launchEnvironment["STRUIS_MOCK_TIMELINE_GRADED_SKILL"] = "quad.vertex_form"
        app.launchEnvironment["STRUIS_DEVICE_RUNTIME"] = "0"
        app.launchEnvironment["STRUIS_TEST_CAMERA_IMAGE"] = UITestSupport.paperImagePath
        app.launchEnvironment["STRUIS_TEST_CAPTURE_FINISH_SECONDS"] = UITestSupport.captureFinishSecondsWithoutRace
        app.launch()
        let result: XCUIElement = app.descendants(matching: .any)[wrong ? "timeline-result-wrong" : "timeline-result-correct"].firstMatch
        for index in 0..<count {
            if index > 0 { app.buttons["timeline-next"].tap() }
            XCTAssertTrue(app.buttons["timeline-capture"].appears(timeout: 60), "\(index + 1)問目が出ない")
            app.buttons["timeline-capture"].drag(by: Self.toCamera)
            let shutter: XCUIElement = app.buttons["chat-camera-shutter"]
            XCTAssertTrue(shutter.appears(timeout: 10), "撮る画面が出ない")
            shutter.tap()
            XCTAssertTrue(result.appears(timeout: 40), "採点の結果が出ない")
        }
        XCTAssertTrue(app.descendants(matching: .any)["timeline-skill-drops"].firstMatch.appears(timeout: 10), "粒のカードが出ない")
        // 結果が出る動きが落ち着くまで待つ。
        sleep(3)
        return app
    }

    @MainActor
    private func shot(_ name: String, into directory: URL) throws {
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent(name + ".png"))
    }

    /// 粒のカードが画面の下に隠れている時は、結果を上へ送る(粒の上では引かない)。
    @MainActor
    private func bringDropsIntoView(_ app: XCUIApplication) {
        let card: XCUIElement = app.descendants(matching: .any)["timeline-skill-drops"].firstMatch
        for _ in 0..<3 where card.frame.maxY > app.frame.height - 170 {
            let from: XCUICoordinate = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -220)), withVelocity: 500, thenHoldForDuration: 0.3)
            sleep(1)
        }
    }

    /// 粒の列を押して、知識グラフの画面を開く。
    @MainActor
    private func openTree(_ app: XCUIApplication) {
        app.descendants(matching: .any)["timeline-skill-drops"].firstMatch.tap()
        XCTAssertTrue(app.buttons["timeline-skill-tree-close"].appears(timeout: 10), "知識グラフの画面が開かない")
        // 開く動きが落ち着くまで待つ。
        sleep(2)
    }

    /// 実際の状態(正解・誤答)と、全部の状態を並べた確かめ用の状態を、解いた後のカードの列と知識グラフの画面の両方で撮る。
    @MainActor
    func testSkillDropsOnTheResult() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        let cases: [(name: String, arguments: [String], wrong: Bool, count: Int)] = [
            ("real-correct", [], false, 2), ("real-wrong", [], true, 2), ("demo", ["-skill-drops-demo"], false, 1),
        ]
        for item in cases {
            let app: XCUIApplication = answerFirstProblem(arguments: item.arguments, wrong: item.wrong, count: item.count)
            bringDropsIntoView(app)
            try shot(item.name + "-row", into: directory)
            openTree(app)
            try shot(item.name + "-tree", into: directory)
            app.terminate()
        }
    }

    /// 列を押して知識グラフの画面を開き、粒を指で引っぱり、閉じる(録画して動きを見る用)。練習中の粒を定着した塊に近づけ、次に、定着した粒を塊から引き離す。
    @MainActor
    func testPullingDrops() throws {
        let directory: URL = try outputDirectory()
        continueAfterFailure = true
        let app: XCUIApplication = answerFirstProblem(arguments: ["-skill-drops-demo"], wrong: false)
        bringDropsIntoView(app)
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
