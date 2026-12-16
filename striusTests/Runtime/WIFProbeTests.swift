#if DEBUG || STRUIS_INTERNAL
import XCTest
@testable import strius

final class WIFProbeTests: XCTestCase {
    private func ticket(_ lifetime: Int = 300) -> String {
        let now = Int(Date().timeIntervalSince1970)
        let payload = Data("""
        {"iss":"https://wif-test.digiloglab.com","aud":"https://api.openai.com/v1","sub":"struis-testflight-probe","iat":\(now),"exp":\(now+lifetime)}
        """.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        return """
        {"provider":"idp-test","account":"svc-test","model":"test","jwt":"header.\(payload).signature","url":"https://example.invalid","input":"private"}
        """
    }

    func testDirectExchangeAndCompletion() async throws {
        let result = try await WIFProbe.run(ticket()) { request in
            let body = try XCTUnwrap(request.httpBody)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertNil(json["url"])
            if request.url?.absoluteString == "https://auth.openai.com/oauth/token" {
                XCTAssertNil(json["input"])
                XCTAssertNotNil(json["subject_token"])
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                return (Data(#"{"access_token":"fake","expires_in":200}"#.utf8), 200)
            }
            XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fake")
            XCTAssertNil(json["subject_token"])
            XCTAssertEqual(json["store"] as? Bool, false)
            XCTAssertEqual(json["stream"] as? Bool, true)
            XCTAssertEqual(json["input"] as? String, "2 + 3 = ? Reply with only the single digit.")
            return (Data(#"data: {"type":"response.completed","response":{"status":"completed","output":[{"content":[{"text":"5"}]}],"usage":{"input_tokens":21,"output_tokens":3,"input_tokens_details":{"cached_tokens":2,"cache_write_tokens":4}}}}"#.utf8), 200)
        }
        XCTAssertTrue(result.contains("正解"))
        XCTAssertTrue(result.contains("書き込み 4"))
        XCTAssertFalse(result.contains("fake"))
    }

    func testRejectInvalidTicketBeforeSending() async {
        for raw in ["{}", ticket(301), ticket(-1)] {
            do {
                _ = try await WIFProbe.run(raw) { _ in XCTFail(); return (Data(), 200) }
                XCTFail()
            } catch { XCTAssertEqual(error as? WIFProbe.Failure, .invalid) }
        }
    }

    func testNoInferenceAfterFailedExchange() async {
        let cases: [(Int, WIFProbe.Failure)] = [(302, .exchange(302)), (401, .exchange(401)), (200, .lifetime)]
        for (status, failure) in cases {
            do {
                _ = try await WIFProbe.run(ticket()) { request in
                    XCTAssertEqual(request.url?.host, "auth.openai.com")
                    return (Data(#"{"access_token":"fake","expires_in":3600}"#.utf8), status)
                }
                XCTFail()
            } catch { XCTAssertEqual(error as? WIFProbe.Failure, failure) }
        }
    }

    func testIncompleteAndMissingUsage() async {
        let cases: [(Int, String, WIFProbe.Failure)] = [
            (429, "", .inference(429)), (307, "", .inference(307)), (200, "data: [DONE]", .incomplete),
            (200, #"data: {"type":"response.completed","response":{"status":"completed","output":[{"content":[{"text":"5"}]}]}}"#, .usage)
        ]
        for (status, body, failure) in cases {
            do {
                _ = try await WIFProbe.run(ticket()) { request in
                    if request.url?.host == "auth.openai.com" {
                        return (Data(#"{"access_token":"fake","expires_in":200}"#.utf8), 200)
                    }
                    return (Data(body.utf8), status)
                }
                XCTFail()
            } catch { XCTAssertEqual(error as? WIFProbe.Failure, failure) }
        }
    }
}
#endif
