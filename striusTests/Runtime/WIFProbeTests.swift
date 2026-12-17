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

    func testPreferenceSurvivesRelaunchAndIsScopedToTimeline() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        typealias Provider = ChatGPTPreferences.Provider
        XCTAssertEqual(Provider.read(defaults), .claude)
        defaults.set("chatgpt", forKey: ChatGPTPreferences.providerKey)
        XCTAssertEqual(Provider.read(defaults), .chatgpt)
        for choice in [Provider.wif, .claude, .chatgpt, .wif] {
            choice.save(defaults)
            let restored = Provider.read(try XCTUnwrap(UserDefaults(suiteName: suite)))
            XCTAssertEqual(restored, choice)
            for kind in [TurnPlan.Kind.timelineBatch, .timelineGrading, .timelinePageRead, .timelineAnswer] {
                XCTAssertEqual(restored.usesWIF(kind), choice == .wif)
            }
            for kind in [TurnPlan.Kind.chat, .workbookUnit, .onboardingGrading, .timelineGraph, .timelineReview] {
                XCTAssertFalse(restored.usesWIF(kind))
            }
        }
    }

    @MainActor
    func testWIFSessionExpiresAndDoesNotUseTheChatGPTAccount() async throws {
        let session = WIFSession()
        XCTAssertNil(session.token())
        let raw = ticket().replacingOccurrences(of: #""model":"test""#, with: #""model":"gpt-5-mini""#)
        try await session.connect(raw) { request in
            XCTAssertEqual(request.url?.host, "auth.openai.com")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (Data(#"{"access_token":"fake","expires_in":180}"#.utf8), 200)
        }
        let end = try XCTUnwrap(session.expiry)
        XCTAssertEqual(session.token(at: end.addingTimeInterval(-1)), "fake")
        XCTAssertNil(session.token(at: end))
        session.invalidate("different")
        XCTAssertEqual(session.token(), "fake")
        session.invalidate("fake")
        XCTAssertNil(session.token())
    }

    func testWIFBillingCountsCacheWritesAndReasoningOnce() throws {
        let usage: [String: Any] = ["input_tokens": 1000, "output_tokens": 100,
            "input_tokens_details": ["cached_tokens": 200, "cache_write_tokens": 300],
            "output_tokens_details": ["reasoning_tokens": 50]]
        let usd = try XCTUnwrap(WIFBilling.cost(model: "gpt-5-mini-2025-08-07", usage: usage))
        XCTAssertEqual(usd, 0.000405, accuracy: 1e-10)
        XCTAssertNil(WIFBilling.cost(model: "unknown", usage: usage))
        XCTAssertNil(WIFBilling.cost(model: "gpt-5-mini", usage: [:]))
        XCTAssertGreaterThan(UsageRules.charge(record: ["cost_status": "usage_unavailable"], requestBytes: 1024), 0)
    }

    private struct Gate: UsageGate {
        let recorder: RequestRecorder
        let denial: UsageDenial?
        func denial(for request: UsageRequest) -> UsageDenial? { denial }
        func record(_ attempt: [String: Any], requestBytes: Int) { _ = recorder.add(attempt) }
    }

    func testWIFRunner() async throws {
        let paid = RequestRecorder()
        let requests = RequestRecorder()
        StubAnthropic.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fake")
            let data = StubAnthropic.body(of: request)
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            _ = requests.add(body)
            return (200, """
            data: {"type":"response.created","response":{"id":"resp_test","model":"gpt-5-mini"}}

            data: {"type":"response.output_text.delta","delta":"5","output_index":0,"content_index":0}

            data: {"type":"response.completed","response":{"status":"completed","usage":{"input_tokens":1000,"output_tokens":100}}}

            """)
        }
        defer { StubAnthropic.handler = nil }
        let assets = AssetCache()
        for mode in ["blocked", "expired", "authorized"] {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubAnthropic.self]
            let gate = Gate(recorder: paid, denial: mode == "blocked" ? .limitReached : nil)
            var upstream = ClaudeUpstream(baseURL: URL(string: "https://stub.invalid")!, apiKey: { "unused" },
                                          session: URLSession(configuration: configuration), gate: gate)
            upstream.provider = { .wif }
            upstream.wifEligible = { true }
            upstream.wifToken = { mode == "expired" ? nil : "fake" }
            upstream.wifSession = { URLSession(configuration: configuration) }
            let runner = ClaudeTurnRunner(assets: assets, conversations: try ClaudeConversationStore.temporary(),
                                          upstream: upstream, contextStore: ThreadContextStore(url: nil), prepareCommands: {})
            let plan = TurnPlan(
                id: LedgerID.make(), kind: .timelineAnswer, round: 1,
                thread: TurnPlan.ThreadSpec(codexThreadID: nil, mode: .start, cwd: "/", model: "claude-sonnet-5-5", effort: "medium", ephemeral: true,
                                            baseInstructions: try await assets.ref("prompt:base"), developerInstructions: nil,
                                            developerText: "Reply with one digit.", injectDeveloperOnResume: false, config: .object([:]), lastTurnID: nil),
                turn: TurnPlan.TurnSpec(text: "2+3", images: [], outputSchema: nil, sandboxPolicy: "dangerFullAccess"),
                workspace: TurnPlan.WorkspaceSpec(files: [], dirs: []), delegation: nil, collect: [], limits: .structured
            )
            defer { WorkspaceStager.cleanup(plan: plan) }
            let outcome = try await runner.run(plan) { _ in }
            if mode != "authorized" {
                XCTAssertEqual(outcome.status, .failed)
                XCTAssertTrue(requests.bodies.isEmpty)
                XCTAssertTrue(paid.bodies.isEmpty)
                continue
            }
            XCTAssertEqual(outcome.status, .completed, outcome.errorDetail ?? "")
            XCTAssertEqual(outcome.finalText, "5")
            XCTAssertEqual(outcome.executions.last?["billing_source"]?.stringValue, "openai_wif")
            XCTAssertEqual(requests.bodies.count, 1)
            XCTAssertEqual(requests.bodies.first?["store"] as? Bool, false)
            XCTAssertEqual(requests.bodies.first?["model"] as? String, "gpt-5-mini")
            XCTAssertEqual(paid.bodies.count, 1)
            let cost = try XCTUnwrap(paid.bodies.first?["estimated_cost_usd"] as? Double)
            XCTAssertEqual(cost, 0.00045, accuracy: 1e-10)
        }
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
