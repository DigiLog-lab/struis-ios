import GRDB
import XCTest
@testable import strius

/// ページ単位の撮影(iPhone、2026-12-14): ページの記録・次の問題の並べ方・促しの輪・答えの割り当て。
final class TimelinePageTests: XCTestCase {
    typealias F = TimelineFixture

    private func page(slots: [TimelinePageRecord.Slot] = [], returnCard: String? = nil, priority: [String] = [], createdAt: String = F.now, id: String = "p") -> TimelinePageRecord {
        TimelinePageRecord(id: id, kind: TimelinePageRecord.pageKind, status: "open", slots: slots, capturePath: nil, returnCardId: returnCard,
                           priorityIds: priority, plannedIds: [], returnNumber: nil, createdAt: createdAt, updatedAt: createdAt, gradedAt: nil)
    }

    private func slot(_ number: Int, _ card: String, postponed: Bool = false) -> TimelinePageRecord.Slot {
        .init(number: number, cardId: card, seconds: 10, postponed: postponed, attemptId: nil)
    }

    // MARK: 記録

    /// ページの記録は台帳から組み立て直せる。あとでの答案は理由 `later`、撮った答案にはページと番号が付く。
    func testPageRecordReloadsFromTheLedger() async throws {
        let ledger = try Ledger.inMemory()
        let pageID: String = try await ledger.commit { db in
            var timeline = try TimelineMachine(loading: db)
            for id in ["c1", "c2", "c3", "c4", "c5"] { timeline.put("test", F.card(id, status: "shown")) }
            let pageID = timeline.openPage(returnCardID: nil, priorityIDs: [])
            timeline.recordPageSlot(pageID: pageID, cardID: "c1", seconds: 12, postponed: false)
            timeline.recordPageSlot(pageID: pageID, cardID: "c2", seconds: 40, postponed: true)
            timeline.recordPageSlot(pageID: pageID, cardID: "c3", seconds: 15, postponed: false)
            timeline.recordPageSlot(pageID: pageID, cardID: "c4", seconds: 18, postponed: false)
            timeline.recordPageSlot(pageID: pageID, cardID: "c5", seconds: 20, postponed: false)
            timeline.capturePage(pageID: pageID, capturePath: "timeline-page-a.jpg", assisted: [])
            return (timeline.events, pageID)
        }
        let reloaded = try await ledger.read { db in try TimelineMachine(loading: db) }
        let page = try XCTUnwrap(reloaded.pages[pageID])
        XCTAssertEqual(page.status, "captured")
        XCTAssertEqual(page.capturePath, "timeline-page-a.jpg")
        XCTAssertEqual(page.slots.map(\.number), [1, 2, 3, 4, 5])
        XCTAssertEqual(page.slots.map(\.postponed), [false, true, false, false, false])
        XCTAssertEqual(reloaded.openPage?.id, pageID)
        let later = try XCTUnwrap(page.slots[1].attemptId.flatMap { reloaded.attempts[$0] })
        XCTAssertEqual(later.verdict, "skipped")
        XCTAssertEqual(later.skipReason, TimelinePageRules.laterReason)
        XCTAssertFalse(later.countsForAccuracy)
        let captured = reloaded.pageCaptureAttempts(pageID)
        XCTAssertEqual(captured.count, 4)
        XCTAssertEqual(captured.map(\.pageNumber), [1, 3, 4, 5])
        XCTAssertTrue(captured.allSatisfy { $0.pageId == pageID && $0.verdict == "grading" && $0.capturePath == "timeline-page-a.jpg" })
        // 秒数は撮った時刻からではなく、その問題を解いていた秒数。
        XCTAssertEqual(captured.map(\.seconds), [12, 15, 18, 20])
        XCTAssertFalse(reloaded.isPageSettled(pageID))
    }

    /// 読み取りで答えが正しい答えの式と一致した問題はそこで ○、ほかはいつもの採点に回す。
    func testPageReadMarksMatchesAndRoutesTheRest() {
        var timeline = F.machine()
        for id in ["c1", "c2", "c3"] {
            var card = F.card(id, status: "shown")
            card.answerExpr = "16"
            card.answerKey = "16"
            timeline.put("test", card)
        }
        let pageID = timeline.openPage(returnCardID: nil, priorityIDs: [])
        for id in ["c1", "c2", "c3"] { timeline.recordPageSlot(pageID: pageID, cardID: id, seconds: 10, postponed: false) }
        timeline.capturePage(pageID: pageID, capturePath: "p.jpg", assisted: [])
        let read = PageRead(pageReadable: true, answers: [
            .init(number: 2, readable: true, learnerAnswer: "15", transcript: "= 15"),
            .init(number: 1, readable: true, learnerAnswer: "16", transcript: "= 16", route: "short"),
            .init(number: nil, readable: false, learnerAnswer: ""),
        ])
        let result = timeline.applyPageRead(pageID: pageID, read: read) { card, answer in TimelineTurns.pageAnswerMatches(answer, card: card) }
        XCTAssertEqual(result.graded.map(\.attempt.cardId), ["c1"])
        XCTAssertEqual(result.toGrade.count, 2)
        let attempts = timeline.pageCaptureAttempts(pageID)
        XCTAssertEqual(attempts.map(\.verdict), ["correct", "grading", "grading"])
        XCTAssertEqual(attempts[0].route, "short")
        // 読めた答案は書き写しを残し、採点に渡す。
        XCTAssertEqual(attempts[1].transcript, "= 15")
        XCTAssertTrue(TimelineTurns.usesReaderTranscript(attempts[1]))
    }

    /// 止めた後の「もう一度」: 採点の済んだ答案(○)は残し、済んでいない問題だけ答案を作り直す(同じ正解を 2 回数えない)。
    func testRetryKeepsGradedAttemptsAndRecapturesOnlyTheRest() {
        var timeline = F.machine()
        for id in ["c1", "c2"] {
            var card = F.card(id, status: "shown")
            card.answerExpr = "16"
            card.answerKey = "16"
            timeline.put("test", card)
        }
        let pageID = timeline.openPage(returnCardID: nil, priorityIDs: [])
        for id in ["c1", "c2"] { timeline.recordPageSlot(pageID: pageID, cardID: id, seconds: 10, postponed: false) }
        timeline.capturePage(pageID: pageID, capturePath: "p.jpg", assisted: [])
        let read = PageRead(pageReadable: true, answers: [
            .init(number: 1, readable: true, learnerAnswer: "16", transcript: "= 16"),
            .init(number: 2, readable: true, learnerAnswer: "15", transcript: "= 15"),
        ])
        _ = timeline.applyPageRead(pageID: pageID, read: read) { card, answer in TimelineTurns.pageAnswerMatches(answer, card: card) }
        let graded = timeline.pages[pageID]?.slots[0].attemptId
        timeline.failPage(pageID: pageID, status: "failed", feedback: "止めました")
        timeline.reopenPage(pageID: pageID)
        timeline.capturePage(pageID: pageID, capturePath: "p.jpg", assisted: [])
        XCTAssertEqual(timeline.pages[pageID]?.slots[0].attemptId, graded, "済んだ ○ の答案はそのまま")
        XCTAssertEqual(timeline.attempts.values.filter { $0.cardId == "c1" }.count, 1, "c1 の答案を作り直さない")
        XCTAssertEqual(timeline.pageCaptureAttempts(pageID).map(\.verdict), ["correct", "grading"])
    }

    /// 撮る前にページを閉じた(別の端末で開いた時など): 進んだだけの問題はふつうのキューに戻し、「あとで」は戻さない。
    func testClosingAnUncapturedPageRequeuesItsSlotsButNotPostponed() {
        var timeline = F.machine()
        for id in ["c1", "c2", "c3"] { timeline.put("test", F.card(id, status: "shown")) }
        let pageID = timeline.openPage(returnCardID: nil, priorityIDs: [])
        timeline.recordPageSlot(pageID: pageID, cardID: "c1", seconds: 10, postponed: false)
        timeline.recordPageSlot(pageID: pageID, cardID: "c2", seconds: 10, postponed: true)
        timeline.closePage(pageID: pageID)
        XCTAssertEqual(timeline.cards["c1"]?.status, "unused", "撮っていない問題はキューに戻る")
        XCTAssertNotEqual(timeline.cards["c2"]?.status, "unused", "「あとで」は次のページの ⑸ に戻すので、キューには戻さない")
        XCTAssertEqual(timeline.cards["c3"]?.status, "shown", "ページに入っていない問題は変えない")
    }

    // MARK: 次の問題

    /// ⑴ から先に出すカード → 手元の先頭の順。⑸ は前のページの「あとで」。
    func testNextCardOrdersPriorityThenQueueAndReturnsAtFive() {
        let usable: (String) -> Bool = { _ in true }
        var current = page(returnCard: "back", priority: ["practice", "variant"])
        let queue = ["q1", "q2", "q3", "q4"]
        var order: [String] = []
        for number in 1...TimelinePageRules.size {
            let next = TimelinePageRules.nextCard(page: current, number: number, queue: queue, usable: usable)
            order.append(next ?? "-")
            current.slots.append(slot(number, next ?? "-"))
        }
        XCTAssertEqual(order, ["practice", "variant", "q1", "q2", "back"])
    }

    /// 次のページの先頭: 解き方の練習 → 区切りの直後の 1 枚 → 誤答の類題(2 問まで)。
    func testPriorityLimitsVariantsToTwo() {
        XCTAssertEqual(TimelinePageRules.priority(practice: ["p"], stepUp: "s", variants: ["v1", "v2", "v3"]), ["p", "s", "v1", "v2"])
        XCTAssertEqual(TimelinePageRules.priority(practice: [], stepUp: nil, variants: ["v1"]), ["v1"])
    }

    /// 「あとで」が 2 問あれば、1 問目は次のページの ⑸、2 問目はその次のページの ⑸。
    func testPostponedCardsReturnOnePerPage() {
        let first = page(slots: [slot(1, "a", postponed: true), slot(2, "b"), slot(3, "c", postponed: true)], createdAt: "2026-10-23T06:00:00.000000Z", id: "p1")
        XCTAssertEqual(TimelinePageRules.pendingReturns(pages: [first], usable: { _ in true }), ["a", "c"])
        let second = page(returnCard: "a", createdAt: "2026-10-23T06:10:00.000000Z", id: "p2")
        XCTAssertEqual(TimelinePageRules.pendingReturns(pages: [first, second], usable: { _ in true }), ["c"])
        let third = page(returnCard: "c", createdAt: "2026-10-23T06:20:00.000000Z", id: "p3")
        XCTAssertEqual(TimelinePageRules.pendingReturns(pages: [first, second, third], usable: { _ in true }), [])
        // 捨てたカードは戻さない。
        XCTAssertEqual(TimelinePageRules.pendingReturns(pages: [first], usable: { $0 != "a" }), ["c"])
        // ⑸ の前に閉じたページの予定は、戻していないので待ちに残る。⑸ で出したページなら外れる。
        var closed = page(returnCard: "a", createdAt: "2026-10-23T06:10:00.000000Z", id: "p2")
        closed.status = "closed"
        XCTAssertEqual(TimelinePageRules.pendingReturns(pages: [first, closed], usable: { _ in true }), ["a", "c"])
        closed.slots = [slot(5, "a")]
        XCTAssertEqual(TimelinePageRules.pendingReturns(pages: [first, closed], usable: { _ in true }), ["c"])
    }

    // MARK: 促しの輪

    func testNudgeThreshold() {
        // 基準 × 1.5 かつ 20 秒以上。
        XCTAssertFalse(TimelinePageRules.showsNudge(seconds: 44, usual: 30, isReturned: false))
        XCTAssertTrue(TimelinePageRules.showsNudge(seconds: 45, usual: 30, isReturned: false))
        XCTAssertFalse(TimelinePageRules.showsNudge(seconds: 15, usual: 10, isReturned: false))
        XCTAssertTrue(TimelinePageRules.showsNudge(seconds: 20, usual: 10, isReturned: false))
        // 基準が無い時と、戻ってきた問題では出さない。
        XCTAssertFalse(TimelinePageRules.showsNudge(seconds: 300, usual: nil, isReturned: false))
        XCTAssertFalse(TimelinePageRules.showsNudge(seconds: 300, usual: 30, isReturned: true))
    }

    // MARK: 割り当て

    /// 番号で入れ、番号の無い・範囲外・重なった答えは、空いている問題に上から順に入れる(タイムアタックの `judge` と同じ)。
    func testAssignUsesNumbersThenFillsGapsInOrder() {
        let answers: [PageRead.Answer] = [
            .init(number: 3, readable: true, learnerAnswer: "c"),
            .init(number: 3, readable: true, learnerAnswer: "c2"),
            .init(number: nil, readable: true, learnerAnswer: "x"),
            .init(number: 9, readable: true, learnerAnswer: "y"),
        ]
        let assigned = TimelinePageRules.assign(numbers: [1, 3, 4], answers: answers)
        XCTAssertEqual(assigned[3]?.learnerAnswer, "c")
        XCTAssertEqual(assigned[1]?.learnerAnswer, "c2")
        XCTAssertEqual(assigned[4]?.learnerAnswer, "x")
        XCTAssertEqual(assigned.count, 3)
    }

    /// 形の違う返事(`answers` が無い)は読めなかった扱い。
    func testPageReadWithoutAnswersFailsToParse() {
        XCTAssertThrowsError(try PageRead.parse(#"{"page_readable": true}"#))
        let read = try? PageRead.parse(#"{"page_readable": false, "answers": []}"#)
        XCTAssertEqual(read?.pageReadable, false)
    }

    // MARK: 近道

    func testShortcutEntryConditions() {
        XCTAssertTrue(TimelinePageRules.offersShortcut(hasShortcut: true, postponed: true, verdict: "skipped", grade: nil, route: nil))
        XCTAssertTrue(TimelinePageRules.offersShortcut(hasShortcut: true, postponed: false, verdict: "wrong", grade: nil, route: nil))
        XCTAssertTrue(TimelinePageRules.offersShortcut(hasShortcut: true, postponed: false, verdict: "correct", grade: "partial", route: nil))
        XCTAssertTrue(TimelinePageRules.offersShortcut(hasShortcut: true, postponed: false, verdict: "correct", grade: "correct", route: "long"))
        XCTAssertFalse(TimelinePageRules.offersShortcut(hasShortcut: true, postponed: false, verdict: "correct", grade: "correct", route: "short"))
        XCTAssertFalse(TimelinePageRules.offersShortcut(hasShortcut: true, postponed: false, verdict: "correct", grade: "correct", route: nil))
        XCTAssertFalse(TimelinePageRules.offersShortcut(hasShortcut: false, postponed: true, verdict: "skipped", grade: nil, route: nil))
    }

    func testShortcutParsesStepsAndPractice() throws {
        let json: LedgerJSON = .object([
            "steps": .array([
                .object(["text": .string("範囲が左右対称です"), "focus": .array([.string("-2"), .string("2")]),
                         "plot": .object(["curves": .array([]), "window": .object(["x": .array([.number(-3), .number(3)]), "y": .array([.number(-5), .number(5)])]),
                                          "band": .object(["from": .number(-2), "to": .number(2)]), "areas": .array([]), "ticks": .array([.number(-2), .number(0), .number(2)])])]),
                .object(["text": .string("この2つは奇関数です"), "focus": .array([.string("x^3")]), "plot": .null]),
            ]),
            "result_math": .string("= 16"),
            "practice": .object(["prompt": .string("求めなさい"), "math": .string("\\int_{-1}^{1} x^5 dx"), "answer_key": .string("0"), "answer_expr": .string("0")]),
        ])
        let shortcut = try XCTUnwrap(TimelineShortcut(json))
        XCTAssertEqual(shortcut.steps.count, 2)
        XCTAssertEqual(shortcut.steps[0].plot?.band, -2...2)
        XCTAssertNil(shortcut.steps[1].plot)
        XCTAssertEqual(shortcut.practice?.answerExpr, "0")
        XCTAssertNil(TimelineShortcut(.null))
    }

    /// 解き方の練習は、元のカードの近道の `practice` から作り、次のページの ⑴ に出す(`origin = shortcut`)。
    func testShortcutPracticeCardIsInsertedOnce() throws {
        var timeline = F.machine()
        timeline.put("test", F.card("base", payload: ["shortcut": .object([
            "steps": .array([.object(["text": .string("a"), "focus": .array([]), "plot": .null]), .object(["text": .string("b"), "focus": .array([]), "plot": .null])]),
            "result_math": .string(""),
            "practice": .object(["prompt": .string("練習"), "math": .string("x"), "answer_key": .string("1"), "answer_expr": .string("1")]),
        ])]))
        let id = try XCTUnwrap(timeline.insertShortcutPractice(of: "base"))
        XCTAssertEqual(timeline.cards[id]?.origin, "shortcut")
        XCTAssertEqual(timeline.cards[id]?.easierOf, "base")
        XCTAssertEqual(timeline.insertShortcutPractice(of: "base"), id)
    }

    // MARK: 解き方のステップの枠

    /// `-2` と `2` のように重なる部分も、元の式のそれぞれの場所に 1 つずつ枠が付く(枠の中をもう一度囲まない)。
    func testShortcutFocusBoxesOverlappingPartsOnce() {
        let latex = TimelineShortcutFocus.latex("\\int_{-2}^{2} x\\,dx", focus: ["-2", "2"], faded: [])
        XCTAssertEqual(latex, "$$\\int_{\\colorbox{#EBD3BC}{$\\color{#1F1A17}{-2}$}}^{\\colorbox{#EBD3BC}{$\\color{#1F1A17}{2}$}} x\\,dx$$")
    }
}
