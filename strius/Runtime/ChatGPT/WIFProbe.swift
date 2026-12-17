#if DEBUG || STRUIS_INTERNAL
import Foundation
import Observation

/// 内部の疎通試験専用。学習画面・アカウント・台帳から入力を受け取らない。
nonisolated enum WIFProbe {
    struct Ticket: Decodable {
        let provider, account, jwt, model: String
    }
    struct Claims: Decodable {
        let aud, sub, iss: String
        let iat, exp: Int
    }
    struct Token: Decodable {
        let access_token: String
        let expires_in: Double
    }
    enum Failure: Error, Equatable {
        case invalid, expired, exchange(Int), lifetime, inference(Int), incomplete, usage
        var message: String {
            switch self {
            case .invalid: "検証用のQRコードを確認してください。"
            case .expired: "期限が切れました。新しいQRコードを発行してください。"
            case .exchange(let status): "認証に失敗しました（HTTP \(status)）。"
            case .lifetime: "トークンの有効期間を確認できないため、送信を止めました。"
            case .inference(let status): "認証できました。問題の送信に失敗しました（HTTP \(status)）。"
            case .incomplete: "認証できました。回答の完了を確認できませんでした。"
            case .usage: "回答を受け取りました。使用量を確認できませんでした。"
            }
        }
    }
    // 署名を検証するのは OpenAI。ここでは誤った QR や長期の認証情報を除外する。
    static func validate(_ raw: String, now: Int) throws -> (Ticket, Int) {
        guard raw.utf8.count < 2500,
              let t = try? JSONDecoder().decode(Ticket.self, from: Data(raw.utf8)),
              [t.provider, t.account, t.model].allSatisfy({ $0.range(of: #"^[a-zA-Z0-9_.-]{1,128}$"#, options: .regularExpression) != nil }),
              t.jwt.range(of: #"^[\w-]+\.[\w-]+\.[\w-]+$"#, options: .regularExpression) != nil
        else { throw Failure.invalid }
        var payload = String(t.jwt.split(separator: ".")[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while !payload.count.isMultiple(of: 4) { payload += "=" }
        guard let data = Data(base64Encoded: payload), let c = try? JSONDecoder().decode(Claims.self, from: data),
              c.iss == "https://wif-test.digiloglab.com", c.sub == "struis-testflight-probe",
              c.aud == "https://api.openai.com/v1", c.iat <= now + 5, c.iat >= now - 300,
              c.exp > c.iat, c.exp <= c.iat + 300 else { throw Failure.invalid }
        guard c.exp > now else { throw Failure.expired }
        return (t, c.exp)
    }
    nonisolated final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)
    static func exchange(_ raw: String, send: Send) async throws -> (Ticket, Token, Date, Int) {
        let start = Date()
        let (t, expiry) = try validate(raw, now: Int(start.timeIntervalSince1970))
        var auth = URLRequest(url: URL(string: "https://auth.openai.com/oauth/token")!)
        auth.httpMethod = "POST"
        auth.setValue("application/json", forHTTPHeaderField: "Content-Type")
        auth.httpBody = try JSONEncoder().encode([
            "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange",
            "subject_token_type": "urn:ietf:params:oauth:token-type:jwt",
            "subject_token": t.jwt, "identity_provider_id": t.provider, "service_account_id": t.account
        ])
        let (body, status) = try await send(auth)
        guard status == 200 else { throw Failure.exchange(status) }
        let elapsed = Int(Date().timeIntervalSince(start) * 1000)
        guard let token = try? JSONDecoder().decode(Token.self, from: body),
              !token.access_token.isEmpty, token.access_token.utf8.allSatisfy({ (33...126).contains($0) }),
              token.expires_in > 0, token.expires_in <= 300,
              start.timeIntervalSince1970 + token.expires_in <= Double(expiry) + 5 else { throw Failure.lifetime }
        guard Date().timeIntervalSince1970 < min(Double(expiry), start.timeIntervalSince1970 + token.expires_in) else { throw Failure.expired }
        try Task.checkCancellation()
        return (t, token, min(Date(timeIntervalSince1970: Double(expiry)), start.addingTimeInterval(token.expires_in)), elapsed)
    }

    static func run(_ raw: String, send: Send) async throws -> String {
        let (t, token, _, elapsed) = try await exchange(raw, send: send)
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token.access_token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": t.model, "store": false, "stream": true, "max_output_tokens": 128,
            "input": "2 + 3 = ? Reply with only the single digit."
        ])
        let (events, code) = try await send(request)
        guard code == 200 else { throw Failure.inference(code) }
        for line in String(decoding: events, as: UTF8.self).split(whereSeparator: { $0.isNewline }) where line.hasPrefix("data:") {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any],
                  event["type"] as? String == "response.completed",
                  let result = event["response"] as? [String: Any], result["status"] as? String == "completed",
                  let output = result["output"] as? [[String: Any]] else { continue }
            let answer = output.flatMap { $0["content"] as? [[String: Any]] ?? [] }
                .compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else { throw Failure.incomplete }
            guard let usage = result["usage"] as? [String: Any],
                  let input = usage["input_tokens"] as? Int, let out = usage["output_tokens"] as? Int,
                  input > 0, out > 0 else { throw Failure.usage }
            let detail = usage["input_tokens_details"] as? [String: Any]
            let read = (detail?["cached_tokens"] as? Int).map { String($0) } ?? "不明"
            let write = (detail?["cache_write_tokens"] as? Int).map { String($0) } ?? "不明"
            return """
            \(t.model)　\(answer == "5" ? "正解" : "期待値と異なります")
            認証 \(elapsed) ms・有効期間 \(Int(token.expires_in)) 秒
            入力 \(input)・出力 \(out) トークン
            キャッシュ読み取り \(read)・書き込み \(write)
            """
        }
        throw Failure.incomplete
    }

    static func live(_ raw: String) async throws -> String {
        try await run(raw, send: transport)
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }

    static let transport: Send = { request in
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalid }
        guard http.statusCode == 200 else { return (Data(), http.statusCode) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 512_000 else { throw Failure.incomplete }
            data.append(byte)
        }
        return (data, http.statusCode)
    }
}

/// 選択だけを端末に残し、学習用の権限は確認したセッションに限る。
@MainActor @Observable
final class WIFSession {
    static let shared = WIFSession()
    nonisolated static let model = "gpt-5-mini"
    private var credential: String?
    private(set) var expiry: Date?

    nonisolated static var eligible: Bool {
        let records = OnboardingRecords.shared
        guard let age = records.age else { return false }
        return age.band == .adult && !age.needsRecheck() && records.allowsAI
    }

    func connect(_ raw: String, send: WIFProbe.Send = WIFProbe.transport) async throws {
        let (ticket, _) = try WIFProbe.validate(raw, now: Int(Date().timeIntervalSince1970))
        guard ticket.model == Self.model else { throw WIFProbe.Failure.invalid }
        let (_, token, end, _) = try await WIFProbe.exchange(raw, send: send)
        try Task.checkCancellation()
        credential = token.access_token
        expiry = end
    }

    func token(at now: Date = Date()) -> String? {
        guard let expiry, expiry > now else { return nil }
        return credential
    }

    func invalidate(_ value: String) {
        guard value == credential else { return }
        credential = nil
        expiry = nil
    }
}

nonisolated enum WIFBilling {
    /// GPT-5 mini の標準料金で概算。書き込みは通常入力に含め、推論分も出力に含める。
    static func cost(model: String, usage: [String: Any]) -> Double? {
        guard [WIFSession.model, "gpt-5-mini-2025-08-07"].contains(model),
              let input = usage["input_tokens"] as? Int, input > 0,
              let output = usage["output_tokens"] as? Int, output >= 0 else { return nil }
        let details = usage["input_tokens_details"] as? [String: Any]
        let cached = details?["cached_tokens"] as? Int ?? 0
        let written = details?["cache_write_tokens"] as? Int ?? 0
        guard (0...input).contains(cached), (0...(input - cached)).contains(written) else { return nil }
        return (Double(input - cached) * 0.25 + Double(cached) * 0.025 + Double(output) * 2) / 1_000_000
    }
}
#endif
