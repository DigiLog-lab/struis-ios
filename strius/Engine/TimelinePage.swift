import Foundation
import GRDB

// ページ単位の撮影(iPhone、2026-12-14)。問題集と同じように、1 ページ(5 問)を紙に解いてから 1 枚撮り、まとめて採点する。
// - 1 ページ = 5 問(⑴〜⑸)。⑸ を解いたら 1 枚撮る。問題ごとの「撮る」は出さない。
// - 「あとで」にした問題は、次のページの ⑸ に戻す。戻った問題でもう一度「あとで」を押したら、解き方のステップ(無ければ解説)。
// - 撮った写真は、1 回の読み取り(`TurnPlan.Kind.timelinePageRead`)で 5 問の答えを番号で割り当てて読み、正しい答えの式と
//   一致した問題はそこで ○、残りだけいつもの採点(`timelineGrading`)に回す。
// - 戻った時のウォームアップ(iPhone のシート)も同じ記録と読み取りを使う(`kind == "warmup"`、番号は ア・イ)。
// iPad は今の 1 問ずつの流れのまま(このページの記録を作らない)。

/// 1 ページの記録。台帳の行(`timeline_pages`)で、iCloud で同期する。
nonisolated struct TimelinePageRecord: LedgerRow {
    static let entity = LedgerEntity.timelinePages

    /// 解いた 1 問。解いた順に並ぶ(最大 5)。
    nonisolated struct Slot: Codable, Equatable, Hashable, Sendable {
        /// 1...5(ウォームアップは 1・2 = ア・イ)。
        var number: Int
        var cardId: String
        /// 表示してから次へ進むまでの、前面にいた秒数(今の `elapsed` と同じ数え方)。
        var seconds: Double
        /// 「あとで」にした。
        var postponed: Bool
        /// 採点の答案(あとでの問題は押した時、ほかは撮った時に付く)。
        var attemptId: String?
    }

    var id: String
    /// page | warmup
    var kind: String
    /// open(解いている)| captured(撮った・読み取り中)| graded(結果が出た)| unreadable(撮り直し)| failed(採点できなかった)| closed
    var status: String
    var slots: [Slot]
    /// 撮った写真(`StruisPaths.captures` からの相対パス)。
    var capturePath: String?
    /// このページの ⑸ に戻す、前のページの「あとで」のカード。
    var returnCardId: String?
    /// ⑴ から先に出すカード(解き方のステップの練習・誤答の類題 2 問まで・区切りの直後の 1 枚)。並べた順に出す。
    var priorityIds: [String]
    /// ウォームアップ: 2 問のカード(ア・イの順)。ページでは空。
    var plannedIds: [String]
    /// ウォームアップ: 終わったら戻る問題のページの番号(ページの外は nil)。
    var returnNumber: Int?
    var createdAt: String
    var updatedAt: String
    var gradedAt: String?
    var entityID: String { id }

    var isWarmup: Bool { kind == Self.warmupKind }
    static let pageKind = "page"
    static let warmupKind = "warmup"
}

/// ページの規則。どれも端末の中で決める純粋な関数(`TimelinePageTests`)。
nonisolated enum TimelinePageRules {
    /// 1 ページの問題数(2026-12-14 に固定)。
    static let size = 5
    /// ウォームアップの問題数(2 問で固定。間違えても 3 問目は出さない)。
    static let warmupSize = 2
    /// 誤答の類題を次のページに入れる上限。
    static let variantLimit = 2
    /// 「あとで」の促し: 基準の秒数のこの倍、かつこの秒数以上で輪を出す。実機で使いながら調整する。
    static let nudgeFactor = 1.5
    static let nudgeMinimumSeconds = 20.0
    /// 「あとで」の答案の理由(`skipReason`)。
    static let laterReason = "later"
    /// ウォームアップの番号の文字。
    static let warmupLabels = ["ア", "イ"]

    /// ページの番号の文字(⑴〜⑸)。
    static func numeral(_ number: Int) -> String {
        let marks = ["⑴", "⑵", "⑶", "⑷", "⑸", "⑹", "⑺", "⑻", "⑼"]
        return (1...marks.count).contains(number) ? marks[number - 1] : "(\(number))"
    }

    /// 読み取りで答えを問題に割り当てる時の番号の文字(ページは ⑴〜⑸、ウォームアップは ア・イ)。
    static func label(_ number: Int, warmup: Bool) -> String {
        if warmup { return warmupLabels.indices.contains(number - 1) ? warmupLabels[number - 1] : "\(number)" }
        return numeral(number)
    }

    /// 器の液体の量(⑴ で 0.2、⑸ で 1.0)。
    static func level(number: Int) -> Double {
        min(1, max(0, Double(number) / Double(size)))
    }

    /// 「あとで」の輪を出すか。基準(同じ段の直近 20 問の真ん中の値。使い始めは目安の秒数)が無い時は出さない。
    static func showsNudge(seconds: Double, usual: Double?, isReturned: Bool) -> Bool {
        guard !isReturned, let usual, usual > 0 else { return false }
        return seconds >= max(usual * nudgeFactor, nudgeMinimumSeconds)
    }

    /// まだ戻していない「あとで」のカード(古いページの順)。後のページの番号に入った(戻した)カードと、もう別に答えたカードは除く。
    static func pendingReturns(pages: [TimelinePageRecord], usable: (String) -> Bool) -> [String] {
        let ordered = pages.filter { !$0.isWarmup }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        var pending: [String] = []
        for page in ordered {
            // このページの ⑸ に戻したカード(または、まだ開いているページで戻す予定のカード)は、待ちから外す。
            // ⑸ の前に閉じたページ(別の端末で開いて閉じた時など)の予定は、戻していないので待ちに残す。
            if let back = page.returnCardId, page.status == "open" || page.slots.contains(where: { $0.cardId == back }) {
                pending.removeAll { $0 == back }
            }
            for slot in page.slots where slot.postponed && !pending.contains(slot.cardId) { pending.append(slot.cardId) }
        }
        return pending.filter(usable)
    }

    /// 次に出すカード。⑸ は戻す問題(あれば)。それ以外は、先に出すカード → 手元の未使用の順。
    /// - Parameters:
    ///   - number: これから出す番号(1...5)。
    ///   - queue: 手元の未使用のカード(出す順)。
    ///   - usable: まだ出せるカードか(捨てた・答えたカードを除く)。
    static func nextCard(page: TimelinePageRecord, number: Int, queue: [String], usable: (String) -> Bool) -> String? {
        let placed = Set(page.slots.map(\.cardId))
        if number == size, let back = page.returnCardId, !placed.contains(back) { return back }
        let reserved: Set<String> = Set([page.returnCardId].compactMap { $0 })
        if let first = page.priorityIds.first(where: { !placed.contains($0) && !reserved.contains($0) && usable($0) }) { return first }
        return queue.first { !placed.contains($0) && !reserved.contains($0) && !page.priorityIds.contains($0) }
    }

    /// 次のページの ⑴ から先に出すカード: 解き方のステップの練習 → 区切りの直後の 1 枚 → 誤答の類題(2 問まで)。
    static func priority(practice: [String], stepUp: String?, variants: [String]) -> [String] {
        var ids: [String] = practice
        if let stepUp, !ids.contains(stepUp) { ids.append(stepUp) }
        for id in variants.prefix(variantLimit) where !ids.contains(id) { ids.append(id) }
        return ids
    }

    /// 読み取った答えを問題の番号に割り当てる(タイムアタック #133 の `judge` と同じ)。番号で入れ、番号の無い・範囲外・重なった
    /// 答えは、空いている問題に上から順に入れる。返すのは番号ごとの答え(無ければ入らない)。
    static func assign(numbers: [Int], answers: [PageRead.Answer]) -> [Int: PageRead.Answer] {
        var assigned: [Int: PageRead.Answer] = [:]
        var unnumbered: [PageRead.Answer] = []
        for answer in answers {
            if let number = answer.number, numbers.contains(number), assigned[number] == nil {
                assigned[number] = answer
            } else {
                unnumbered.append(answer)
            }
        }
        for answer in unnumbered {
            guard let slot = numbers.first(where: { assigned[$0] == nil }) else { break }
            assigned[slot] = answer
        }
        return assigned
    }

    /// 近道の入口を出すか: カードに近道があり、あとで・誤答・途中に誤り・遠回り(正解でも展開して全部計算した)のどれか。
    static func offersShortcut(hasShortcut: Bool, postponed: Bool, verdict: String?, grade: String?, route: String?) -> Bool {
        guard hasShortcut else { return false }
        if postponed { return true }
        if route == "short" { return false }
        if verdict == "wrong" || grade == "partial" { return true }
        return verdict == "correct" && route == "long"
    }
}

/// ページの読み取りの返事(`timeline_page_read.json`)。
nonisolated struct PageRead: Codable, Sendable, Equatable {
    nonisolated struct Answer: Codable, Sendable, Equatable {
        var number: Int?
        var readable: Bool
        var learnerAnswer: String
        var transcript: String
        /// short | long | unknown(近道のある問題だけ判断する)。
        var route: String
        enum CodingKeys: String, CodingKey {
            case number, readable, transcript, route
            case learnerAnswer = "learner_answer"
        }
        init(number: Int?, readable: Bool, learnerAnswer: String, transcript: String = "", route: String = "unknown") {
            self.number = number
            self.readable = readable
            self.learnerAnswer = learnerAnswer
            self.transcript = transcript
            self.route = route
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            number = try? c.decodeIfPresent(Int.self, forKey: .number)
            readable = (try? c.decodeIfPresent(Bool.self, forKey: .readable)) ?? false
            learnerAnswer = (try? c.decodeIfPresent(String.self, forKey: .learnerAnswer)) ?? ""
            transcript = (try? c.decodeIfPresent(String.self, forKey: .transcript)) ?? ""
            let route = (try? c.decodeIfPresent(String.self, forKey: .route)) ?? "unknown"
            self.route = ["short", "long"].contains(route) ? route : "unknown"
        }
    }

    var pageReadable: Bool
    var answers: [Answer]
    enum CodingKeys: String, CodingKey {
        case answers
        case pageReadable = "page_readable"
    }
    init(pageReadable: Bool, answers: [Answer]) {
        self.pageReadable = pageReadable
        self.answers = answers
    }
    /// `answers` が無い返事(形の違う JSON)は読めなかった扱いにする(空の答えで 5 問とも誤答にしないため)。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        answers = try c.decode([Answer].self, forKey: .answers)
        pageReadable = (try? c.decodeIfPresent(Bool.self, forKey: .pageReadable)) ?? true
    }
    static func parse(_ text: String) throws -> PageRead {
        try TimelineReply.decode(PageRead.self, from: text)
    }
}

/// 解き方のステップ(`card.payload["shortcut"]`)。近道がある問題にだけ AI が付ける(`timeline_batch.json` の `shortcut`)。
nonisolated struct TimelineShortcut: Equatable, Sendable {
    nonisolated struct Plot: Equatable, Sendable {
        nonisolated struct Area: Equatable, Sendable {
            var expr: String
            var from: Double
            var to: Double
            var label: String
            var faint: Bool
        }
        var curves: [String]
        var xRange: ClosedRange<Double>
        var yRange: ClosedRange<Double>
        var band: ClosedRange<Double>?
        var areas: [Area]
        var ticks: [Double]
    }
    nonisolated struct Step: Equatable, Sendable {
        var text: String
        var focus: [String]
        var plot: Plot?
    }
    nonisolated struct Practice: Equatable, Sendable {
        var prompt: String
        var math: String
        var answerKey: String
        var answerExpr: String
    }
    var steps: [Step]
    var resultMath: String
    var practice: Practice?

    init(steps: [Step], resultMath: String, practice: Practice?) {
        self.steps = steps
        self.resultMath = resultMath
        self.practice = practice
    }

    /// カードの材料から読む。ステップが 2 つ以下・文の無いステップがある時は持たない(画面を作れない)。
    init?(_ json: LedgerJSON?) {
        guard let json, let rows = json["steps"]?.arrayValue, rows.count >= 2 else { return nil }
        let steps: [Step] = rows.compactMap { row in
            guard let text = row["text"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return Step(text: text, focus: row["focus"]?.arrayValue?.compactMap(\.stringValue) ?? [], plot: Self.plot(row["plot"]))
        }
        guard steps.count == rows.count else { return nil }
        self.steps = steps
        resultMath = json["result_math"]?.stringValue ?? ""
        if let p = json["practice"], let prompt = p["prompt"]?.stringValue {
            practice = Practice(prompt: prompt, math: p["math"]?.stringValue ?? "", answerKey: p["answer_key"]?.stringValue ?? "",
                                answerExpr: p["answer_expr"]?.stringValue ?? "")
        } else {
            practice = nil
        }
    }

    private static func range(_ json: LedgerJSON?) -> ClosedRange<Double>? {
        guard let values = json?.arrayValue?.compactMap(\.doubleValue), values.count == 2, values[0] < values[1] else { return nil }
        return values[0]...values[1]
    }

    private static func plot(_ json: LedgerJSON?) -> Plot? {
        guard let json, json != .null, let x = range(json["window"]?["x"]), let y = range(json["window"]?["y"]) else { return nil }
        let curves = json["curves"]?.arrayValue?.compactMap { $0["expr"]?.stringValue }.filter { !$0.isEmpty } ?? []
        var band: ClosedRange<Double>? = nil
        if let from = json["band"]?["from"]?.doubleValue, let to = json["band"]?["to"]?.doubleValue, from < to { band = from...to }
        let areas: [Plot.Area] = json["areas"]?.arrayValue?.compactMap { area in
            guard let expr = area["expr"]?.stringValue, let from = area["from"]?.doubleValue, let to = area["to"]?.doubleValue else { return nil }
            return Plot.Area(expr: expr, from: from, to: to, label: area["label"]?.stringValue ?? "", faint: area["faint"]?.boolValue ?? false)
        } ?? []
        return Plot(curves: curves, xRange: x, yRange: y, band: band, areas: areas, ticks: json["ticks"]?.arrayValue?.compactMap(\.doubleValue) ?? [])
    }
}

// MARK: - 台帳

nonisolated extension TimelineMachine {
    /// 新しい順ではなく作った順のページ(ウォームアップを含む)。
    var orderedPages: [TimelinePageRecord] {
        pages.values.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    /// 解いている途中のページ(撮る前・撮り直し・採点できなかった・読み取り中)。ウォームアップは含めない。
    var openPage: TimelinePageRecord? {
        orderedPages.last { !$0.isWarmup && ["open", "captured", "unreadable", "failed"].contains($0.status) }
    }

    /// 撮っていない今日のウォームアップ(起動をまたいで持ち越す。日付が変わったら捨てる)。
    var openWarmup: TimelinePageRecord? {
        let today = today
        return orderedPages.last { $0.isWarmup && ["open", "unreadable", "failed"].contains($0.status) && TimelineRules.day($0.createdAt, calendar: calendar) == today }
    }

    /// ページの答案(番号の順)。
    func pageAttempts(_ pageID: String) -> [TimelineAttemptRecord] {
        guard let page = pages[pageID] else { return [] }
        return page.slots.sorted { $0.number < $1.number }.compactMap { $0.attemptId.flatMap { attempts[$0] } }
    }

    /// 撮った問題の答案(あとでを除く。番号の順)。
    func pageCaptureAttempts(_ pageID: String) -> [TimelineAttemptRecord] {
        guard let page = pages[pageID] else { return [] }
        return page.slots.filter { !$0.postponed }.sorted { $0.number < $1.number }.compactMap { $0.attemptId.flatMap { attempts[$0] } }
    }

    /// ページに出せるカード(捨てた・壊れたカードは出さない。あとでにして答えたカードは、戻す時に出す)。
    func isUsableForPage(_ id: String) -> Bool {
        guard let card = cards[id] else { return false }
        return card.status != "discarded" && card.status != "broken"
    }

    /// まだ答えていないカード(先に出すカードに使う)。
    func isFreshForPage(_ id: String) -> Bool {
        cards[id].map { $0.status == "unused" || $0.status == "shown" } ?? false
    }

    /// ページの採点が全部終わったか(読み取り・採点の途中の答案が無い)。
    func isPageSettled(_ pageID: String) -> Bool {
        guard let page = pages[pageID], page.status == "captured" else { return false }
        let ids = page.slots.compactMap(\.attemptId)
        guard ids.count == page.slots.count else { return false }
        return ids.allSatisfy { attempts[$0].map { $0.verdict != "grading" } ?? false }
    }

    @discardableResult
    mutating func openPage(returnCardID: String?, priorityIDs: [String]) -> String {
        let id = newID()
        put("timeline.page_opened", TimelinePageRecord(
            id: id, kind: TimelinePageRecord.pageKind, status: "open", slots: [], capturePath: nil, returnCardId: returnCardID,
            priorityIds: priorityIDs, plannedIds: [], returnNumber: nil, createdAt: now(), updatedAt: now(), gradedAt: nil
        ))
        return id
    }

    /// 下の帯を上に送った・あとでを押した: その番号の 1 問を足す。あとでの答案は今の飛ばすの答案(理由 `later`)で作る。
    @discardableResult
    mutating func recordPageSlot(pageID: String, cardID: String, seconds: Double, postponed: Bool) -> String? {
        guard var page = pages[pageID], page.status == "open" else { return nil }
        guard !page.slots.contains(where: { $0.cardId == cardID }), page.slots.count < TimelinePageRules.size else { return nil }
        var attemptID: String? = nil
        if postponed {
            let id = recordSkip(cardID: cardID, seconds: seconds)
            if var row = attempts[id] {
                row.skipReason = TimelinePageRules.laterReason
                row.pageId = pageID
                row.pageNumber = page.slots.count + 1
                put("timeline.attempt_later", row)
            }
            attemptID = id
        }
        page.slots.append(.init(number: page.slots.count + 1, cardId: cardID, seconds: seconds, postponed: postponed, attemptId: attemptID))
        page.updatedAt = now()
        put("timeline.page_slot_done", page)
        return attemptID
    }

    /// 撮った: 写真を残し、あとで以外の問題ごとに採点中の答案を作る(写真は 5 問とも同じ)。撮り直しは、採点の済んでいない問題の
    /// 答案だけを置き換える(済んだ ○× は残す)。
    mutating func capturePage(pageID: String, capturePath: String, assisted: Set<String>) {
        guard var page = pages[pageID] else { return }
        page.capturePath = capturePath
        page.status = "captured"
        for index in page.slots.indices where !page.slots[index].postponed {
            let slot = page.slots[index]
            // もう一度・撮り直しでも、採点が済んだ答案(○×)はそのまま残す。作り直すと、同じ問題の正解を 2 回数えていた。
            if let done = slot.attemptId.flatMap({ attempts[$0] }), done.verdict == "correct" || done.verdict == "wrong" { continue }
            let id = recordCapture(cardID: slot.cardId, capturePath: capturePath, seconds: slot.seconds, assisted: assisted.contains(slot.cardId))
            if var row = attempts[id] {
                row.pageId = pageID
                row.pageNumber = slot.number
                put("timeline.attempt_page", row)
            }
            page.slots[index].attemptId = id
        }
        page.updatedAt = now()
        put("timeline.page_captured", page)
    }

    /// 読み取りで、ページ全体が写っていなかった・採点できなかった。答案を失敗にして、撮り直せるようにする(写真は残す)。
    mutating func failPage(pageID: String, status: String, feedback: String) {
        guard var page = pages[pageID], page.status == "captured" else { return }
        for attempt in pageAttempts(pageID) where attempt.verdict == "grading" {
            failGrading(attemptID: attempt.id, feedback: feedback)
        }
        page.status = status
        page.updatedAt = now()
        put("timeline.page_\(status)", page)
    }

    /// 撮り直し・もう一度: 読み取りからやり直せるよう、ページを開いた状態に戻す。
    mutating func reopenPage(pageID: String) {
        guard var page = pages[pageID], page.status == "unreadable" || page.status == "failed" else { return }
        page.status = "open"
        page.updatedAt = now()
        put("timeline.page_reopened", page)
    }

    mutating func markPageGraded(pageID: String) {
        guard var page = pages[pageID], page.status == "captured" else { return }
        page.status = "graded"
        page.gradedAt = now()
        page.updatedAt = now()
        put("timeline.page_graded", page)
    }

    /// 端末をまたいだ時など、ページを閉じる(撮っていない問題はふつうのキューに戻る)。
    mutating func closePage(pageID: String) {
        guard var page = pages[pageID], page.status != "graded", page.status != "closed" else { return }
        page.status = "closed"
        page.updatedAt = now()
        put("timeline.page_closed", page)
        // 撮る前に閉じた: 進んだだけで撮っていない問題(「あとで」は除く。そちらは次のページの ⑸ に戻る)を、
        // ふつうのキューに戻す。出したままだと、キューは未使用のカードしか見ないので二度と出なくなる。
        for slot in page.slots where !slot.postponed && slot.attemptId == nil {
            guard var card = cards[slot.cardId], card.status == "shown" else { continue }
            card.status = "unused"
            card.updatedAt = now()
            put("timeline.card_requeued", card)
        }
    }

    /// ページの読み取りの結果を入れる。一致した問題はそこで ○、ほかは書き写しを残していつもの採点に回す(返す答案)。
    /// 読み取りが読めなかった問題も採点に回す(採点は写真のその番号の所を見る)。
    mutating func applyPageRead(pageID: String, read: PageRead, matches: (TimelineCardRecord, PageRead.Answer) -> Bool) -> (graded: [(attempt: TimelineAttemptRecord, outcome: GradingOutcome)], toGrade: [String]) {
        guard let page = pages[pageID] else { return ([], []) }
        let pending = page.slots.filter { !$0.postponed }
        let assigned = TimelinePageRules.assign(numbers: pending.map(\.number), answers: read.answers)
        var graded: [(TimelineAttemptRecord, GradingOutcome)] = []
        var toGrade: [String] = []
        for slot in pending {
            guard let attemptID = slot.attemptId, var row = attempts[attemptID], row.verdict == "grading", let card = cards[row.cardId] else { continue }
            let answer = assigned[slot.number]
            if let answer {
                row.route = answer.route == "unknown" ? nil : answer.route
                if answer.readable, !answer.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    row.transcript = answer.transcript
                    row.learnerAnswer = answer.learnerAnswer
                }
                put("timeline.attempt_read", row)
            }
            if let answer, answer.readable, TimelineTurns.answerCanMatch(card), matches(card, answer) {
                var grading = TimelineMachine.Grading(grade: "correct", learnerAnswer: answer.learnerAnswer, skillIds: nil, notes: TimelineTurns.answerOnlyNote)
                grading.learnerExpr = answer.learnerAnswer
                let outcome = applyGrading(attemptID: attemptID, grading: grading, markAllSkills: true)
                if let updated = attempts[attemptID] { graded.append((updated, outcome)) }
            } else {
                toGrade.append(attemptID)
            }
        }
        return (graded, toGrade)
    }

    // MARK: ウォームアップ(iPhone のシート)

    /// 2 問のウォームアップの回を開く(撮るまで持ち越す)。
    @discardableResult
    mutating func openWarmupPage(session: String, cardIDs: [String], returnNumber: Int?) -> String {
        put("timeline.warmup_opened", TimelinePageRecord(
            id: session, kind: TimelinePageRecord.warmupKind, status: "open",
            slots: cardIDs.enumerated().map { .init(number: $0.offset + 1, cardId: $0.element, seconds: 0, postponed: false, attemptId: nil) },
            capturePath: nil, returnCardId: nil, priorityIds: [], plannedIds: cardIDs, returnNumber: returnNumber,
            createdAt: now(), updatedAt: now(), gradedAt: nil
        ))
        return session
    }

    /// 前の日のウォームアップの回で撮っていないものは捨てる。
    mutating func discardStaleWarmups() {
        let today = today
        for page in pages.values where page.isWarmup && page.status == "open" && TimelineRules.day(page.createdAt, calendar: calendar) != today {
            closePage(pageID: page.id)
            discard(ids: page.plannedIds)
        }
    }
}
