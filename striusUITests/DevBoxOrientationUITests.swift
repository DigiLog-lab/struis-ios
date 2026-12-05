import XCTest

/// Dev Box で横向きの画面を撮るための一時的な UI テスト(端末を横に倒すだけ。PR には入れない)。
final class DevBoxOrientationUITests: XCTestCase {
    @MainActor
    func testRotateToLandscape() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(XCUIDevice.shared.orientation.isLandscape)
    }
}
