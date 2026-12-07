import UIKit
import XCTest

/// 問題を解く画面の「中身の無い残り」を撮る(持ち主に見せる確かめ用。CI では流さない)。
/// 2026-12-07 に iPad 横向きで、次の問題が無い時の空の下の帯と、書き始めて消えた「質問」の丸のガラスだけが残っていた。
///
/// `STRUIS_LEFTOVER_SHOTS`(撮った画面を置く場所。`TEST_RUNNER_` を付けて渡す)が無ければ飛ばす。
final class TimelineEmptyLeftoverShotsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    private func outputDirectory() throws -> URL {
        guard let out: String = ProcessInfo.processInfo.environment["STRUIS_LEFTOVER_SHOTS"], !out.isEmpty else {
            throw XCTSkip("STRUIS_LEFTOVER_SHOTS が無い")
        }
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        return URL(fileURLWithPath: out)
    }

    @MainActor
    private func shot(_ name: String, into directory: URL) throws {
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent(name + ".png"))
    }

    /// 1 問目を出し、書く前と書いた後を撮る。`STRUIS_LEFTOVER_ARGS`(空白区切り)で起動引数を足せる。
    @MainActor
    func testSolvingShots() throws {
        let out: URL = try outputDirectory()
        let onPad: Bool = UIDevice.current.userInterfaceIdiom == .pad
        let extra: [String] = (ProcessInfo.processInfo.environment["STRUIS_LEFTOVER_ARGS"] ?? "")
            .split(separator: " ").map(String.init)
        let prefix: String = ProcessInfo.processInfo.environment["STRUIS_LEFTOVER_PREFIX"] ?? (onPad ? "ipad" : "iphone")
        let app: XCUIApplication = UITestSupport.deviceApp(arguments: ["-skip-onboarding"] + extra)
        app.launchEnvironment["STRUIS_START_SCREEN"] = nil
        app.launch()
        if onPad { XCUIDevice.shared.orientation = .landscapeLeft }
        XCTAssertTrue(app.descendants(matching: .any)["timeline-question"].firstMatch.appears(timeout: 60), "1問目が出ない")
        sleep(3)
        try shot("\(prefix)-1-before-ink", into: out)
        let ink: XCUIElement = app.descendants(matching: .any)["timeline-ink"].firstMatch
        if ink.appears(timeout: 5) {
            // 問題の列・パネルの上には書けないので、右寄りに書く。
            ink.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.35))
                .press(forDuration: 0.05, thenDragTo: ink.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.4)))
            sleep(3)
            try shot("\(prefix)-2-after-ink", into: out)
        }
    }
}
