import UIKit
import XCTest

/// 2026-12-12 に iPad の実機で残っていた表示崩れを撮る(持ち主に見せる確かめ用。CI では流さない)。
/// - 問題のカードの数式(積和の公式)の右が切れる。
/// - iPad の標準の道具パレットが、書いた答案の上に重なる。
/// - 採点中のカプセルの近くをペンの線が通ると、かけらがちぎれて浮いたまま残り、カプセルが膨らむ。
/// - スキルのつながりの画面で、左端の粒が切れ、凡例が下の段に重なる。
///
/// `STRUIS_DEVICE_LEFTOVER_SHOTS`(撮った画面を置く場所)と `STRUIS_DEVICE_LEFTOVER_BATCH`(積和の公式のカードの JSON)を
/// `TEST_RUNNER_` を付けて渡す。無ければ飛ばす。名前の頭は `STRUIS_DEVICE_LEFTOVER_PREFIX`(before / after)。
final class TimelineDeviceLeftoverShotsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    @MainActor
    private func output() throws -> (URL, String) {
        guard let out: String = environment["STRUIS_DEVICE_LEFTOVER_SHOTS"], !out.isEmpty else {
            throw XCTSkip("STRUIS_DEVICE_LEFTOVER_SHOTS が無い")
        }
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        return (URL(fileURLWithPath: out), environment["STRUIS_DEVICE_LEFTOVER_PREFIX"] ?? "shot")
    }

    @MainActor
    private func shot(_ name: String, _ out: (URL, String)) throws {
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: out.0.appendingPathComponent("\(out.1)-\(name).png"))
    }

    /// 数式のカードに書き、道具パレットと数式を撮る。送って採点中にし、ペンの線がカプセルの近くを通った後を撮る。
    @MainActor
    func testProblemCardInkAndGrading() throws {
        let out = try output()
        let app: XCUIApplication = UITestSupport.deviceApp(arguments: ["-skip-onboarding"])
        app.launchEnvironment["STRUIS_START_SCREEN"] = nil
        // 前の起動の知識グラフ・答案を持ち越さない。
        app.launchEnvironment["STRUIS_LEDGER"] = "memory"
        app.launchEnvironment["STRUIS_MOCK_TIMELINE_BATCH_FILE"] = environment["STRUIS_DEVICE_LEFTOVER_BATCH"]
        app.launchEnvironment["STRUIS_MOCK_GRADING_PROGRESS"] = "AI の最初の応答を待っています"
        app.launchEnvironment["STRUIS_MOCK_GRADING_HOLD_MS"] = "60000"
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.descendants(matching: .any)["timeline-question"].firstMatch.appears(timeout: 60), "1問目が出ない")
        // WebView の数式は、初めて描き終わるまで時間がかかる。
        sleep(20)
        let ink: XCUIElement = app.descendants(matching: .any)["timeline-ink"].firstMatch
        XCTAssertTrue(ink.appears(timeout: 5), "書く面が無い")
        for (index, y) in [0.25, 0.4, 0.55].enumerated() {
            ink.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: y))
                .press(forDuration: 0.05, thenDragTo: ink.coordinate(withNormalizedOffset: CGVector(dx: 0.7 + 0.05 * Double(index), dy: y + 0.04)))
        }
        sleep(2)
        try shot("1-write", out)
        // 縦向き(問題のカードが狭くなり、長い式は折り返す)。
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        try shot("1b-portrait", out)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        let send: XCUIElement = app.buttons["timeline-send"]
        XCTAssertTrue(send.appears(timeout: 5), "書いたのに「送る」にならない")
        send.pullUp()
        let grading: XCUIElement = app.descendants(matching: .any)["timeline-grading"].firstMatch
        XCTAssertTrue(grading.appears(timeout: 15), "採点中にならない")
        sleep(3)
        // 採点中も書き続ける時のように、「採点中」の近くから左上へ線を引く。
        let pill: XCUIElement = app.staticTexts["採点中"].firstMatch
        if pill.exists {
            pill.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.1))
                .press(forDuration: 0.05, thenDragTo: pill.coordinate(withNormalizedOffset: CGVector(dx: -1.5, dy: -3.5)))
            sleep(1)
            pill.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2))
                .press(forDuration: 0.4, thenDragTo: pill.coordinate(withNormalizedOffset: CGVector(dx: -0.3, dy: -0.4)))
        }
        sleep(3)
        try shot("2-grading", out)
        app.terminate()
    }

    /// 横に広い知識グラフで、スキルのつながりの画面を開いて撮る。
    @MainActor
    func testWideSkillTree() throws {
        let out = try output()
        let app: XCUIApplication = UITestSupport.deviceApp(arguments: ["-skip-onboarding", "-skill-drops-demo", "-skill-drops-wide"])
        app.launchEnvironment["STRUIS_START_SCREEN"] = nil
        // 前の起動の知識グラフ・答案を持ち越さない。
        app.launchEnvironment["STRUIS_LEDGER"] = "memory"
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.descendants(matching: .any)["timeline-question"].firstMatch.appears(timeout: 60), "1問目が出ない")
        sleep(3)
        app.descendants(matching: .any)["timeline-goal-dots"].firstMatch.tap()
        XCTAssertTrue(app.buttons["timeline-skill-tree-close"].appears(timeout: 10), "知識グラフの画面が開かない")
        sleep(3)
        try shot("3-tree", out)
        app.swipeUp()
        sleep(2)
        try shot("4-tree-bottom", out)
        app.terminate()
    }
}
