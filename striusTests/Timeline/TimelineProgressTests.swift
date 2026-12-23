import UIKit
import XCTest
@testable import strius

/// Issue #154: 先へ進む判定(直近5問中4問)・小単元のゴール・不意打ちによる定着・詰まった時・スキルごとの段の上限を、
/// 答案の並びを再生して確かめる(写真・書き起こし・問題文は持たない)。
final class TimelineProgressTests: XCTestCase {
    typealias F = TimelineFixture

    func testReviewUsesOnlyTheRequestedPrerequisite() {
        let a = TimelineSkillDrop(id: "a", name: "A", state: .waiting, isFocus: false, layer: 0, row: 0)
        let b = TimelineSkillDrop(id: "b", name: "B", state: .closed, isFocus: false, layer: 0, row: 1)
        var graph = TimelineSkillDropGraph(drops: [a, b], links: [.init(from: "a", to: "c"), .init(from: "b", to: "c")], caption: nil)
        XCTAssertEqual(graph.reviewTarget(after: "c", next: "b"), b)
        XCTAssertEqual(TimelineSkillFill.level(b.state), 0)
        XCTAssertNil(graph.reviewTarget(after: "c", next: nil))
        XCTAssertNil(graph.reviewTarget(after: "c", next: "x"))
        graph.links = []
        XCTAssertNil(graph.reviewTarget(after: "c", next: "a"))
    }

    private func answer(_ machine: inout TimelineMachine, _ id: String, skill: String, correct: Bool, at: String, level: Int = 2,
                        grade: String? = nil, typeName: String = "型") {
        var card = F.card("c-\(id)", level: level, status: "answered", skills: [skill], createdAt: at)
        card.typeName = typeName
        machine.put("test", card)
        var attempt = F.attempt(id, card: card.id, verdict: correct ? "correct" : "wrong", createdAt: at)
        attempt.grade = grade
        attempt.skillMarks = [skill: correct ? "correct" : "wrong"]
        machine.put("test", attempt)
    }

    private func edge(_ id: String, from skill: String, requires: String) -> TimelineSkillEdgeRecord {
        TimelineSkillEdgeRecord(id: id, skillId: skill, requiresSkillId: requires, relation: "prerequisite", source: "initial", note: "", createdAt: F.now)
    }

    private func setUpSubunit(_ machine: inout TimelineMachine) {
        for id in ["law", "sci", "vector"] { machine.put("test", F.skill(id)) }
        var goal = F.skill("goal.sub")
        goal.unitId = "sub"
        goal.kind = "combination"
        machine.put("test", goal)
        machine.put("test", edge("e1", from: "goal.sub", requires: "law"))
        machine.put("test", edge("e2", from: "goal.sub", requires: "vector"))
    }

    private func time(_ day: String, _ minute: Int) -> String {
        String(format: "%@T%02d:%02d:00.000000Z", day, 10 + minute / 60, minute % 60)
    }

    /// 1 日の記録を再生する: 直近5問中4問で先へ進み、その時点でゴールを出せる。ほかのスキルを 10 枚解いたら 1 回目の不意打ち。
    /// 同じ日の ○ では定着せず、翌日の 3 枚目以降の不意打ちの ○ で定着する。
    func testReplayedDayClearsOpensTheGoalAndMastersByASurpriseOnTheNextDay() throws {
        var machine = F.machine(now: "2026-11-15T13:00:00.000000Z")
        setUpSubunit(&machine)
        for (index, correct) in [false, true, true, false, true, true].enumerated() {
            answer(&machine, "l\(index)", skill: "law", correct: correct, at: time("2026-11-15", index))
        }
        XCTAssertTrue(machine.clearedSkills.contains("law"))
        XCTAssertEqual(machine.clearedPoint("law")?.attemptID, "l5")
        let goal = try XCTUnwrap(machine.goalStates(subunitIDs: ["sub"]).first)
        XCTAssertTrue(goal.ready)
        XCTAssertFalse(goal.cleared)
        XCTAssertFalse(machine.surpriseDueSkills.contains("law"))

        for index in 0..<10 { answer(&machine, "s\(index)", skill: "sci", correct: index % 3 != 0, at: time("2026-11-15", 30 + index)) }
        XCTAssertEqual(machine.surpriseDueSkills, ["law"])

        // 束の受け取り: ゴールと不意打ちのカードが無い・スキルの段の上限を超えた → 1 回だけ作り直し。2 回目は受け取る。
        let request: LedgerJSON = .object(["goal_ready": .array([.string("goal.sub")]), "surprise_due": .array([.string("law")]),
                                           "skill_level_caps": .object(["sci": .number(1)])])
        let batchID = machine.insertBatchRequest(purpose: "cards", request: request, accuracy: nil, levelCap: nil)
        let lawCard = F.draftJSON(level: 2, skills: ["law"])
        let sciTooHard = F.draftJSON(level: 2, skills: ["sci"])
        XCTAssertEqual(machine.applyBatch(id: batchID, batch: try F.batch(cards: [lawCard, sciTooHard])), .retry)
        let rejected = machine.batches[batchID]?.rejected ?? []
        XCTAssertTrue(rejected.contains { $0.contains("goal.sub") })
        XCTAssertTrue(rejected.contains { $0.contains("cap 1 for sci") })
        XCTAssertEqual(machine.applyBatch(id: batchID, batch: try F.batch(cards: [lawCard])), .applied(cards: 1))
        let surpriseCard = try XCTUnwrap(machine.queue.first { machine.surpriseSkill(of: $0) == "law" })
        XCTAssertFalse(machine.surpriseDueSkills.contains("law"))

        // 同じ日の不意打ちは ○ でも定着にしない。
        try answerSurprise(&machine, card: surpriseCard, id: "u1", correct: true, at: "2026-11-15T13:05:00.000000Z")
        XCTAssertEqual(machine.skills["law"]?.status, "practicing")
        XCTAssertFalse(machine.surpriseDueSkills.contains("law"))

        // 翌日: その日の数える答案が 2 枚たまってから 2 回目。○ で定着、次は 3 日後。
        machine.now = { "2026-11-16T06:00:00.000000Z" }
        answer(&machine, "d0", skill: "sci", correct: true, at: time("2026-11-16", 0))
        XCTAssertFalse(machine.surpriseDueSkills.contains("law"))
        answer(&machine, "d1", skill: "sci", correct: true, at: time("2026-11-16", 1))
        // sci も前の日に先へ進んでよいになっていた(5問目〜9問目で4問 ○)ので、同じく 2 回目の時期。
        XCTAssertEqual(machine.surpriseDueSkills, ["law", "sci"])
        var second = F.card("next-day", level: 2, skills: ["law"], payload: ["surprise": .string("law")])
        second.createdAt = time("2026-11-16", 2)
        machine.put("test", second)
        try answerSurprise(&machine, card: second, id: "u2", correct: true, at: "2026-11-16T10:05:00.000000Z")
        XCTAssertEqual(machine.skills["law"]?.status, "mastered")
        XCTAssertEqual(machine.skills["law"]?.nextReviewAt, "2026-11-19")
    }

    private func answerSurprise(_ machine: inout TimelineMachine, card: TimelineCardRecord, id: String, correct: Bool, at: String) throws {
        var answered = card
        answered.status = "answered"
        answered.updatedAt = at
        machine.put("test", answered)
        var attempt = F.attempt(id, card: card.id, verdict: correct ? "correct" : "wrong", createdAt: at)
        attempt.skillMarks = ["law": correct ? "correct" : "wrong"]
        machine.put("test", attempt)
        machine.applySkill(id: "law", card: answered, correct: correct, assisted: false, withinTime: true, firstTry: true, attemptID: id)
    }

    /// 答案が 5 問に足りない直接の前提があると、ゴールは出せず、その前提を先に出させる。
    func testShortPrerequisiteIsAskedForInsteadOfBlockingForever() {
        var machine = F.machine(now: "2026-11-15T13:00:00.000000Z")
        setUpSubunit(&machine)
        for index in 0..<5 { answer(&machine, "l\(index)", skill: "law", correct: true, at: time("2026-11-15", index)) }
        answer(&machine, "v0", skill: "vector", correct: true, at: time("2026-11-15", 10))
        let goal = machine.goalStates(subunitIDs: ["sub"]).first
        XCTAssertEqual(goal?.ready, false)
        XCTAssertEqual(goal?.needsEvidence, ["vector"])
    }

    /// 同じスキルで今日 3 回 ×(途中に誤りは除く)なら、止めずに × になった形と一緒に渡す。段の上限はスキルごと。
    func testStuckSkillsAndPerSkillLevelCaps() {
        var machine = F.machine(now: "2026-11-16T09:00:00.000000Z")
        setUpSubunit(&machine)
        answer(&machine, "a", skill: "sci", correct: false, at: time("2026-11-16", 0), level: 2, typeName: "書き直し")
        answer(&machine, "b", skill: "sci", correct: false, at: time("2026-11-16", 1), level: 2, grade: "partial", typeName: "書き直し")
        answer(&machine, "c", skill: "sci", correct: false, at: time("2026-11-16", 2), level: 2, typeName: "割り算")
        XCTAssertTrue(machine.stuckSkills.isEmpty)
        answer(&machine, "d", skill: "sci", correct: false, at: time("2026-11-16", 3), level: 2, typeName: "割り算")
        XCTAssertEqual(machine.stuckSkills.map(\.skill), ["sci"])
        XCTAssertEqual(machine.stuckSkills.first?.typeNames, ["書き直し", "割り算"])
        for index in 0..<3 { answer(&machine, "l\(index)", skill: "law", correct: true, at: time("2026-11-16", 10 + index), level: 3) }
        XCTAssertEqual(machine.skillLevelCaps["sci"], 1)
        XCTAssertNil(machine.skillLevelCaps["law"])
    }

    /// 判定を直して計算し直しても、前の版で定着した点(不意打ちの答案が無い)は定着のまま残す。
    func testRecomputeKeepsLegacyMastery() {
        var machine = F.machine(now: "2026-11-16T09:00:00.000000Z")
        var legacy = F.skill("old", status: "mastered", dates: ["2026-11-10", "2026-11-13", "2026-11-14"])
        legacy.nextReviewAt = "2026-11-17"
        machine.put("test", legacy)
        answer(&machine, "x", skill: "old", correct: false, at: time("2026-11-16", 0))
        machine.recomputeSkill("old")
        XCTAssertEqual(machine.skills["old"]?.status, "mastered")
        XCTAssertEqual(machine.skills["old"]?.nextReviewAt, "2026-11-17")
    }

    // MARK: レビューの指摘(PR #156)

    /// law を 1 日目に先へ進んでよいにする(直近5問中4問)。
    private func clearLaw(_ machine: inout TimelineMachine) {
        for (index, correct) in [true, true, false, true, true].enumerated() {
            answer(&machine, "l\(index)", skill: "law", correct: correct, at: time("2026-11-15", index))
        }
    }

    private func surprise(_ machine: inout TimelineMachine, id: String, skills: [String], marks: [String: String], verdict: String,
                          assisted: Bool = false, at: String) {
        let card = F.card("card-\(id)", status: "answered", skills: skills, createdAt: at, payload: ["surprise": .string("law")])
        machine.put("test", card)
        var attempt = F.attempt(id, card: card.id, verdict: verdict, createdAt: at)
        attempt.skillMarks = marks
        attempt.assisted = assisted
        machine.put("test", attempt)
        for skill in skills {
            machine.applySkill(id: skill, card: card, correct: marks[skill] == "correct", assisted: assisted, withinTime: true, firstTry: true, attemptID: id)
        }
    }

    /// 粒と玉の量(2026-12-14): 練習中は半分まで、先へ進んでよいで半分、定着で満ちる。色は進みにまっすぐ比例し、
    /// 先へ進んでよい 0.4・定着 0.7・復習の ○ 1 回ごとに 0.1 進む(3 回で一番濃い)。
    func testSkillFillIsHalfUntilSettledAndColorFollowsProgressLinearly() {
        XCTAssertEqual(TimelineSkillFill.level(.closed), 0)
        XCTAssertEqual(TimelineSkillFill.level(.open(0.9)), 0.45, accuracy: 0.0001)
        XCTAssertEqual(TimelineSkillFill.level(.waiting), 0.5)
        XCTAssertEqual(TimelineSkillFill.level(.settled), 1)
        let progress = [TimelineSkillFill.progress(.closed), TimelineSkillFill.progress(.open(0.5)), TimelineSkillFill.progress(.waiting)]
            + (0...4).map { TimelineSkillFill.progress(.settled, reviews: $0) }
        for (value, expected) in zip(progress, [0, 0.2, 0.4, 0.7, 0.8, 0.9, 1.0, 1.0]) { XCTAssertEqual(value, expected, accuracy: 0.0001) }
        // 色は進みに比例する(同じだけ進めば同じだけ濃くなる)。
        let a = TimelineSkillFill.opacity(progress: 0.7) - TimelineSkillFill.opacity(progress: 0.4)
        let b = TimelineSkillFill.opacity(progress: 1.0) - TimelineSkillFill.opacity(progress: 0.7)
        XCTAssertEqual(a, b, accuracy: 0.0001)
        XCTAssertEqual(TimelineSkillFill.opacity(progress: 1), 1)
        // 玉の量の割合からの進み: 半分で先へ進んでよい、満ちて定着。
        XCTAssertEqual(TimelineSkillFill.progress(fraction: 0.5), 0.4, accuracy: 0.0001)
        XCTAssertEqual(TimelineSkillFill.progress(fraction: 1), 0.7, accuracy: 0.0001)
    }

    /// 不意打ちで定着した答案では、定着の結果の画面(玉が半分から満ちる)を出す。定着の後の復習の ○ を数え、× では減らさない。
    func testSettlingSurpriseOpensTheSettledGoalAndReviewsDarkenWithoutGoingBack() {
        var machine = F.machine(now: "2026-11-16T10:00:00.000000Z")
        setUpSubunit(&machine)
        clearLaw(&machine)
        surprise(&machine, id: "u", skills: ["law"], marks: ["law": "correct"], verdict: "correct", at: time("2026-11-16", 0))
        XCTAssertEqual(machine.skills["law"]?.status, "mastered")
        XCTAssertEqual(machine.settledAttemptID("law"), "u")
        XCTAssertEqual(machine.reviewsPassed("law"), 0)
        if let card = machine.cards["card-u"] {
            XCTAssertEqual(machine.settledReached(by: "u", card: card)?.kind, .settled, "定着した答案で、定着の画面の材料ができる")
        }
        surprise(&machine, id: "r1", skills: ["law"], marks: ["law": "correct"], verdict: "correct", at: time("2026-11-19", 0))
        XCTAssertEqual(machine.reviewsPassed("law"), 1)
        if let card = machine.cards["card-r1"] {
            XCTAssertNil(machine.settledReached(by: "r1", card: card), "定着した後の復習では、定着の画面を出さない")
        }
        surprise(&machine, id: "r2", skills: ["law"], marks: ["law": "correct"], verdict: "correct", at: time("2026-11-26", 0))
        XCTAssertEqual(machine.reviewsPassed("law"), 2)
        surprise(&machine, id: "r3", skills: ["law"], marks: ["law": "wrong"], verdict: "wrong", at: time("2026-12-17", 0))
        XCTAssertEqual(machine.reviewsPassed("law"), 2, "× では色を薄くしない")
        XCTAssertEqual(machine.skills["law"]?.reviewCount, 0, "復習の間隔は今まで通り × で 3 日に戻る")
    }

    /// 2 つのスキルを使う不意打ち: 答案全体は × でも、不意打ちのスキルに ○ がつけば定着。計算し直しても同じ。
    func testSurpriseUsesTheSkillsOwnMark() {
        var machine = F.machine(now: "2026-11-16T10:00:00.000000Z")
        setUpSubunit(&machine)
        clearLaw(&machine)
        surprise(&machine, id: "u", skills: ["law", "sci"], marks: ["law": "correct", "sci": "wrong"], verdict: "wrong", at: time("2026-11-16", 0))
        XCTAssertEqual(machine.skills["law"]?.status, "mastered")
        machine.recomputeSkill("law")
        XCTAssertEqual(machine.skills["law"]?.status, "mastered", "差分で反映した時と、並べ直した時で同じ")
    }

    /// やり方を見てから解いた不意打ちは、○ でも定着にしない(思い出せなかったものとして扱う)。
    func testHintedSurpriseDoesNotMaster() {
        var machine = F.machine(now: "2026-11-16T10:00:00.000000Z")
        setUpSubunit(&machine)
        clearLaw(&machine)
        surprise(&machine, id: "u", skills: ["law"], marks: ["law": "correct"], verdict: "correct", assisted: true, at: time("2026-11-16", 0))
        XCTAssertEqual(machine.skills["law"]?.status, "practicing")
        machine.recomputeSkill("law")
        XCTAssertEqual(machine.skills["law"]?.status, "practicing")
    }

    /// 前の版で定着した点: 不意打ちの × の後に計算し直しても、定着は外さず、次の確かめを 3 日後にする。
    func testLegacyMasterySurvivesAMissedSurpriseOnRecompute() {
        var machine = F.machine(now: "2026-11-16T10:00:00.000000Z")
        machine.put("test", F.skill("law", status: "mastered", dates: ["2026-11-10", "2026-11-12", "2026-11-14"]))
        surprise(&machine, id: "u", skills: ["law"], marks: ["law": "wrong"], verdict: "wrong", at: time("2026-11-16", 0))
        XCTAssertEqual(machine.skills["law"]?.status, "mastered")
        XCTAssertEqual(machine.skills["law"]?.nextReviewAt, "2026-11-19")
        machine.recomputeSkill("law")
        XCTAssertEqual(machine.skills["law"]?.status, "mastered")
        XCTAssertEqual(machine.skills["law"]?.nextReviewAt, "2026-11-19")
    }

    /// 答案の足りない前提(needs_evidence)のカードが無い5枚も、1 回だけ作り直させる。
    func testMissingEvidenceCardAsksForOneRetry() throws {
        var machine = F.machine(now: "2026-11-16T10:00:00.000000Z")
        setUpSubunit(&machine)
        let request: LedgerJSON = .object(["needs_evidence": .array([.string("vector")])])
        let batchID = machine.insertBatchRequest(purpose: "cards", request: request, accuracy: nil, levelCap: nil)
        let lawCard = F.draftJSON(level: 2, skills: ["law"])
        XCTAssertEqual(machine.applyBatch(id: batchID, batch: try F.batch(cards: [lawCard])), .retry)
        XCTAssertTrue(machine.batches[batchID]?.rejected.contains { $0.contains("vector") } ?? false)
    }

    /// 大きすぎる数(無限大になる)は読めない数として断り、どの値とも等しくしない。
    func testOverflowingLiteralIsNotEqualToAnything() {
        XCTAssertNil(TimelineExpression.equivalent("1e999", "42"))
        XCTAssertFalse(TimelineExpression.close(.infinity, .infinity, tolerance: 1e-6))
        XCTAssertFalse(TimelineExpression.close(.infinity, 42, tolerance: 1e-6))
    }

    /// 区切りが近いスキルの、次に要るスキル(5枚を頼む時の材料 `step_ahead`)と、区切りの直後の 1 枚の選び方。
    func testStepAheadNamesTheNextSkillsAndTheStepUpPicksTheirCard() throws {
        var machine = F.machine(now: "2026-11-15T13:00:00.000000Z")
        for id in ["expand", "vertex", "axis", "moving", "far"] { machine.put("test", F.skill(id)) }
        var goal = F.skill("goal.sub")
        goal.unitId = "sub"
        goal.kind = "combination"
        machine.put("test", goal)
        machine.put("test", edge("e1", from: "vertex", requires: "expand"))
        machine.put("test", edge("e2", from: "moving", requires: "vertex"))
        machine.put("test", edge("e3", from: "moving", requires: "axis"))
        machine.put("test", edge("e4", from: "goal.sub", requires: "vertex"))
        // まだ答案が無いスキルは、区切りが近くない。
        XCTAssertEqual(machine.stepAhead(), [])
        // ○ が続いて、最短であと 1〜2 問: 線の先(moving)と、同じ先へ向かう隣(axis)を挙げる。ゴールの点と、前提(expand)は挙げない。
        for index in 0..<4 { answer(&machine, "v\(index)", skill: "vertex", correct: true, at: time("2026-11-15", index)) }
        let left: Int = TimelineRules.remainingToClear((machine.countedMarks["vertex"] ?? []).map(\.correct))
        XCTAssertTrue((1...TimelineRules.stepAheadWithin).contains(left), "あと \(left) 問")
        XCTAssertEqual(machine.stepAhead(), [TimelineStepAhead(skillID: "vertex", nextSkillIDs: ["moving", "axis"])])
        XCTAssertEqual(machine.stepAhead(inScope: { $0 != "moving" }), [TimelineStepAhead(skillID: "vertex", nextSkillIDs: ["axis"])])

        // 材料に入るのは、区切りの直後の 1 枚を出す時だけ(既定は出す。`-timeline-step-up NO` で出さない)。
        let saved: Any? = UserDefaults.standard.object(forKey: "timeline-step-up")
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: "timeline-step-up") } else { UserDefaults.standard.removeObject(forKey: "timeline-step-up") }
        }
        UserDefaults.standard.set(false, forKey: "timeline-step-up")
        XCTAssertNil(TimelineTurns.progressRequest(workbook: WorkbookMachine(), timeline: machine)["step_ahead"])
        UserDefaults.standard.set(true, forKey: "timeline-step-up")
        let rows: [LedgerJSON] = try XCTUnwrap(TimelineTurns.progressRequest(workbook: WorkbookMachine(), timeline: machine)["step_ahead"]?.arrayValue)
        XCTAssertEqual(rows.compactMap { $0["skill_id"]?.stringValue }, ["vertex"])
        XCTAssertEqual(rows.first?["next_skill_ids"]?.arrayValue?.compactMap(\.stringValue), ["moving", "axis"])
        // 依頼の行に残した値が、AI への材料にそのまま入る。
        let batchID = machine.insertBatchRequest(purpose: "cards", request: .object(TimelineTurns.progressRequest(workbook: WorkbookMachine(), timeline: machine)),
                                                 accuracy: nil, levelCap: nil)
        let request = TimelineTurns.batchRequest(workbook: WorkbookMachine(), timeline: machine, batch: try XCTUnwrap(machine.batches[batchID]))
        XCTAssertEqual(request["step_ahead"]?.arrayValue?.first?["skill_id"]?.stringValue, "vertex")
        XCTAssertTrue((request["skills"]?.arrayValue ?? []).contains { $0["id"]?.stringValue == "moving" }, "次に要るスキルの行が材料に無い")

        // 区切りに届いたスキルは、もう挙げない。
        for index in 4..<6 { answer(&machine, "v\(index)", skill: "vertex", correct: true, at: time("2026-11-15", index)) }
        XCTAssertTrue(machine.clearedSkills.contains("vertex"))
        XCTAssertEqual(machine.stepAhead(), [])

        // 区切りの直後の 1 枚: 手元の、線の先のスキルを使うカードを次に出し、通ったスキルだけのカードは外す。
        let solved = F.card("q-solved", level: 2, status: "answered", skills: ["vertex"], createdAt: time("2026-11-15", 6))
        let same = F.card("q-same", level: 2, status: "unused", skills: ["vertex"], createdAt: time("2026-11-15", 7))
        let ahead = F.card("q-ahead", level: 2, status: "unused", skills: ["vertex", "moving"], createdAt: time("2026-11-15", 8))
        let step = TimelineRules.stepUp(cleared: ["vertex"], after: solved, queue: [same, ahead],
                                        requires: ["vertex": ["expand"], "moving": ["vertex", "axis"]], passed: ["vertex"])
        XCTAssertEqual(step, TimelineStepUp(cardID: "q-ahead", skillID: "moving", discardIDs: ["q-same"]))
        // 手元に合うカードが無ければ、順番は変えない。
        XCTAssertNil(TimelineRules.stepUp(cleared: ["vertex"], after: solved, queue: [same], requires: ["vertex": ["expand"]], passed: ["vertex"]))
    }

    /// 範囲を固定している時は、必ず入れさせるスキルも範囲の中だけにする(範囲の外は出せないので)。
    func testRequiredSkillsFollowThePinnedUnit() {
        let saved = TimelineScope.unitID
        defer { TimelineScope.unitID = saved }
        var workbook = WorkbookMachine()
        let unitA = workbook.createUnit(title: "A", outcome: "", source: "consult", subunits: [.init(title: "a", n: 2)], firstStage: 3)
        let unitB = workbook.createUnit(title: "B", outcome: "", source: "consult", subunits: [.init(title: "b", n: 2)], firstStage: 3)
        var machine = F.machine(now: "2026-11-16T10:00:00.000000Z")
        var inA = F.skill("inA")
        inA.unitId = unitA
        var inB = F.skill("inB")
        inB.unitId = unitB
        machine.put("test", inA)
        machine.put("test", inB)
        for skill in ["inA", "inB"] {
            for index in 0..<3 { answer(&machine, "\(skill)\(index)", skill: skill, correct: false, at: time("2026-11-16", index)) }
        }
        TimelineScope.unitID = unitA
        let stuck = TimelineTurns.progressRequest(workbook: workbook, timeline: machine)["stuck_today"]?.arrayValue?.compactMap { $0["skill_id"]?.stringValue }
        XCTAssertEqual(stuck, ["inA"])
    }

    /// 前の版で定着し、すでに 1 回確かめていた点: 不意打ちの ○ で 2 回目になり、関係のない判定の直しで並べ直しても 2 回目のまま。
    func testLegacyReviewCountIsTheReplayBaseline() {
        var machine = F.machine(now: "2026-11-16T10:00:00.000000Z")
        var legacy = F.skill("law", status: "mastered", dates: ["2026-11-01", "2026-11-03", "2026-11-05"])
        legacy.reviewCount = 1
        legacy.nextReviewAt = "2026-11-12"
        machine.put("test", legacy)
        surprise(&machine, id: "u", skills: ["law"], marks: ["law": "correct"], verdict: "correct", at: time("2026-11-16", 0))
        XCTAssertEqual(machine.skills["law"]?.reviewCount, 2)
        let next = machine.skills["law"]?.nextReviewAt
        answer(&machine, "other", skill: "law", correct: false, at: time("2026-11-16", 5))
        machine.recomputeSkill("law")
        XCTAssertEqual(machine.skills["law"]?.status, "mastered")
        XCTAssertEqual(machine.skills["law"]?.reviewCount, 2)
        XCTAssertEqual(machine.skills["law"]?.nextReviewAt, next)
    }

    /// 不意打ちで定着した点: その不意打ちを × に直したら、定着も外れる(前の版の定着とは扱わない)。
    func testRevisingTheMasteringSurpriseWithdrawsMastery() {
        var machine = F.machine(now: "2026-11-16T10:00:00.000000Z")
        setUpSubunit(&machine)
        clearLaw(&machine)
        surprise(&machine, id: "u", skills: ["law"], marks: ["law": "correct"], verdict: "correct", at: time("2026-11-16", 0))
        XCTAssertEqual(machine.skills["law"]?.status, "mastered")
        XCTAssertNil(machine.revise(attemptID: "u", grade: "wrong", marks: ["law": "wrong"], note: "読み違い"))
        XCTAssertEqual(machine.skills["law"]?.status, "practicing")
        XCTAssertNil(machine.revise(attemptID: "u", grade: "correct", marks: ["law": "correct"], note: "やはり正しい"))
        XCTAssertEqual(machine.skills["law"]?.status, "mastered")
        XCTAssertNil(machine.revise(attemptID: "u", grade: "wrong", marks: ["law": "wrong"], note: "やはり違う"))
        XCTAssertEqual(machine.skills["law"]?.status, "practicing", "並べ直しで定着した後に × に直しても、前の版の定着として残さない")
    }

    /// 見直しで決まった印が、新しい不意打ちより後に届いた: 時刻の順に並べ直す(古い ○ → 新しい × なら、間隔は 3 日に戻る)。
    func testLateSurpriseMarksAreAppliedInTimeOrder() {
        var machine = F.machine(now: "2026-11-20T10:00:00.000000Z")
        machine.put("test", F.skill("law", status: "mastered", dates: ["2026-11-01", "2026-11-03", "2026-11-05"]))
        // 新しい × が先に反映される。
        surprise(&machine, id: "new", skills: ["law"], marks: ["law": "wrong"], verdict: "wrong", at: "2026-11-20T09:00:00.000000Z")
        // 古い ○ が後から届く。
        surprise(&machine, id: "old", skills: ["law"], marks: ["law": "correct"], verdict: "correct", at: "2026-11-18T09:00:00.000000Z")
        XCTAssertEqual(machine.skills["law"]?.status, "mastered")
        XCTAssertEqual(machine.skills["law"]?.reviewCount, 0, "最後(11/20)の × で 0 に戻る")
        XCTAssertEqual(machine.skills["law"]?.nextReviewAt, "2026-11-23")
    }

    /// 途中に誤り(○ と扱う)で定着した不意打ちを × に直すと、印が変わらなくても定着は外れる。
    func testRevisingAPartialSurpriseToWrongWithdrawsMastery() {
        var machine = F.machine(now: "2026-11-16T10:00:00.000000Z")
        setUpSubunit(&machine)
        clearLaw(&machine)
        let card = F.card("card-p", status: "answered", skills: ["law"], createdAt: time("2026-11-16", 0), payload: ["surprise": .string("law")])
        machine.put("test", card)
        var attempt = F.attempt("p", card: card.id, verdict: "wrong", createdAt: time("2026-11-16", 0))
        attempt.grade = "partial"
        attempt.skillMarks = ["law": "wrong"]
        machine.put("test", attempt)
        machine.applySkill(id: "law", card: card, correct: false, assisted: false, withinTime: true, firstTry: true, attemptID: "p")
        XCTAssertEqual(machine.skills["law"]?.status, "mastered")
        XCTAssertNil(machine.revise(attemptID: "p", grade: "wrong", marks: nil, note: "答えも違う"))
        XCTAssertEqual(machine.skills["law"]?.status, "practicing")
    }

    /// 同じ日に答えた不意打ちの採点が日付をまたいで終わっても、別の日に思い出せたことにはしない。
    func testGradingAfterMidnightDoesNotMakeASameDayAnswerALaterDay() {
        var machine = F.machine(now: "2026-11-16T00:05:00.000000Z")
        setUpSubunit(&machine)
        clearLaw(&machine)
        let card = F.card("card-m", status: "answered", skills: ["law"], createdAt: "2026-11-15T23:58:00.000000Z", payload: ["surprise": .string("law")])
        machine.put("test", card)
        var attempt = F.attempt("m", card: card.id, verdict: "correct", createdAt: "2026-11-15T23:58:00.000000Z")
        attempt.gradedAt = "2026-11-16T00:01:00.000000Z"
        attempt.skillMarks = ["law": "correct"]
        machine.put("test", attempt)
        machine.applySkill(id: "law", card: card, correct: true, assisted: false, withinTime: true, firstTry: true, attemptID: "m")
        XCTAssertEqual(machine.skills["law"]?.status, "practicing")
        machine.recomputeSkill("law")
        XCTAssertEqual(machine.skills["law"]?.status, "practicing")
    }

    /// 不意打ちは、スキルごとに別の「解く」カードに割り当てる。2 つのスキルが 1 枚にあるだけ・手順を見せる形(並べ替え)では足りない。
    func testSurprisesNeedTheirOwnSolveCards() throws {
        let both = try F.batch(cards: [F.draftJSON(kind: "solve", skills: ["law", "sci"]), F.draftJSON(kind: "order", skills: ["sci"])]).cards
        let result = TimelineMachine.assignSurprises(["law", "sci"], to: both)
        XCTAssertEqual(result.assignment, [0: "law"])
        XCTAssertEqual(result.missing, ["sci"])
        let separate = try F.batch(cards: [F.draftJSON(kind: "solve", skills: ["law", "sci"]), F.draftJSON(kind: "solve", skills: ["sci"])]).cards
        XCTAssertEqual(TimelineMachine.assignSurprises(["law", "sci"], to: separate).assignment, [0: "law", 1: "sci"])
    }

    /// 0 になる式は、計算の丸めでわずかにずれても 0 と同じ。0 でない小さい値どうしは今まで通り割合で比べる。
    func testZeroAllowsRoundoffButSmallValuesStayRelative() {
        XCTAssertEqual(TimelineExpression.equivalent("sqrt(20)^2-20", "0"), true)
        XCTAssertEqual(TimelineExpression.equivalent("sin(10*pi)", "0"), true)
        XCTAssertEqual(TimelineExpression.equivalent("7.2e-7", "7.2e-8"), false)
        XCTAssertEqual(TimelineExpression.equivalent("1", "0"), false)
        XCTAssertEqual(TimelineExpression.equivalent("7.2e-11", "0"), false, "0 でない小さい答えは 0 と同じにしない")
        XCTAssertEqual(TimelineExpression.equivalent("1.6e-19*2", "0"), false)
        XCTAssertEqual(TimelineExpression.equivalent("(x+1)^2-(x^2+2*x+1)", "0"), true)
        XCTAssertEqual(TimelineExpression.equivalent("(1e12+1)^2", "0"), false)
        XCTAssertEqual(TimelineExpression.equivalent("sqrt(1e24+1)", "0"), false, "平方根は感度を掛けて幅を伝える")
        XCTAssertEqual(TimelineExpression.equivalent("log(1e24+1)", "0"), false)
        XCTAssertEqual(TimelineExpression.equivalent("exp(log(5))-5", "0"), true)
        XCTAssertEqual(TimelineExpression.equivalent("tan(pi/2-1e-13)", "0"), false, "特異点の近くで膨らんだ幅では同じにしない")
        XCTAssertEqual(TimelineExpression.equivalent("log(1-0.99999999999999)", "0"), false)
        XCTAssertEqual(TimelineExpression.equivalent("(1e12+1,2)", "(1e12+1,3)"), false, "丸めの幅は成分ごと")
    }

    /// 不意打ちの割り当ては、先に来たスキルが別のスキルしか使えないカードを取らないようにする。
    func testSurpriseAssignmentFindsAMatching() throws {
        let cards = try F.batch(cards: [F.draftJSON(kind: "solve", skills: ["a", "b"]), F.draftJSON(kind: "solve", skills: ["a"])]).cards
        let result = TimelineMachine.assignSurprises(["a", "b"], to: cards)
        XCTAssertEqual(result.assignment, [0: "b", 1: "a"])
        XCTAssertTrue(result.missing.isEmpty)
    }

    /// 2 つのスキルに ○× が付く答案で、片方だけが区切りに届いた時: 上の帯の点と区切りの結果の画面は、届いたスキルの点を出す
    /// (カードの最初のスキルの点を出すと、結果の画面の玉がほとんど空のままになる)。
    func testGoalDotsFollowTheSkillThatReachedTheGoal() throws {
        var machine = F.machine(now: "2026-11-15T13:00:00.000000Z")
        for id in ["expand", "vertex"] { machine.put("test", F.skill(id)) }
        machine.put("test", edge("e1", from: "vertex", requires: "expand"))
        for index in 0..<4 { answer(&machine, "v\(index)", skill: "vertex", correct: true, at: time("2026-11-15", index)) }
        XCTAssertFalse(machine.clearedSkills.contains("vertex"))
        // expand は初めての ○、vertex はこの ○ で区切りに届く。
        let card = F.card("c-both", level: 2, status: "answered", skills: ["expand", "vertex"], createdAt: time("2026-11-15", 4))
        machine.put("test", card)
        var attempt = F.attempt("both", card: card.id, verdict: "correct", createdAt: time("2026-11-15", 4))
        attempt.skillMarks = ["expand": "correct", "vertex": "correct"]
        machine.put("test", attempt)
        XCTAssertEqual(machine.countedMarks["expand"]?.last?.attemptID, "both", "expand にもこの答案の ○ が付いている")
        XCTAssertEqual(machine.skillsCleared(by: "both"), ["vertex"])
        let dots: [TimelineGoalDot] = try XCTUnwrap(machine.goalDots(for: card, answeredBy: "both"))
        XCTAssertFalse(dots.contains(TimelineGoalDot.empty), "届いたスキル(vertex)ではなく、途中のスキルの点が出ている: \(dots)")
        let goal: TimelineGoalReached = try XCTUnwrap(machine.goalReached(by: "both", card: card))
        XCTAssertEqual(goal.skillID, "vertex")
        XCTAssertEqual(goal.cardID, card.id)
        XCTAssertEqual(goal.dots, dots)
    }

    func testGoalInMiddleOfPageUsesCrossingProblemAndOnlyAnnouncesOnce() throws {
        var machine = F.machine(now: F.now)
        machine.put("test", F.skill("vertex"))
        for i in 0..<6 {
            answer(&machine, "v\(i)", skill: "vertex", correct: i != 1, at: time("2026-11-15", i))
        }
        let card = try XCTUnwrap(machine.cards["c-v4"])
        XCTAssertNil(machine.goalReached(by: "v4", card: card), "過去の単独の答案を出し直さない")
        machine.attempts["v4"]?.pageId = "p"
        machine.attempts["v5"]?.pageId = "p"
        let goal = try XCTUnwrap(machine.goalReached(by: "v4", card: card))
        XCTAssertEqual(goal.cardID, card.id)
        XCTAssertEqual(goal.solvedCount, 6)
        XCTAssertEqual(goal.dots, [.correct, .wrong, .correct, .correct, .correct])
        XCTAssertEqual(machine.skillsCleared(by: "v5"), [])
        machine.attempts["v5"]?.skillMarks = ["vertex": "wrong"]
        XCTAssertNil(machine.goalReached(by: "v4", card: card), "ページ末に条件を欠いたときは出さない")
    }

    @MainActor
    func testGoalIntroFollowsActualCardAndProtectsReview() throws {
        var machine = F.machine(now: F.now)
        var minimum = F.skill("min")
        minimum.name = "最小値"
        machine.put("test", minimum)
        machine.put("test", F.skill("other"))
        let goal = TimelineGoalReached(skillID: "vertex", skillName: "頂点の座標", dots: [.correct],
                                       solvedCount: 5, seconds: 50, dayCount: 2, unit: [],
                                       graph: .init(drops: [], links: [], caption: nil))
        let step = TimelineStepUp(cardID: "q", skillID: minimum.id, discardIDs: [])
        @MainActor
        func intro(_ next: TimelineCardRecord?) -> TimelineGoalIntro? {
            TimelineGoalIntro(goal: goal, card: next, step: step, machine: machine, unit: "二次関数")
        }
        let next = F.card("q", skills: ["vertex", "min", "other"])
        machine.put("test", next)
        XCTAssertEqual(intro(next)?.name, "最小値")
        XCTAssertEqual(intro(next)?.explanation, "次は、頂点の座標を使って\n二次関数の最小値を求めます。")
        let practice = F.card("practice", origin: "shortcut", skills: ["other"])
        machine.put("test", practice)
        XCTAssertEqual(intro(practice)?.name, "other")
        XCTAssertNil(intro(nil))
        for card in [F.card("only", skills: ["vertex"]), F.card("unknown", skills: ["missing"]),
                     F.card("mixed", skills: ["min", "other"]), F.card("review", origin: "review", skills: ["min"]),
                     F.card("surprise", skills: ["min"], payload: ["surprise": .string("min")]),
                     F.card("old", status: "discarded", skills: ["min"])] {
            machine.put("test", card)
            XCTAssertNil(intro(card), card.id)
        }
        minimum.status = "mastered"
        machine.put("test", minimum)
        XCTAssertNil(intro(next))
    }

    func testGoalUsesOnlyTheSolvedFormulaForItsVertex() {
        let example = TimelineGoalFormula("y = (x-2)^2 - 1")
        XCTAssertEqual(example?.opensUp, true)
        XCTAssertEqual(example?.coordinates, "(2, -1)")
        XCTAssertEqual(TimelineGoalFormula("y = -2(x+3)^2+5")?.opensUp, false)
        XCTAssertNil(TimelineGoalFormula("y = x^2 + x")?.coordinates)
        XCTAssertNil(TimelineGoalFormula("y = x + 1")?.opensUp)
        XCTAssertNil(TimelineGoalFormula("y = sin(x)")?.opensUp)
        XCTAssertNil(TimelineGoalFormula(""))
    }

    /// 点は直近 5 問の ○× を古い順に左から出す。× が付いても、埋まった点が減って戻ったようには見せない。
    func testGoalDotsShowTheLastFiveMarksAsTheyAre() throws {
        var machine = F.machine(now: "2026-11-15T13:00:00.000000Z")
        machine.put("test", F.skill("vertex"))
        let marks = [true, true, false, true]
        for (index, correct) in marks.enumerated() {
            answer(&machine, "m\(index)", skill: "vertex", correct: correct, at: time("2026-11-15", index))
        }
        let card = F.card("c-show", skills: ["vertex"], createdAt: time("2026-11-15", 4))
        machine.put("test", card)
        let dots = try XCTUnwrap(machine.goalDots(for: card))
        XCTAssertEqual(dots, [.correct, .correct, .wrong, .correct, .empty])
        answer(&machine, "m4", skill: "vertex", correct: false, at: time("2026-11-15", 5))
        let after = try XCTUnwrap(machine.goalDots(for: card))
        XCTAssertEqual(after, [.correct, .correct, .wrong, .correct, .wrong])
        XCTAssertEqual(TimelineGoalDotsButton.marksLabel(after), "直近の正誤: 正解、正解、不正解、正解、不正解")
    }

    /// 定着していて答案が無い点は、空の 5 つにはしない。
    func testAMasteredSkillWithNoMarksShowsFiveCorrects() throws {
        var machine = F.machine()
        machine.put("test", F.skill("done", status: "mastered"))
        let card = F.card("c-done", skills: ["done"])
        machine.put("test", card)
        XCTAssertEqual(machine.goalDots(for: card), Array(repeating: .correct, count: 5))
    }

    /// 「今日 N問」は、採点が終わった答案だけ。採点中・失敗・読み取れなかったものは数えない。
    func testAnsweredTodayCountsOnlyFinishedAnswers() {
        var machine = F.machine()
        machine.put("test", F.card("c1"))
        let grading = machine.recordCapture(cardID: "c1", capturePath: "timeline-ink-a.jpg", seconds: 4, assisted: false)
        XCTAssertEqual(machine.answeredToday, 0)
        machine.failGrading(attemptID: grading)
        XCTAssertEqual(machine.answeredToday, 0)
        let unread = machine.recordCapture(cardID: "c1", capturePath: "timeline-ink-b.jpg", seconds: 4, assisted: false)
        _ = machine.applyGrading(attemptID: unread, grading: TimelineMachine.Grading(readable: false, grade: "wrong"))
        XCTAssertEqual(machine.answeredToday, 0)
        let done = machine.recordCapture(cardID: "c1", capturePath: "timeline-ink-c.jpg", seconds: 4, assisted: false)
        _ = machine.applyGrading(attemptID: done, grading: TimelineMachine.Grading(grade: "wrong", learnerAnswer: "1"))
        XCTAssertEqual(machine.answeredToday, 1)
        let correct = machine.recordCapture(cardID: "c1", capturePath: "timeline-ink-d.jpg", seconds: 4, assisted: false)
        _ = machine.applyGrading(attemptID: correct, grading: TimelineMachine.Grading(grade: "correct", learnerAnswer: "0"))
        XCTAssertEqual(machine.answeredToday, 2)
    }

    /// 傾きの小ネタ: 端末の座標の重力を、画面の向きの座標に直す。どの向きでも、画面の下が真下の時は (0, -1) になる。
    func testGravityIsTurnedIntoTheInterfaceOrientation() {
        let cases: [(orientation: UIInterfaceOrientation, x: Double, y: Double)] = [
            (UIInterfaceOrientation.portrait, 0, -1), (UIInterfaceOrientation.portraitUpsideDown, 0, 1),
            (UIInterfaceOrientation.landscapeRight, -1, 0), (UIInterfaceOrientation.landscapeLeft, 1, 0),
        ]
        for item in cases {
            let gravity: (x: Double, y: Double) = TimelineGoalTilt.viewGravity(x: item.x, y: item.y, orientation: item.orientation)
            XCTAssertEqual(gravity.x, 0, accuracy: 1e-9, "向き \(item.orientation.rawValue)")
            XCTAssertEqual(gravity.y, -1, accuracy: 1e-9, "向き \(item.orientation.rawValue)")
        }
    }
}
