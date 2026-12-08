#if DEBUG || STRUIS_INTERNAL
import XCTest
@testable import strius

/// ChatGPT への接続の張り直し(2026-12-08: 書いている間に黙って切れた接続に要求が載り、採点が 45〜85 秒止まった)。
final class ChatGPTConnectionTests: XCTestCase {
    private final class Clock: @unchecked Sendable {
        var now: TimeInterval = 1_000
    }

    private func connection(_ clock: Clock) -> ChatGPTConnection {
        ChatGPTConnection(now: { clock.now }, make: { URLSession(configuration: .ephemeral) })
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

    /// 答案を書いている間(台帳では 67〜156 秒)使わなかった接続は使い回さない。
    func testReconnectsAfterIdleLongerThanTheLimit() {
        let clock = Clock()
        let connection = connection(clock)
        let first = connection.session()
        clock.now += ChatGPTConnection.idleLimit + 1
        let second = connection.session()
        XCTAssertTrue(second.fresh)
        XCTAssertFalse(first.session === second.session)
        XCTAssertEqual(connection.generation, 2)
    }

    /// 長いストリームを読み終えた直後は、まだ生きている接続として使い回す。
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

    /// 要求が失敗した接続(応答の見出しが届かない、通信の失敗)は捨て、送り直しは新しい接続で送る。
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
        // 読み取りのターン(timeline_answer)の期限 45 秒の中で、1 回張り直して送り直せる長さにする。
        XCTAssertLessThanOrEqual(ClaudeTurnRunner.Timeouts().responseStart, .seconds(15))
    }
}
#endif
