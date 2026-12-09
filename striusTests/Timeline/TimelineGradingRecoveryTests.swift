import GRDB
import XCTest
@testable import strius

/// 採点中に抜け出せること、再起動で採点画面に戻ること、1段目が時間切れでも2段目の正解で区切りの結果が出ること。
final class TimelineGradingRecoveryTests: XCTestCase {
    typealias F = TimelineFixture

    private func gradingLedger(capturePath: String = "timeline-ink-a.jpg") async throws -> (Ledger, String) {
        let ledger = try Ledger.inMemory()
        let id: String = try await ledger.commit { db in
            var timeline = try TimelineMachine(loading: db)
            timeline.put("test", F.skill("s1"))
            var card = F.card("c1", status: "shown", skills: ["s1"])
            card.answerKey = "-5"
            card.answerExpr = "-5"
            timeline.put("test", card)
            let id = timeline.recordCapture(cardID: "c1", capturePath: capturePath, seconds: 8, assisted: false)
            return (timeline.events, id)
        }
        return (ledger, id)
    }

    private func queueTurn(_ ledger: Ledger, attemptID: String) async throws {
        try await ledger.append([.upsert("turn.queued", TurnRecord(
            id: "t-grading", kind: TurnPlan.Kind.timelineGrading.rawValue, targetId: attemptID, threadId: nil, status: "queued", round: 1,
            plan: .emptyObject, outcome: nil, codexThreadId: nil, codexTurnId: nil, executions: .emptyArray, error: nil,
            createdAt: LedgerClock.now(), startedAt: nil, completedAt: nil
        ))])
    }

    /// 採点の途中で閉じても、その答案の採点画面に戻る。結果が届けば結果の画面へ進む。
    @MainActor
    func testRelaunchRestoresTheGradingScreenAndAResultContinues() async throws {
        let (ledger, id) = try await gradingLedger()
        try await queueTurn(ledger, attemptID: id)
        let turns = TurnCoordinator(ledger: ledger, assets: AssetCache(), runner: ImmediateRunner())
        let store = TimelineStore(ledger: ledger, turns: turns)
        await store.start()
        XCTAssertEqual(store.phase, .grading(id))
        XCTAssertEqual(store.current?.id, "c1")
        try await ledger.commit { db in
            var timeline = try TimelineMachine(loading: db)
            _ = timeline.applyGrading(attemptID: id, grading: TimelineMachine.Grading(grade: "correct", learnerAnswer: "-5"))
            return (timeline.events, ())
        }
        await store.reload()
        XCTAssertEqual(store.phase, .result)
        XCTAssertEqual(store.lastAttempt?.verdict, "correct")
    }

    /// 採点のターンが終わったのに答案が「採点中」のままなら、失敗にして解く画面へ戻す。
    @MainActor
    func testAnAbandonedGradingAttemptReturnsToSolving() async throws {
        let (ledger, id) = try await gradingLedger()
        let turns = TurnCoordinator(ledger: ledger, assets: AssetCache(), runner: ImmediateRunner())
        let store = TimelineStore(ledger: ledger, turns: turns)
        await store.start()
        XCTAssertEqual(store.phase, .solving)
        let stored = try await ledger.read { db in try TimelineAttemptRecord.fetchOne(db, key: id) }
        XCTAssertEqual(stored?.verdict, "failed")
        XCTAssertEqual(store.actionError, TimelineTurns.inkGradingFailure)
        XCTAssertFalse(store.actionError?.contains("撮ってください") ?? true)
    }

    /// 「止める」で採点を切り、解く画面へ戻って送り直せる。
    @MainActor
    func testStopGradingReturnsToSolving() async throws {
        let (ledger, id) = try await gradingLedger()
        try await queueTurn(ledger, attemptID: id)
        let turns = TurnCoordinator(ledger: ledger, assets: AssetCache(), runner: ImmediateRunner())
        let store = TimelineStore(ledger: ledger, turns: turns)
        await store.start()
        XCTAssertEqual(store.phase, .grading(id))
        await store.stopGrading()
        XCTAssertEqual(store.phase, .solving)
        XCTAssertEqual(store.actionError, TimelineTurns.stoppedGrading)
        let stored = try await ledger.read { db in try TimelineAttemptRecord.fetchOne(db, key: id) }
        XCTAssertEqual(stored?.verdict, "failed")
        XCTAssertEqual(stored?.feedback, TimelineTurns.stoppedGrading)
    }

    /// 1段目が時間切れで、2段目が正解にした。スキルが2つでも ○ が付き、区切りの結果の材料が出る。
    @MainActor
    func testATimedOutReadStillReachesTheGoalWhenTheGradeIsCorrect() async throws {
        XCTAssertFalse(TimelinePlanMode.isOn, "この確かめは、計画モードがオフの時の ○ の付け方")
        let ledger = try Ledger.inMemory()
        let id: String = try await ledger.commit { db in
            var timeline = try TimelineMachine(loading: db)
            timeline.put("test", F.skill("s1", status: "practicing"))
            timeline.put("test", F.skill("s2", status: "practicing"))
            let start = Date()
            for index in 0..<4 {
                let at = LedgerClock.iso(start.addingTimeInterval(Double(index) - 30))
                var past = F.card("p\(index)", status: "answered", skills: ["s1", "s2"], createdAt: at)
                past.answerKey = "-5"
                past.answerExpr = "-5"
                timeline.put("test", past)
                var attempt = F.attempt("a\(index)", card: past.id, verdict: "correct", createdAt: at)
                attempt.skillMarks = ["s1": "correct", "s2": "correct"]
                attempt.gradedAt = at
                timeline.put("test", attempt)
            }
            var card = F.card("c1", status: "shown", skills: ["s1", "s2"])
            card.answerKey = "-5"
            card.answerExpr = "-5"
            timeline.put("test", card)
            let id = timeline.recordCapture(cardID: "c1", capturePath: "timeline-ink-a.jpg", seconds: 20, assisted: false)
            return (timeline.events, id)
        }
        let failed = TurnOutcome(planID: "p", round: 1, status: .failed, codexThreadID: nil, codexTurnID: nil, finalText: "",
                                 executions: [], rateLimits: nil, files: [], error: "time limit 45s", elapsedMs: 45_000)
        let read = try await ledger.commit { db in
            let applied = try TimelineTurns.apply(kind: .timelineAnswer, targetID: id, outcome: failed, model: "m", db: db)
            return (applied.events, applied.followUp)
        }
        XCTAssertEqual(read.grading, id)
        let grade = #"{"readable":true,"grade":"correct","learner_answer":"-5","comment":"できた"}"#
        let graded = TurnOutcome(planID: "p2", round: 1, status: .completed, codexThreadID: nil, codexTurnID: nil, finalText: grade,
                                 executions: [], rateLimits: nil, files: [], error: nil, elapsedMs: 1_000)
        _ = try await ledger.commit { db in
            let applied = try TimelineTurns.apply(kind: .timelineGrading, targetID: id, outcome: graded, model: "m", db: db)
            return (applied.events, applied.followUp)
        }
        let machine = try await ledger.read { db in try TimelineMachine(loading: db) }
        let row = try XCTUnwrap(machine.attempts[id])
        XCTAssertEqual(row.verdict, "correct")
        XCTAssertEqual(row.skillMarks, ["s1": "correct", "s2": "correct"])
        XCTAssertEqual(row.skillsPending, false)
        let card = try XCTUnwrap(machine.cards["c1"])
        let goal = machine.goalReached(by: id, card: card)
        XCTAssertNotNil(goal, "スキルが2つでも、1段目が時間切れの正解は区切りの結果を出す")
    }

    /// iCloud で届いた別の端末の「採点中」は、こちらで失敗にしない。この端末の答案だけ採点画面に戻す。
    @MainActor
    func testRelaunchDoesNotFailAnotherDevicesGrading() async throws {
        let remote = try Ledger.inMemory()
        let remoteID: String = try await remote.commit { db in
            var timeline = try TimelineMachine(loading: db)
            timeline.put("test", F.card("c-remote", status: "shown"))
            let id = timeline.recordCapture(cardID: "c-remote", capturePath: "timeline-ink-remote.jpg", seconds: 4, assisted: false)
            return (timeline.events, id)
        }
        let local = try Ledger.inMemory()
        let copied = try await remote.events().compactMap(SyncEventRecord.init)
        _ = try await local.ingest(copied, build: "test")
        let localID: String = try await local.commit { db in
            var timeline = try TimelineMachine(loading: db)
            timeline.put("test", F.card("c-local", status: "shown"))
            let id = timeline.recordCapture(cardID: "c-local", capturePath: "timeline-ink-local.jpg", seconds: 4, assisted: false)
            return (timeline.events, id)
        }
        try await queueTurn(local, attemptID: localID)
        let turns = TurnCoordinator(ledger: local, assets: AssetCache(), runner: ImmediateRunner())
        let store = TimelineStore(ledger: local, turns: turns)
        await store.start()
        XCTAssertEqual(store.phase, .grading(localID))
        let remoteVerdict = try await local.read { db in try TimelineAttemptRecord.fetchOne(db, key: remoteID)?.verdict }
        XCTAssertEqual(remoteVerdict, "grading", "別の端末の採点を、こちらで失敗にしない")
    }

    /// 答案を先に失敗にしても、続くスレッドの予約は外れる(10分待たない)。
    @MainActor
    func testStoppingGradingReleasesTheSessionReservation() async throws {
        UserDefaults.standard.set(true, forKey: TimelinePlanMode.defaultsKey)
        TimelinePlanMode.reset()
        defer {
            UserDefaults.standard.removeObject(forKey: TimelinePlanMode.defaultsKey)
            TimelinePlanMode.reset()
        }
        XCTAssertTrue(TimelinePlanMode.isOn)
        let (ledger, id) = try await gradingLedger()
        TimelinePlanMode.remember(turnID: "turn-1", planID: "plan-a")
        XCTAssertTrue(TimelinePlanMode.reserve(turnID: "turn-1"))
        try await ledger.commit { db in
            var timeline = try TimelineMachine(loading: db)
            timeline.failGrading(attemptID: id, feedback: TimelineTurns.stoppedGrading)
            return (timeline.events, ())
        }
        let outcome = TurnOutcome(planID: "turn-1", round: 1, status: .interrupted, codexThreadID: "thread-1", codexTurnID: nil, finalText: "",
                                 executions: [], rateLimits: nil, files: [], error: nil, elapsedMs: 1)
        _ = try await ledger.commit { db in
            let applied = try TimelineTurns.apply(kind: .timelineGrading, targetID: id, outcome: outcome, model: "m", db: db)
            return (applied.events, ())
        }
        XCTAssertTrue(TimelinePlanMode.reserve(turnID: "turn-2"), "止めた採点の予約が残っている")
        let verdict = try await ledger.read { db in try TimelineAttemptRecord.fetchOne(db, key: id)?.verdict }
        XCTAssertEqual(verdict, "failed")
    }
}

/// すぐ失敗を返すターン。採点の復旧は、ターンを走らせずに台帳の行で確かめる。
private final class ImmediateRunner: TurnRunning, @unchecked Sendable {
    func run(_ plan: TurnPlan, progress: @escaping @Sendable (TurnProgressEvent) -> Void) async throws -> TurnOutcome {
        TurnOutcome(planID: plan.id, round: plan.round, status: .failed, codexThreadID: nil, codexTurnID: nil, finalText: "",
                    executions: [], rateLimits: nil, files: [], error: "not used", elapsedMs: 0)
    }

    func interrupt(planID: String) async {}
}
