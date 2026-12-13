import UIKit
import XCTest

/// 採点中の進捗の文(「手元での確認が終わりました」など)の位置を撮る(持ち主に見せる確かめ用。CI では流さない)。
/// 2026-12-11 に iPad の TestFlight で、この文が「採点中」のボタンの上ではなく、画面の左下の端(問題のカードの下)に
/// 切れて出ていた。
///
/// `STRUIS_GRADING_SHOTS`(撮った画面を置く場所。`TEST_RUNNER_` を付けて渡す)が無ければ飛ばす。
final class TimelineGradingProgressShotsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    func testGradingProgressShots() throws {
        guard let out: String = ProcessInfo.processInfo.environment["STRUIS_GRADING_SHOTS"], !out.isEmpty else {
            throw XCTSkip("STRUIS_GRADING_SHOTS が無い")
        }
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let directory: URL = URL(fileURLWithPath: out)
        let onPad: Bool = UIDevice.current.userInterfaceIdiom == .pad
        let prefix: String = ProcessInfo.processInfo.environment["STRUIS_GRADING_PREFIX"] ?? (onPad ? "ipad" : "iphone")
        let app: XCUIApplication = UITestSupport.deviceApp(arguments: ["-skip-onboarding"])
        app.launchEnvironment["STRUIS_START_SCREEN"] = nil
        app.launchEnvironment["STRUIS_MOCK_GRADING_PROGRESS"] = "手元での確認が終わりました"
        app.launchEnvironment["STRUIS_MOCK_GRADING_HOLD_MS"] = "30000"
        app.launch()
        if onPad { XCUIDevice.shared.orientation = .landscapeLeft }
        XCTAssertTrue(app.descendants(matching: .any)["timeline-question"].firstMatch.appears(timeout: 60), "1問目が出ない")
        sleep(2)
        let ink: XCUIElement = app.descendants(matching: .any)["timeline-ink"].firstMatch
        XCTAssertTrue(ink.appears(timeout: 5), "書く面が無い")
        // 問題の列・パネルの上には書けないので、右寄りに書く。
        ink.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.35))
            .press(forDuration: 0.05, thenDragTo: ink.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.4)))
        let send: XCUIElement = app.buttons["timeline-send"]
        XCTAssertTrue(send.appears(timeout: 5), "書いたのに「送る」にならない")
        send.pullUp()
        XCTAssertTrue(app.descendants(matching: .any)["turn-live-headline"].firstMatch.appears(timeout: 15), "進捗の文が出ない")
        sleep(2)
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent("\(prefix)-grading.png"))
    }
}
