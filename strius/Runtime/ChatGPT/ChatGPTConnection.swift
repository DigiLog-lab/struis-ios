#if DEBUG || STRUIS_INTERNAL
import Foundation

/// ChatGPT(api.openai.com)へ送る時の接続(URLSession 1 つ)。しばらく使っていない接続は使い回さず、新しく張り直す。
///
/// なぜ(2026-12-08、iPad・VPN 有り・回線 170 Mbps): 手書きの答案を書いている 1〜2 分の間に、前の採点で開いた接続が
/// 途中の経路で黙って切られていた。URLSession はそれを知らずに次の要求を同じ接続に載せるので、要求は届かず、
/// 読み取りのターンが 45 秒の期限で止められ、続く採点の最初の要求も OS が接続を死んだと判断する 20 秒後まで返らなかった
/// (台帳の 11 件の答案のうち 4 件。送り直しは新しい接続で 3〜4 秒で返った)。
/// そこで、`idleLimit` 秒より長く使っていない時と、要求が失敗した時は、古い接続を捨てて新しい URLSession を使う。
/// 張り直しの費用は TLS の握手 1 回(数百ミリ秒)。
nonisolated final class ChatGPTConnection: @unchecked Sendable {
    static let shared: ChatGPTConnection = ChatGPTConnection()

    /// これより長く使っていない接続は張り直す(秒)。家庭の回線や VPN が UDP・TCP の対応を忘れる早い方(約 30 秒)に合わせる。
    static let idleLimit: TimeInterval = 30

    private let lock: NSLock = NSLock()
    private let now: @Sendable () -> TimeInterval
    private let make: @Sendable () -> URLSession
    private var current: URLSession?
    private var lastUsed: TimeInterval = 0
    /// 張り直した回数(テストと記録用)。
    private(set) var generation: Int = 0

    init(now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 },
         make: @escaping @Sendable () -> URLSession = ChatGPTConnection.makeSession) {
        self.now = now
        self.make = make
    }

    /// 送る時に使う URLSession。`fresh` は今回張り直したか(要求の記録に残す)。
    func session() -> (session: URLSession, fresh: Bool) {
        lock.withLock {
            let time = now()
            if let current, time - lastUsed <= Self.idleLimit {
                lastUsed = time
                return (current, false)
            }
            // 古い接続は、まだ流れている要求(並んで走る別のターン)を終わらせてから閉じる。
            current?.finishTasksAndInvalidate()
            let session = make()
            current = session
            lastUsed = time
            generation += 1
            return (session, true)
        }
    }

    /// 応答のバイトが届いた: 接続はまだ生きている。
    func touch() {
        lock.withLock { lastUsed = now() }
    }

    /// 要求が失敗した: 次の要求は新しい接続で送る。
    func discard() {
        lock.withLock {
            current?.finishTasksAndInvalidate()
            current = nil
        }
    }

    // MARK: 温めておく

    /// 温めの間隔(秒)。`idleLimit` より短くして、経路に接続を忘れさせず、送る時に張り直しの費用も出さない。
    static let warmInterval: TimeInterval = 20
    /// 温めの要求がこれより遅ければ、その接続は死んでいるとみなして張り直す(秒)。
    static let warmTimeout: TimeInterval = 5

    /// 答案を書いている間(タイムラインが画面に出ている間)、`warmInterval` 秒ごとに api.openai.com へ軽い要求を送り、
    /// 接続を生かしておく。送るのは認証を付けない `HEAD /v1/models`(401 が返る。ChatGPT のプランの枠も料金も使わない)。
    /// 返らない・失敗した時は接続を捨てて、すぐ新しい接続で温め直す。呼んだ Task が止められるまで続く。
    /// `isActive`: 送ってよいか(アプリが前にあって ChatGPT に送る設定の時だけ true)。
    func keepWarm(isActive: @escaping @Sendable () async -> Bool) async {
        while !Task.isCancelled {
            if await isActive() {
                let alive = await ping()
                if !alive, !Task.isCancelled {
                    discard()
                    _ = await ping()
                }
            }
            try? await Task.sleep(for: .seconds(Self.warmInterval))
        }
    }

    /// 温めの要求を 1 回送る。応答の見出しが `warmTimeout` 秒以内に返れば true。
    @discardableResult
    func ping() async -> Bool {
        let (session, _) = session()
        var request = URLRequest(url: ChatGPTConfig.apiBaseURL.appendingPathComponent("models"))
        request.httpMethod = "HEAD"
        request.timeoutInterval = Self.warmTimeout
        do {
            let (_, response) = try await session.data(for: request)
            guard response is HTTPURLResponse else { return false }
            touch()
            return true
        } catch {
            return false
        }
    }

    /// Claude の経路(`ClaudeUpstream`)と同じ設定。止まったストリームはランナーの見張りで切る。
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 600
        configuration.timeoutIntervalForResource = 3_600
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }
}
#endif
