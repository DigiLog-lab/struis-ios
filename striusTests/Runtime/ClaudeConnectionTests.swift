import XCTest
@testable import strius

/// Claude(api.anthropic.com)への接続の張り直し。黙って切れた接続を、次の採点に使い回さない(2026-12-08)。
final class ClaudeConnectionTests: XCTestCase {
    private final class Clock: @unchecked Sendable {
        var now: TimeInterval = 1_000
    }

    private func connection(_ clock: Clock) -> ClaudeConnection {
        ClaudeConnection(now: { clock.now }, make: { URLSession(configuration: .ephemeral) })
    }

    func testReusesARecentlyUsedConnection() {
        let clock = Clock()
        let connection = connection(clock)
        let first = connection.session()
        XCTAssertTrue(first.fresh)
        clock.now += 5
        let second = connection.session()
        XCTAssertFalse(second.fresh)
        XCTAssertTrue(first.session === second.session)
    }

    func testReconnectsAfterIdleLongerThanTheLimit() {
        let clock = Clock()
        let connection = connection(clock)
        let first = connection.session()
        clock.now += ClaudeConnection.idleLimit + 1
        let second = connection.session()
        XCTAssertTrue(second.fresh)
        XCTAssertFalse(first.session === second.session)
        XCTAssertEqual(connection.generation, 2)
    }

    func testTouchKeepsTheConnection() {
        let clock = Clock()
        let connection = connection(clock)
        let first = connection.session()
        clock.now += 120
        connection.touch()
        clock.now += 5
        let second = connection.session()
        XCTAssertFalse(second.fresh)
        XCTAssertTrue(first.session === second.session)
    }

    /// 時間切れ・キャンセル・通信の失敗のあと、次の要求は新しい接続で送る。
    func testDiscardForcesANewConnection() {
        let clock = Clock()
        let connection = connection(clock)
        let first = connection.session()
        connection.discard()
        let second = connection.session()
        XCTAssertTrue(second.fresh)
        XCTAssertFalse(first.session === second.session)
    }

    func testResponseStartIsShorterThanTheAnswerTurnLimit() {
        XCTAssertLessThanOrEqual(ClaudeTurnRunner.Timeouts().responseStart, .seconds(15))
    }

    /// 見出しの 10 秒は、本文を送り終えてから数える。送っている間は打ち切らない。
    func testHeaderDeadlineStartsAfterTheBodyIsUploaded() {
        let watch = ClaudeStreamWatch()
        watch.markSent()
        XCTAssertNil(watch.waitingForResponse, "アップロード中は見出しの期限に入れない")
        watch.markUploaded()
        let waited = watch.waitingForResponse
        XCTAssertNotNil(waited)
        XCTAssertLessThan(waited ?? 999, 2)
        watch.respond()
        XCTAssertNil(watch.waitingForResponse)
    }
}
