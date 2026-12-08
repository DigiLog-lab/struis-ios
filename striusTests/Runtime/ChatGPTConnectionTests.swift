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

    // MARK: 温め

    /// 温めの要求に返す応答(テストごとに決める)。nil は通信の失敗。
    final class WarmStub: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var status: Int? = 401
        nonisolated(unsafe) static var requests: [URLRequest] = []
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.requests.append(request)
            guard let status = Self.status else {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/2", headerFields: [:])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private func stubbedConnection(_ clock: Clock) -> ChatGPTConnection {
        ChatGPTConnection(now: { clock.now }, make: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [WarmStub.self]
            return URLSession(configuration: configuration)
        })
    }

    /// 温めは認証を付けない HEAD を送る(ChatGPT のプランの枠を使わない)。401 でも接続が生きている印として数える。
    func testPingSendsAnUnauthenticatedHeadAndKeepsTheConnection() async {
        WarmStub.status = 401
        WarmStub.requests = []
        let clock = Clock()
        let connection = stubbedConnection(clock)
        clock.now += 25
        let alive = await connection.ping()
        XCTAssertTrue(alive)
        let request = WarmStub.requests.first
        XCTAssertEqual(request?.httpMethod, "HEAD")
        XCTAssertEqual(request?.url?.absoluteString, "https://api.openai.com/v1/models")
        XCTAssertNil(request?.value(forHTTPHeaderField: "Authorization"))
        // 温めた直後に答案を送っても、張り直さない(送る時に握手の時間を足さない)。
        clock.now += ChatGPTConnection.warmInterval
        XCTAssertFalse(connection.session().fresh)
        XCTAssertEqual(connection.generation, 1)
    }

    func testFailedPingReportsADeadConnection() async {
        WarmStub.status = nil
        defer { WarmStub.status = 401 }
        let connection = stubbedConnection(Clock())
        let alive = await connection.ping()
        XCTAssertFalse(alive)
    }

    func testResponseStartIsShorterThanTheAnswerTurnLimit() {
        // 読み取りのターン(timeline_answer)の期限 45 秒の中で、1 回張り直して送り直せる長さにする。
        XCTAssertLessThanOrEqual(ClaudeTurnRunner.Timeouts().responseStart, .seconds(15))
    }
}
#endif
