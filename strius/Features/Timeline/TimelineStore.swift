import Foundation
import GRDB
import OSLog
import SwiftUI

private let timelineLog = Logger(subsystem: "com.digiloglab.strius", category: "timeline")

/// 学習タイムラインの状態(Issue #46)。台帳(`TimelineMachine`)を読み、正解・間違い・飛ばすでの切り替え・正答率・
/// 2択カードの判定は端末で決める(AI を待たない)。AI を呼ぶのは、次の5枚・採点・知識グラフを作る / 見直すときだけ。
@Observable
@MainActor
final class TimelineStore {
    enum Phase: Equatable {
        case loading
        /// 使い始め: 「単元を作る」へ案内する1枚。
        case guide
        /// 手元にカードが無い(初めて開いた時に5枚を待っている)。
        case waiting
        /// 待っていた5枚の依頼が失敗した(理由とやり直しのボタンを出す)。
        case batchFailed(String)
        case solving
        case grading(String)
        case result
        /// 新しい手順の「やり方の確認」。
        case howto
        /// 手が止まりかけた時の2択カード。
        case dip(String, TimelineRules.DipTrigger)
        /// さわるだけの20秒(次の問題の予習を兼ねる)。
        case toy
        /// 「今日はここまで」。
        case finished
        /// このページの結果(iPhone のページ単位の撮影)。ページの ID。
        case pageResult(String)
        /// 利用枠で止まった(#62・#78): 作り置きのカードを出さず、利用枠の案内(`UsageLimitSheet`)へ移る。
        /// 解いている途中のカードは採点まで終えてから、次のカードに替わる時にここへ来る。
        case limitReached(UsageDenial)
    }

    /// 1枚目に添える印(「↺ 昨日」「時計 30秒」「↺ 2日前 ○」)。
    enum Badge: Equatable {
        case resume
        case history(daysAgo: Int)
    }

    let ledger: Ledger
    let turns: TurnCoordinator
    private(set) var machine = TimelineMachine()
    private(set) var workbook = WorkbookMachine()
    private(set) var phase: Phase = .loading
    /// 出ている問題が変わったら、前の問題のお知らせ(「字が読めませんでした」など)は消す。
    private(set) var currentID: String? {
        didSet { if currentID != oldValue { actionError = nil } }
    }
    private(set) var lastAttemptID: String?
    private(set) var decided: TimelineRules.Next?
    private(set) var badge: Badge?
    /// 飛ばした直後の帯(理由の2択)。押さなくても消える。
    private(set) var skipBannerAttemptID: String?
    var isStopSheetPresented = false
    /// 解く範囲の一覧(上の帯のチップから下へ伸びるプルダウン)。
    var isScopeSheetPresented = false
    /// 質問・撮る・単元のチップを、引っぱって開く動き(タイムラインと、質問の画面を出す AppRootView が使う)。
    let pullOut = TimelinePullOut()
    /// 解く範囲: 固定した単元の ID(nil は「おまかせ」)。端末ごとに `TimelineScope` に残す。
    private(set) var scopeUnitID: String? = TimelineScope.unitID
    private(set) var actionError: String?
    /// 書く面から送った答案(端末のメモリにだけ持つ。赤ペンを生徒の線に重ねるため。直近の 1 つだけ)。
    private(set) var inkAnswers: [String: TimelineInkAnswer] = [:]
    private var noticeObserver: UUID?

    /// カードを出した時刻(前面にいた時間だけを数える時計)。アプリを離れていた時間は解答時間に入れない
    /// (2026-10-24 の実機では 2287 秒と記録された)。
    private var cardStartedAt = ActiveClock.shared.now
    private var assisted = false
    /// やり方の確認を開いたカード(「同じ形」を挟んで戻っても、ヒントありのまま)。
    private var assistedIDs: Set<String> = []
    /// 手元にカードが無い間に待っている5枚の依頼(待ちの画面は、この依頼のターンの途中経過を出す)。
    private(set) var awaitedBatchID: String?
    /// やり方の確認の後に解く「同じ形」の後で戻る、元のカード。
    private var returnToID: String?
    private var awayStartedAt: Date?
    /// 戻った時の計算練習(#155)を、解いている問題の答えを送った後に出す(離れていたのが 5〜30 分)。
    private var warmupAfterAnswer = false
    /// 戻った時の計算練習が終わったら戻るカード(nil なら次に決めた 1 枚)。
    private var warmupReturnID: String?
    /// この起動で「問題の型」を頼んだ点(1 点 1 回)。
    private var warmupAuthored: Set<String> = []
    /// 練習で中断した問題の、それまでに前面にいた秒数(戻った時に続きから数える)。
    private var suspendedSeconds: [String: Double] = [:]
    /// 「問題の型」を頼む送り口(nil なら頼まない)。テストで差し替える。
    var drillTransport: (any DrillAuthoringTransport)? = TimelineStore.defaultDrillTransport
    private var observer: UUID?
    private var reloadTask: Task<Void, Never>?
    /// 前に読んだ単元(新しい単元ができたかを見る)。
    private var knownUnitIDs: Set<String>?
    private var knownSubunitIDs: Set<String>?
    private var bannerTask: Task<Void, Never>?
    private var started = false
    /// 利用枠の案内のシート(止まった時と、止まった画面のボタンから出す。`AppRootView` が出す)。
    var limitPrompt: UsageLimitPrompt?
    /// 新しい作業(新しいカード・5枚の依頼)を利用枠が止める理由(nil なら出せる)。テストで差し替える。
    var newWorkDenial: @MainActor () -> UsageDenial? = {
        #if DEBUG || STRUIS_INTERNAL
        // 送り先が ChatGPT の時は利用者の ChatGPT のプランで動くので、Struis の利用枠では止めない。
        if ChatGPTAccount.isActive { return nil }
        #endif
        return DeviceUsageGate().usageDenial()
    }
    private var usageObserver: NSObjectProtocol?

    init(ledger: Ledger, turns: TurnCoordinator) {
        self.ledger = ledger
        self.turns = turns
        // 購入・上げた・期間が替わった: 止まっていたら、手元のカードから続ける。
        usageObserver = NotificationCenter.default.addObserver(forName: .usageMeterChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recheckUsage() }
        }
        Task { [weak self] in
            guard let self else { return }
            let id = await ledger.observe { [weak self] events in
                guard events.contains(where: { $0.entity.rawValue.hasPrefix("timeline_") || $0.entity.rawValue.hasPrefix("workbook_") }) else { return }
                Task { @MainActor [weak self] in self?.scheduleReload() }
            }
            self.observer = id
            self.noticeObserver = await turns.observe { [weak self] notice in
                guard let target = notice.targetID, notice.status != "running" else { return }
                switch notice.kind {
                case .timelineBatch:
                    // 5枚のターンが 1 つ終わった: 待っている依頼なら、持ち主のいないまま残っていないか確かめる。
                    let finishing: String = notice.turnID
                    Task { @MainActor [weak self] in await self?.batchTurnSettled(target, finishing: finishing) }
                case .timelineAnswer, .timelineGrading:
                    // 読み取り・採点が 1 つ終わった: 答案が「採点中」のまま、続きのターンが無ければ失敗にして解く画面へ戻す。
                    let finishing: String = notice.turnID
                    Task { @MainActor [weak self] in
                        await self?.settleGradingIfAbandoned(target, finishing: finishing)
                        await self?.settlePageIfAbandoned(finishing: finishing)
                    }
                case .timelinePageRead:
                    let finishing: String = notice.turnID
                    Task { @MainActor [weak self] in await self?.settlePageIfAbandoned(finishing: finishing) }
                default:
                    break
                }
            }
        }
    }

    func reset() {
        reloadTask?.cancel()
        machine = TimelineMachine()
        workbook = WorkbookMachine()
        phase = .loading
        currentID = nil
        lastAttemptID = nil
        decided = nil
        badge = nil
        started = false
        knownUnitIDs = nil
        knownSubunitIDs = nil
        assistedIDs = []
        awaitedBatchID = nil
        inkAnswers = [:]
        isAnswerRevealed = false
        isReviewCardPresented = false
        isReviewCameraPresented = false
        reviewCameraIDs = []
        reviewPhotos = []
        isInReview = false
        reviewReturnID = nil
        isSelfGrading = false
        // 区切りの直後の 1 枚と、区切りの結果の画面の材料(前の利用者のスキル名と数字を、サインインし直した後に出さない)。
        stepUp = nil
        goalReached = nil
        isGoalScreenPresented = false
        warmupPageID = nil
        isWarmupSheetPresented = false
        warmupPillDismissed = []
        shortcutRequest = nil
    }

    // MARK: - 読む

    /// 区切りの直後に決めた次の 1 枚(下の帯に、新しく使うスキルの名前を出す)。次のカードへ進んでも、そのカードの間は残す。
    private(set) var stepUp: TimelineStepUp?
    /// 区切りの画面の材料。この答案でカードのスキルが区切りに届いた時だけ入る。次の問題へ進むと消える。
    private(set) var goalReached: TimelineGoalReached?
    /// 区切りの画面を出しているか。
    private(set) var isGoalScreenPresented: Bool = false
    #if DEBUG
    private var didSeedDemoMarks: Bool = false
    #endif

    var current: TimelineCardRecord? { currentID.flatMap { machine.cards[$0] } }
    /// 今のカードをヒントありとして記録するか(やり方の確認を開いた)。
    var isAssisted: Bool { assisted }
    var lastAttempt: TimelineAttemptRecord? { lastAttemptID.flatMap { machine.attempts[$0] } }
    var answeredToday: Int { machine.answeredToday }

    /// 下の帯に出す次の 1 枚。答えた後は決めた 1 枚、答える前は手元の次のカード。
    var upcoming: TimelineCardRecord? {
        #if DEBUG
        // 表示の確かめ用: 次の問題がまだ無い状態(作っている途中など)にする。
        if Self.hidesUpcomingForLayoutCheck { return nil }
        #endif
        // iPhone のページの間: 同じページの次の番号(⑸ では次のページの ⑴ の見込み)。
        if usesPages, phase == .solving, let card = current, isPageCard(card) { return pageUpcoming(after: card) }
        if let decided { return decided.cardID.flatMap { machine.cards[$0] } }
        if let returnToID, current?.origin == "easier" { return machine.cards[returnToID] }
        // 戻った時の計算練習の間は、練習の後に戻るカード。
        if let warmupReturnID, current?.origin == TimelineWarmup.origin, let card = machine.cards[warmupReturnID] { return card }
        return machine.queue.first { $0.id != currentID }
    }

    #if DEBUG
    private static let hidesUpcomingForLayoutCheck: Bool = ProcessInfo.processInfo.arguments.contains("-timeline-no-upcoming")
    #endif

    /// 解いている間、どのスキルの問題かを伏せるカードか。定着したスキルだけのカード(不意打ちの確かめ)と、混ぜて出す復習の
    /// カードは、スキルの名前が見えると、どの解き方を使うかが分かってしまう。単元のチップと、上の帯の点(押すと知識グラフで
    /// スキルの名前が見える)を、解いている間は出さない。
    func hidesSkillIdentity(of card: TimelineCardRecord) -> Bool {
        return !card.skills.isEmpty && card.skills.allSatisfy { machine.skills[$0]?.status == "mastered" }
    }

    /// メモリ台帳を使うシミュレータのプレビューだけで見本を使う。
    var isReviewWalkthrough: Bool {
        #if DEBUG && targetEnvironment(simulator)
        SimulatorFixtures.previewScreen != nil && ProcessInfo.processInfo.environment["STRUIS_REVIEW_INTRO"] == "1"
        #else
        false
        #endif
    }

    #if DEBUG && targetEnvironment(simulator)
    private nonisolated static func addPreviewReview(to machine: inout TimelineMachine) -> String {
        machine.addReviewCard(prompt: "次の式を展開しなさい。", math: "2(x-2)^2-5", question: "",
                              answerKey: "2x^2-8x+3", skillIDs: ["quad.expand"], level: 2, note: "")
    }
    #endif

    func isReviewProblem(_ card: TimelineCardRecord) -> Bool {
        (card.origin == "review" && card.kind == "solve") || machine.surpriseSkill(of: card) != nil
    }

    func reviewSkillID(_ card: TimelineCardRecord) -> String? {
        guard isReviewProblem(card) else { return nil }
        return machine.surpriseSkill(of: card) ?? card.skills.first
    }

    func reviewWaterLevel(_ card: TimelineCardRecord) -> Double? {
        guard isReviewProblem(card) else { return nil }
        guard let id = reviewSkillID(card),
              let drop = machine.skillDropGraph(for: card)?.drops.first(where: { $0.id == id }) else { return 0 }
        let fill = TimelineSkillFill.level(drop.state)
        return (isReviewWalkthrough && id == "quad.expand" && fill == 0 ? TimelineSkillFill.clearedLevel : fill) * TimelineGoalResultScreen.fullLevel
    }

    func unitChip(for card: TimelineCardRecord) -> String? {
        // オンボーディングの計画の 1 枚目: 「二次方程式 1 / 6」。
        if card.payload["starter"]?.boolValue == true, let subunit = card.subunitId.flatMap({ workbook.subunits[$0] }), let unit = workbook.units[subunit.unitId] {
            let count = workbook.subunits.values.filter { $0.unitId == subunit.unitId }.count
            let index = workbook.orderedSubunits(unitID: subunit.unitId).firstIndex { $0.id == subunit.id } ?? 0
            return "\(unit.title) \(index + 1) / \(count)"
        }

        let unitID = card.unitId ?? card.subunitId.flatMap { workbook.subunits[$0]?.unitId } ?? card.skills.compactMap { machine.skills[$0].flatMap { TimelineGraphSchedule.unitID(of: $0, workbook: workbook) } }.first
        let unit = unitID.flatMap { workbook.units[$0]?.title } ?? card.payload["unit_title"]?.stringValue
        let skill = (reviewSkillID(card) ?? card.skills.first).flatMap { machine.skills[$0]?.name }
        return Self.chipLabel(unit: unit, skill: skill, typeName: card.typeName)
    }

    /// 札に出す文字。単元名とスキル名を「・」でつなぎ、どちらも無ければ型の名前を使う。
    /// スキル名や型の名前には `$y=a(x-p)^2+q$` のような式が入る。札は 1 行の文字なので、読める文字に直す(`$` や `^` をそのまま出さない)。
    nonisolated static func chipLabel(unit: String?, skill: String?, typeName: String) -> String? {
        let parts: [String] = [unit, skill].compactMap { $0 }.filter { !$0.isEmpty }
        let label: String = parts.isEmpty ? typeName : parts.joined(separator: "・")
        return label.isEmpty ? nil : MathPlainText.preview(label)
    }

    // MARK: - 解く範囲

    /// 固定している単元(単元ホームから消えていれば nil)。
    var pinnedUnit: WorkbookUnitRecord? {
        guard let scopeUnitID, let unit = workbook.units[scopeUnitID], unit.status != "archived" else { return nil }
        return unit
    }

    /// 範囲のシートに並べる単元(単元ホームと同じ順)と、科目の見出し。
    struct ScopeSection: Identifiable {
        let subject: String
        let units: [WorkbookUnitRecord]
        var id: String { subject }
    }

    var scopeSections: [ScopeSection] {
        var order: [String] = []
        var groups: [String: [WorkbookUnitRecord]] = [:]
        for unit in workbook.orderedUnits() {
            let subject = UnitCatalog.subjectFamily(forUnitTitle: unit.title) ?? "その他"
            if groups[subject] == nil { order.append(subject) }
            groups[subject, default: []].append(unit)
        }
        return order.map { ScopeSection(subject: $0, units: groups[$0] ?? []) }
    }

    /// 単元の小単元の合格(マスの並び用)。
    func subunitMarks(_ unitID: String) -> [Bool] {
        workbook.orderedSubunits(unitID: unitID).map { $0.status == "passed" }
    }

    /// 固定中に上の帯の下に出す、次に進める小単元と単元の進み。
    var pinnedFocus: (title: String, marks: [Bool])? {
        guard let unit = pinnedUnit else { return nil }
        let subunits = workbook.orderedSubunits(unitID: unit.id)
        guard !subunits.isEmpty else { return nil }
        let next = subunits.first { $0.status != "passed" } ?? subunits.last
        return (next?.title ?? unit.title, subunits.map { $0.status == "passed" })
    }

    /// 範囲を変える。固定した時は、手元に作り置いた範囲の外のカードを捨て、その単元の5枚を頼む
    /// (前の範囲で頼んでいた5枚は止めない: 届いた時に範囲の外の分を捨てる)。
    /// 解いている途中のカードが範囲の外なら、範囲の中の次のカードに替える。
    func setScope(_ unitID: String?) async {
        isScopeSheetPresented = false
        guard unitID != scopeUnitID else { return }
        scopeUnitID = unitID
        TimelineScope.unitID = unitID
        guard let unitID, workbook.units[unitID] != nil else {
            await requestBatch()
            return
        }
        // 前の範囲で頼んでいる途中の5枚は止めて閉じる(届くのを待つと、範囲の中の5枚を頼むのが1回分遅れる)。
        if await hasOwnPendingBatch(purpose: "cards") {
            let stale: [String] = ownPendingBatchIDs(purpose: "cards")
            awaitedBatchID = nil
            for id in stale { await turns.interrupt(targetID: id) }
            await commit { machine in
                for id in stale where machine.batches[id]?.status == "requested" { machine.failBatch(id: id, error: "interrupted") }
            }
        }
        let outsideCurrent: Bool = current.map { TimelineScope.isOutside($0, unitID: unitID, workbook: workbook, timeline: machine) } ?? false
        let replacesCurrent: Bool = outsideCurrent && phase == .solving
        await discardOutsideScope(keeping: replacesCurrent ? nil : currentID)
        // 結果の画面で決めておいた次の1枚(やさしくした問題を含む)・戻る先が範囲の外なら、決め直す
        // (「次へ」で範囲の中の作り置きから出す)。今の結果はそのまま残す。
        let isOutside: (String?) -> Bool = { [machine = self.machine, workbook = self.workbook] id in
            guard let card = id.flatMap({ machine.cards[$0] }) else { return false }
            return TimelineScope.isOutside(card, unitID: unitID, workbook: workbook, timeline: machine)
        }
        if isOutside(decided?.cardID) { decided?.cardID = nil }
        if isOutside(returnToID) { returnToID = nil }
        if isOutside(warmupReturnID) { warmupReturnID = nil }
        if replacesCurrent {
            if let id = currentID { await commit { machine in machine.discard(ids: [id]) } }
            badge = nil
            show(machine.queue.first?.id)
        }
        // 5枚を先に頼む(グラフの依頼より前に枠に並べる)。その単元のグラフがまだ無ければ、続けて作る。
        await requestBatch(force: true)
        await ensureGraphWork(units: [unitID])
    }

    /// 作り置きのうち、固定した範囲の外のカードを捨てる(届いたばかりの5枚も、ここで絞る)。
    private func discardOutsideScope(keeping keep: String?) async {
        guard let unit = pinnedUnit else { return }
        let outside: [String] = machine.queue.filter { $0.id != keep && TimelineScope.isOutside($0, unitID: unit.id, workbook: workbook, timeline: machine) }.map(\.id)
        guard !outside.isEmpty else { return }
        await commit { machine in machine.discard(ids: outside) }
    }

    /// 画面に出すスキル名。名前に入っている式は、読める文字に直す。
    func skillName(_ id: String) -> String { MathPlainText.preview(machine.skills[id]?.name ?? (id.split(separator: ".").last.map(String.init) ?? id)) }
    func solvedToday(_ id: String) -> Int { machine.solvedToday(skill: id) }
    func isNewSkill(_ id: String) -> Bool { machine.isNewSkill(id) }

    /// 「さっきの続き」の前のカードの解答(系列のバーの ○)。
    func chainSolved(_ card: TimelineCardRecord) -> Int {
        guard let chainID = TimelineRules.chainID(card) else { return 0 }
        return machine.chainMembers(chainID).filter { member in machine.attempts(cardID: member.id).contains { $0.verdict == "correct" } }.count
    }

    /// 結果の画面で難しさを明かす言葉(モデルが生徒に合わせて書いたもの)。正解の時だけ。
    var revealText: String? {
        guard lastAttempt?.verdict == "correct", let text = current?.payload["reveal"]?.stringValue, !text.isEmpty else { return nil }
        return text
    }

    /// 単元の進み(「4 / 5」と、あと 1 のとき「階段 あと 1」)。単元ホームの進みの数字をそのまま出す。
    func unitProgress(for card: TimelineCardRecord) -> (title: String, passed: Int, total: Int)? {
        let unitID = card.unitId ?? card.subunitId.flatMap { workbook.subunits[$0]?.unitId } ?? card.skills.compactMap { machine.skills[$0].flatMap { TimelineGraphSchedule.unitID(of: $0, workbook: workbook) } }.first
        guard let unitID, let unit = workbook.units[unitID] else { return nil }
        let subunits = workbook.orderedSubunits(unitID: unitID)
        guard !subunits.isEmpty else { return nil }
        return (unit.title, subunits.filter { $0.status == "passed" }.count, subunits.count)
    }

    /// やめようとした時のシート: 今日の問題数と時間、次の1問、その手順のうち済んでいる数。
    var stopSummary: (count: Int, minutes: Int, next: TimelineCardRecord?, done: Int, total: Int) {
        let minutes = machine.firstAnswerToday.map { Int(Date().timeIntervalSince($0) / 60) } ?? 0
        let next = upcoming ?? current
        let skills = next?.skills ?? []
        let done = skills.filter { machine.skills[$0]?.status == "mastered" || machine.skills[$0]?.status == "assumed" || machine.solvedToday(skill: $0) > 0 }.count
        return (machine.answeredToday, minutes, next, done, skills.count)
    }

    // MARK: - 赤ペン

    /// 赤ペンを入れている最中か。

    /// 書く面から送った答案(この端末で書いたものだけ)。
    func inkAnswer(_ attemptID: String) -> TimelineInkAnswer? { inkAnswers[attemptID] }

    /// 答案の赤ペンを、書く面の紙の座標に置いたもの。書く面から送っていない答案・赤ペンの無い答案は空。
    func redPen(_ attemptID: String) -> [TimelineRedPen.Placed] {
        guard let answer = inkAnswers[attemptID], let attempt = machine.attempts[attemptID] else { return [] }
        return TimelineRedPen.place(TimelineMachine.redPenMarks(attempt), answer: answer)
    }

    /// 通し番号(左下の「No. 21」)。
    var problemNumber: Int { machine.attempts.values.filter { $0.verdict != "skipped" }.count + (phase == .result ? 0 : 1) }

    /// 2日続けて同じ所で止まった(質問へ誘導する)。
    func isStuck(_ card: TimelineCardRecord) -> Bool {
        !TimelineRules.stuckTwoDays(results: machine.skillResults, today: machine.today).isDisjoint(with: card.skills)
    }

    /// 質問を始める時に渡す、その手順の直近の答案(すべて)。
    func recentAnswers(for card: TimelineCardRecord) -> String {
        let attempts = machine.orderedAttempts.filter { attempt in
            attempt.verdict == "correct" || attempt.verdict == "wrong" ? !(machine.cards[attempt.cardId]?.skills ?? []).allSatisfy { !card.skills.contains($0) } : false
        }.suffix(6)
        return attempts.compactMap { attempt -> String? in
            guard let past = machine.cards[attempt.cardId] else { return nil }
            let errors = TimelineMachine.errorEntries(attempt).compactMap { error -> String? in
                let wrote = error["wrote"]?.stringValue ?? "", correct = error["correct"]?.stringValue ?? "", detail = error["detail"]?.stringValue ?? ""
                return [wrote.isEmpty ? nil : "書いたもの: \(wrote)", correct.isEmpty ? nil : "正しくは: \(correct)", detail.isEmpty ? nil : detail].compactMap { $0 }.joined(separator: " / ")
            }
            let day = TimelineRules.day(attempt.createdAt) ?? ""
            return "- \(day) \(TimelineCards.problemLine(prompt: past.prompt, math: past.math)) \(past.question) → \(attempt.verdict == "correct" ? "○" : "×")" + (errors.isEmpty ? "" : "(" + errors.joined(separator: "; ") + ")")
        }.joined(separator: "\n")
    }

    // MARK: - 始める

    /// 起動したらすぐ出す。1枚目は手元から選び、AI を呼ばない。出すと同時に、その日の最初の5枚を頼む。
    func start() async {
        #if DEBUG
        // シミュレータの確かめ用の状態(`-timeline-warmup-demo`)は、起動の準備が台帳に入れ終わってから読む。
        if ProcessInfo.processInfo.arguments.contains("-timeline-warmup-demo") {
            for _ in 0..<100 where (try? drillTemplates.template(for: "demo.exp")) == nil { try? await Task.sleep(for: .milliseconds(100)) }
        }
        #endif
        await reload()
        guard !started else { return }
        started = true
        let today = machine.today
        // 離れていた時間は、カードを出す(出した時刻が書き換わる)前に測る。
        let lastActivity: Date? = machine.lastActivityAt.flatMap(LedgerClock.parse)
        let resume = TimelineRules.resumeCard(cards: Array(machine.cards.values), attempts: machine.orderedAttempts, today: today)
        // 採点の途中でアプリが閉じても、この端末の答案のカードは捨てない。
        // iCloud で届いた別の端末の「採点中」は戻さない(戻すと、働いているターンがこちらに無いので失敗にしてしまい、
        // 向こうの採点結果が届かなくなる)。
        let pendingGrading = await localGradingAttempt()
        let keep = Set([resume?.id, pendingGrading?.cardId].compactMap { $0 })
        let past = pastSolved()
        let usesPages = self.usesPages
        await commit { machine in
            machine.markLegacyExpansion()
            // 前の日のウォームアップで撮っていないものは捨てる。iPad で開いた時は、途中のページを閉じる(残りはふつうのキューに戻る)。
            machine.discardStaleWarmups()
            if !usesPages, let page = machine.openPage, page.status == "open" { machine.closePage(pageID: page.id) }
            machine.discardStale(keep: keep)
            // 速攻は 2026-12-14 に外した: 手元に残っている速攻の問題は捨てる(台帳の記録は残す)。
            machine.discard(ids: machine.rapidCards.map(\.id))
            if resume == nil, machine.historyCards.isEmpty {
                for item in past { machine.insertHistory(prompt: item.prompt, answerKey: item.answerKey, subunitID: item.subunitID, unitTitle: item.unit, solvedAt: item.at) }
            }
        }
        // iPhone のページの途中で閉じた: 解いていた番号・採点中・結果の画面に戻す。
        if usesPages, await resumePage() {
            // 途中のページに戻した時も、しばらく離れていたらウォームアップを出す(ほかの戻り方と同じ判定)。
            if let last = lastActivity {
                await warmupOnReturn(awaySeconds: Date().timeIntervalSince(last), midCard: phase == .solving, launch: true)
            }
            await ensureGraphWork()
            await ensurePlanWork()
            await requestBatch()
            return
        }
        // 採点の途中で閉じた: その答案の採点画面に戻す。結果がもう届いていれば、結果の画面へ進む。
        if let pending = pendingGrading, pending.pageId == nil, machine.cards[pending.cardId] != nil {
            currentID = pending.cardId
            lastAttemptID = pending.id
            assisted = assistedIDs.contains(pending.cardId)
            phase = .grading(pending.id)
            if machine.attempts[pending.id]?.verdict != "grading" {
                await reload()
                return
            }
            if let last = lastActivity {
                await warmupOnReturn(awaySeconds: Date().timeIntervalSince(last), midCard: false, launch: true)
            }
            await ensureGraphWork()
            await ensurePlanWork()
            await requestBatch()
            await settleGradingIfAbandoned(pending.id)
            return
        }
        // 解く範囲を固定していれば、1枚目もその範囲から選ぶ(固定した時に捨てた昨日の続きを、起動で戻さない)。
        let pinnedID: String? = pinnedUnit?.id
        let inScope: (String) -> Bool = { [machine = self.machine, workbook = self.workbook] id in
            guard let pinnedID, let card = machine.cards[id] else { return true }
            return !TimelineScope.isOutside(card, unitID: pinnedID, workbook: workbook, timeline: machine)
        }
        var first = TimelineRules.firstCard(cards: Array(machine.cards.values), attempts: machine.orderedAttempts, history: machine.historyCards, today: today)
        switch first {
        case .resume(let id), .history(let id):
            if !inScope(id) { first = .guide }
        case .guide:
            break
        }
        // 前の起動で出したまま答えていないカードがあれば、それから。
        // 練習(#155)だけはそのまま戻さない(練習の回は起動をまたがない)。もう出さない種類(`Kind.isRetired`。前の版で出した
        // タップで答えるカード)も戻さない(更新した直後に、外したカードが出ていた)。
        var resumedShown = false
        if let shown = machine.cards.values.filter({ $0.status == "shown" && TimelineRules.day($0.updatedAt) == today && $0.origin != "history" && $0.origin != TimelineWarmup.origin
            && !TimelineCards.Kind.isRetired($0.kind) && inScope($0.id) }).max(by: { $0.updatedAt < $1.updatedAt }) {
            resumedShown = true
            show(shown.id)
        } else {
            switch first {
            case .resume(let id):
                badge = .resume
                await commit { machine in
                    if var card = machine.cards[id], card.status == "discarded" {
                        card.status = "unused"
                        machine.put("timeline.card_resumed", card)
                    }
                }
                show(id)
            case .history(let id):
                let solved = machine.cards[id]?.payload["solved_at"]?.stringValue.flatMap { TimelineRules.day($0) }
                badge = .history(daysAgo: solved.flatMap { TimelineRules.daysBetween($0, today) } ?? 1)
                show(id)
            case .guide:
                if let next = machine.queue.first(where: { inScope($0.id) }) { show(next.id) } else { phase = workbook.units.isEmpty ? .guide : .waiting }
            }
        }
        // 前に手を動かしてから 5 分以上たって開いた: 戻った時の計算練習(#155)。前の起動で解いている途中だった問題は、
        // 30 分未満なら答えを送った後に、それ以上なら先に練習を出す。
        if let last = lastActivity {
            await warmupOnReturn(awaySeconds: Date().timeIntervalSince(last), midCard: resumedShown, launch: true)
        }
        #if DEBUG
        // 自分で丸付け(iPhone)の見た目の確かめ(`-self-grade-demo`)。AI を呼ばずに、決めた状態で止める。
        if ProcessInfo.processInfo.arguments.contains("-self-grade-demo") {
            await applySelfGradeDemo()
            return
        }
        // 区切りの結果の画面の確かめ(`STRUIS_GOAL_PREVIEW=cleared` で先へ進んでよい(半分まで)、`settled` で定着(半分から満ちる))。
        if let preview = ProcessInfo.processInfo.environment["STRUIS_GOAL_PREVIEW"], let goal = Self.goalPreview(settled: preview == "settled") {
            show(current?.id ?? machine.queue.first?.id)
            goalReached = goal
            isGoalScreenPresented = true
            return
        }
        // 解き方のステップの確かめ(`-timeline-shortcut-demo`、`-timeline-shortcut-from-result` で最後のボタンを結果の画面から来た時の形に)。
        if ProcessInfo.processInfo.arguments.contains("-timeline-shortcut-demo"), machine.cards["shortcut-demo"] != nil {
            let fromResult = ProcessInfo.processInfo.arguments.contains("-timeline-shortcut-from-result")
            show("shortcut-demo")
            shortcutRequest = TimelineShortcutRequest(cardID: "shortcut-demo", source: fromResult ? .result : .later)
            return
        }
        #endif
        // タイムラインを開いた時: グラフを頼むか決める。
        await ensureGraphWork()
        await ensurePlanWork()
        await requestBatch()
    }

    /// 単元ホームで前に解けた問題(新しい順に3つ)。
    private struct PastProblem: Sendable {
        var prompt: String
        var answerKey: String
        var subunitID: String?
        var unit: String
        var at: String
    }

    private func pastSolved() -> [PastProblem] {
        var seen: Set<String> = []
        return workbook.attempts.values.filter { $0.verdict == "correct" }.sorted { $0.createdAt > $1.createdAt }.compactMap { attempt in
            guard let problem = workbook.problems[attempt.problemId], problem.source != "timeline", seen.insert(problem.id).inserted else { return nil }
            let unit = workbook.subunits[problem.subunitId].flatMap { workbook.units[$0.unitId]?.title } ?? ""
            return PastProblem(prompt: problem.prompt, answerKey: problem.answerKey, subunitID: problem.subunitId, unit: unit, at: attempt.createdAt)
        }.prefix(3).map { $0 }
    }

    // MARK: - 自分で丸付け(iPhone)

    // ○× は端末の中で採点したカードと同じ形で記録に書く(`TimelineMachine.recordSelfGrade`)。見直し待ちは項目として持たず、
    // 同期で届いた記録から毎回数え直す(`TimelineRules.reviewPending`)ので、iPhone で付けた × は iPad でも見直せる。

    /// 答えを見せている(今のカードだけ。カードが替わったら閉じる)。
    var isAnswerRevealed = false
    /// 見直しのカード(違った問題を撮ってもらう 1 枚)を出している。
    var isReviewCardPresented = false
    /// 見直しのカメラを出している。
    var isReviewCameraPresented = false
    /// 見直しのカメラで撮る順のカード(カメラを開いた時に決める。撮っている間に同期で増えても順がずれないように)。
    private(set) var reviewCameraIDs: [String] = []
    /// 見直しで撮った写真のうち、まだ採点に回していない分(1問ずつ今の採点に回し、結果の画面を順に出す)。
    private var reviewPhotos: [(cardID: String, photo: Data)] = []
    /// 見直しの途中(結果の「次へ」で、次の見直しの問題へ進む)。
    private(set) var isInReview = false
    /// ○× を書いている途中(2度押しを受けない)。
    private(set) var isSelfGrading = false
    /// 見直しの前に解いていたカード(見直しが終わったら戻る。書きかけの答えは画面の側が預かって書き戻す)。
    private(set) var reviewReturnID: String?

    /// 自分で丸付けできるカード: 解く問題で、正しい答えを持っている。続けて解く計算(rapid)と戻った時の練習は、今の流れのまま。
    func canSelfGrade(_ card: TimelineCardRecord) -> Bool {
        guard card.kind == "solve", card.origin != "rapid", card.origin != TimelineWarmup.origin, !isInReview else { return false }
        // iPhone のページの間は自分で丸付けしない(5 問をまとめて撮って採点する。2026-12-14)。
        guard !usesPages else { return false }
        return !answerText(card).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 見せる答え(答えの欄の書き方。無ければ計算機向けの式)。
    func answerText(_ card: TimelineCardRecord) -> String {
        card.answerKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? card.answerExpr : card.answerKey
    }

    func revealAnswer() {
        isAnswerRevealed = true
    }

    /// ○ 合ってた / × 違った。
    func selfGrade(correct: Bool) async {
        // 2度押し: 書き終える前に押された 2 回目は受けない(同じ答えを 2 回記録しない)。
        guard !isSelfGrading, let card = current, phase == .solving, isAnswerRevealed, canSelfGrade(card) else { return }
        isSelfGrading = true
        defer { isSelfGrading = false }
        let seconds = elapsed
        let assisted = self.assisted
        guard let id = await commitSelfGrade(cardID: card.id, correct: correct, seconds: seconds, assisted: assisted) else { return }
        isAnswerRevealed = false
        lastAttemptID = id
        phase = .result
        if correct {
            await decide()
        } else {
            // 自分で付けた × は、なぜ違ったかがまだ分からない: やさしい版は挟まず、予定どおり次の問題へ。
            // 見直しで撮って採点した結果が出てから、次の問題選びに反映する。
            decided = await warmupBefore(TimelineRules.Next(cardID: machine.queue.first { $0.id != card.id }?.id))
        }
        await goNext()
    }

    /// 見直し待ちのカード(付けた順)。
    var reviewPendingIDs: [String] {
        TimelineRules.reviewPending(machine.orderedAttempts).map(\.cardId)
    }

    var reviewCards: [TimelineCardRecord] {
        reviewPendingIDs.compactMap { machine.cards[$0] }
    }

    /// 見直しのカメラで撮る順のカード。
    var reviewCameraCards: [TimelineCardRecord] {
        reviewCameraIDs.compactMap { machine.cards[$0] }
    }

    /// 見直しのチップ: 5 問の区切りを待たずに見直しへ。
    func openReview() {
        guard !reviewPendingIDs.isEmpty, !isInReview else { return }
        isReviewCardPresented = true
    }

    /// 「あとで」: 何も保存しない。次の区切りでまた出る。
    func postponeReview() {
        isReviewCardPresented = false
    }

    func openReviewCamera() {
        reviewCameraIDs = reviewPendingIDs
        guard !reviewCameraIDs.isEmpty else { return }
        isReviewCameraPresented = true
    }

    /// 見直しの写真を撮り終えた: 1問ずつ今の採点に回し、結果の画面(解説)を順に出す。
    func finishReview(photos: [Data]) async {
        isReviewCameraPresented = false
        isReviewCardPresented = false
        reviewPhotos = zip(reviewCameraIDs, photos).map { (cardID: $0.0, photo: $0.1) }
        reviewCameraIDs = []
        guard !reviewPhotos.isEmpty else { return }
        reviewReturnID = phase == .solving ? currentID : nil
        // 戻った時に、見直しの前に解いていた時間から続ける(戻った時の練習で中断した時と同じ)。
        if let returnID = reviewReturnID { suspendedSeconds[returnID] = elapsed }
        isInReview = true
        _ = await nextReviewItem()
    }

    /// 次の見直しの問題を採点に回す。残っていなければ false。
    private func nextReviewItem() async -> Bool {
        while !reviewPhotos.isEmpty {
            let item = reviewPhotos.removeFirst()
            guard machine.cards[item.cardID] != nil else { continue }
            // 写真を撮った時間ではなく、自分で丸付けした時の解いた時間とヒントの有無で採点に回す(解く時間の記録と習熟の判定を歪めない)。
            let original: TimelineAttemptRecord? = machine.attempts(cardID: item.cardID).last { TimelineRules.isSelfGraded($0) }
            currentID = item.cardID
            isAnswerRevealed = false
            lastAttemptID = nil
            decided = nil
            assisted = original?.assisted ?? false
            cardStartedAt = ActiveClock.shared.now - (original?.seconds ?? 0)
            phase = .solving
            await submit(image: item.photo)
            return true
        }
        return false
    }

    /// 見直しの結果の「次へ」: 次の見直しの問題へ。全部終わったら、見直しの前に解いていたカードに戻る。
    private func continueReview() async {
        if await nextReviewItem() { return }
        isInReview = false
        let back = reviewReturnID.flatMap { id in machine.cards[id]?.status == "shown" ? id : nil }
        reviewReturnID = nil
        show(back ?? decided?.cardID ?? machine.queue.first?.id)
    }

    #if DEBUG
    /// `-self-grade-state <revealed|pending|review|camera>` の状態にする(`-self-grade-demo` の台帳の上で)。
    /// 見直し待ちは、本物と同じく自分で付けた × の記録を書いて作る。
    private func applySelfGradeDemo() async {
        let arguments = ProcessInfo.processInfo.arguments
        let state: String = arguments.firstIndex(of: "-self-grade-state").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } ?? ""
        func wrong(_ ids: [String]) async {
            let pending = Set(reviewPendingIDs)
            for id in ids where !pending.contains(id) {
                await commit { machine in machine.recordSelfGrade(cardID: id, correct: false, seconds: 40, assisted: false) }
            }
        }
        switch state {
        case "revealed":
            isAnswerRevealed = true
        case "pending":
            await wrong(["sg-done"])
        case "review":
            await wrong(["sg-earlier", "sg-done"])
            isReviewCardPresented = true
        case "camera":
            await wrong(["sg-earlier", "sg-done"])
            isReviewCardPresented = true
            openReviewCamera()
        default:
            break
        }
    }
    #endif

    // MARK: - 解く

    func show(_ id: String?) {
        // 利用枠を使い切ったら、新しいカードは出さない(前の起動で出したまま解いている途中のカードは出す)。
        // 手元が空で単元も無い時は、使い始めの案内のまま。
        let resuming: Bool = id.flatMap { machine.cards[$0] }?.status == "shown"
        let guide: Bool = id == nil && workbook.units.isEmpty && machine.cards.isEmpty
        if id == nil || id != currentID, !resuming, !guide, let denial = newWorkDenial() {
            stopForUsage(denial)
            return
        }
        guard let id, let card = machine.cards[id] else {
            currentID = nil
            phase = workbook.units.isEmpty && machine.cards.isEmpty ? .guide : .waiting
            Task { await requestBatch() }
            return
        }
        if badge != nil, currentID != nil, currentID != id { badge = nil }
        if currentID != id { isAnswerRevealed = false }
        currentID = id
        lastAttemptID = nil
        decided = nil
        assisted = assistedIDs.contains(id)
        cardStartedAt = ActiveClock.shared.now - (suspendedSeconds.removeValue(forKey: id) ?? 0)
        phase = .solving
        let opensPage: Bool = isPageCard(card) && page == nil
        Task {
            await commit { machine in
                machine.markShown(id)
                // iPhone: ページの ⑴ を出した。前のページの「あとで」が待っていれば、このページの ⑸ に戻す。
                if opensPage, machine.openPage == nil {
                    let back = TimelinePageRules.pendingReturns(pages: machine.orderedPages, usable: { machine.isUsableForPage($0) }).first { $0 != id }
                    machine.openPage(returnCardID: back, priorityIDs: [])
                }
            }
            // グラフは頼まない(開いた時・単元ができた時・採点結果を反映した時だけ)。5枚は4枚目で頼む。
            await requestBatch()
        }
    }

    private var elapsed: Double { max(0, ActiveClock.shared.now - cardStartedAt) }

    private func stopForUsage(_ denial: UsageDenial) {
        timelineLog.notice("usage limit: no new card (\(denial.rawValue, privacy: .public))")
        if phase != .limitReached(denial) { limitPrompt = UsageLimitPrompt(denial: denial) }
        currentID = nil
        lastAttemptID = nil
        decided = nil
        badge = nil
        phase = .limitReached(denial)
    }

    /// 止まった画面のボタン: 案内のシートをもう一度出す。
    func openUsageLimit() {
        guard case .limitReached(let denial) = phase else { return }
        limitPrompt = UsageLimitPrompt(denial: denial)
    }

    /// 利用枠で止まっている時に、もう一度確かめる(前面に戻った時・案内を閉じた時・使用額かプランが変わった時)。続けられるなら手元のカードから。
    func recheckUsage() {
        guard case .limitReached(let previous) = phase else { return }
        if let denial = newWorkDenial() {
            if denial != previous { phase = .limitReached(denial) }
            return
        }
        phase = .waiting
        show(machine.queue.first?.id)
    }

    /// 撮った・指で書いた答案を送る(採点は裏で走る)。
    func submit(image data: Data, ink: TimelineInkAnswer? = nil) async {
        guard let card = current else { return }
        let seconds = elapsed
        do {
            // 書く面の答案は名前で分ける(採点に赤ペンの場所も頼むため)。
            let relative = (ink == nil ? "timeline-" : TimelineTurns.inkCapturePrefix) + "\(LedgerID.make()).jpg"
            try StruisPaths.prepare()
            try data.write(to: StruisPaths.captures.appendingPathComponent(relative), options: .atomic)
            let assisted = self.assisted
            let attemptID = try await ledger.commit { db in
                var machine = try TimelineMachine(loading: db)
                let id = machine.recordCapture(cardID: card.id, capturePath: relative, seconds: seconds, assisted: assisted)
                return (machine.events, id)
            }
            lastAttemptID = attemptID
            inkAnswers = ink.map { [attemptID: $0] } ?? [:]
            // 撮り直して送った: 前の答案への「撮り直してください」は消す。
            actionError = nil
            phase = .grading(attemptID)
            await reload()
            // 正しい答えの式があるふつうの問題は、まず答えだけを読む(一致すれば途中を読まずに ○。#101)。
            await turns.startTimeline(kind: TimelineTurns.firstGradingKind(for: card), targetID: attemptID)
        } catch {
            timelineLog.error("timeline capture failed: \(String(describing: error), privacy: .public)")
            actionError = "答案を保存できませんでした。もう一度送ってください。"
        }
    }

    /// 見直しが入れた問い・お知らせに答えた(正誤は無い)。問いの答えは、すぐ見直しに回す。
    func respond(choice: Int?) async {
        guard let card = current else { return }
        let seconds = elapsed
        let id = await commitValue { machine in machine.recordResponse(cardID: card.id, choice: choice, seconds: seconds) }
        if card.kind == TimelineCards.Kind.ask.rawValue, let id { await turns.startTimeline(kind: .timelineReview, targetID: id, prefetch: true) }
        decided = nil
        show(machine.queue.first?.id)
    }

    /// 結果の画面の「質問」から、判定に納得できないと伝える。その答案を見直しに回す。
    /// 判定に納得できない: 答案を見直しに回す。`attemptID` を渡さなければ、今の結果の答案(iPhone のページでは結果の行の答案を渡す)。
    /// `images` は添えた画像(JPEG)。答案の写真と同じ所に置き、見直しの依頼に付ける。
    func dispute(_ text: String, images: [Data] = [], attemptID given: String? = nil) async {
        guard let attemptID = given ?? lastAttempt?.id else { return }
        var paths: [String] = []
        if !images.isEmpty {
            try? StruisPaths.prepare()
            for data in images {
                let relative = "timeline-dispute-\(LedgerID.make()).jpg"
                if (try? data.write(to: StruisPaths.captures.appendingPathComponent(relative), options: .atomic)) != nil { paths.append(relative) }
            }
        }
        await commit { machine in machine.recordDispute(attemptID: attemptID, text: text, imagePaths: paths) }
        await turns.startTimeline(kind: .timelineReview, targetID: attemptID, prefetch: true)
    }

    /// タップ・ドラッグ・払うのカード(端末の中で採点する)。
    func answer(_ value: LedgerJSON) async {
        guard let card = current else { return }
        let correct = TimelineCards.grade(card, answer: value)
        let seconds = elapsed
        let id = await commitValue { machine in machine.recordInteractive(cardID: card.id, correct: correct, seconds: seconds, answer: value) }
        lastAttemptID = id
        phase = .result
        await decide()
    }

    /// 飛ばす: 画面の上に理由の2択を出し(押さなくても消える)、同じ続きに属さない別の形へ。
    func skip() async {
        guard let card = current, phase == .solving else { return }
        if isPageCard(card) {
            await postponeInPage()
            return
        }
        let seconds = elapsed
        guard let attemptID = await commitValue({ machine in machine.recordSkip(cardID: card.id, seconds: seconds) }) else { return }
        lastAttemptID = attemptID
        // iPhone のページの間は、飛ばした理由の帯を出さない(2026-12-14)。
        if !usesPages { showSkipBanner(attemptID) }
        if let session = machine.warmupSession(of: card) {
            // 練習を飛ばした: 練習はそこで終えて元に戻る。
            decided = await finishWarmup(session: session)
            await goNext()
            return
        }
        let next = TimelineRules.next(after: card, outcome: .skipped, queue: machine.queue, rapid: [], wrongBefore: false)
        if !next.discardIDs.isEmpty {
            let ids = next.discardIDs
            await commit { machine in machine.discard(ids: ids) }
        }
        decided = await warmupBefore(next)
        // 2回続けて飛ばしても2択カード(速攻・さわるだけ・続き)は出さない。続けて飛ばした時は、易しい版・前提の段1・
        // 同じスキルで1日3回 × の時の部品の問題・戻った時の計算練習(#155)で十分に続けられ、2択カードは流れを止めるだけだった。
        // 2択カードの画面と判定(`TimelineRules.dipAfterAnswer`・`openDip`)は残してある。
        await goNext()
    }

    func setSkipReason(_ reason: String) async {
        guard let id = skipBannerAttemptID else { return }
        await commit { machine in machine.setSkipReason(attemptID: id, reason: reason) }
        skipBannerAttemptID = nil
    }

    private func showSkipBanner(_ attemptID: String) {
        skipBannerAttemptID = attemptID
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation { self?.skipBannerAttemptID = nil }
        }
    }

    /// 区切りの直後の次の 1 枚を出すか。既定で出す(`-timeline-step-up NO` で出さない)。
    static var isStepUpEnabled: Bool { TimelineRules.isStepUpEnabled }
    /// 区切りの結果の画面(「どのくらい終わったか」)を出すか。既定で出す(`-timeline-goal-screen NO` で出さない)。
    /// iPhone は全画面、iPad はタイムラインの上のカード。
    static var isGoalScreenEnabled: Bool {
        UserDefaults.standard.object(forKey: "timeline-goal-screen") == nil ? true : UserDefaults.standard.bool(forKey: "timeline-goal-screen")
    }

    #if DEBUG
    /// 区切りの結果の画面の確かめ用の材料。知識グラフの定着した粒は、復習の ○ の回数 0〜3 で濃さを見比べられるようにする。
    static func goalPreview(settled: Bool) -> TimelineGoalReached? {
        let focus = "preview.focus"
        let name = "対称な区間での偶関数・奇関数の積分"
        func drop(_ id: String, _ label: String, _ state: TimelineSkillDropState, layer: Int, row: Int, reviews: Int = 0) -> TimelineSkillDrop {
            TimelineSkillDrop(id: id, name: label, state: state, isFocus: id == focus, layer: layer, row: row, reviews: reviews)
        }
        let before: TimelineSkillDropState = settled ? .waiting : .open(0.675)
        let graph: [TimelineSkillDrop] = [
            drop("p.a", "定積分の計算", .settled, layer: 0, row: 0, reviews: 3),
            drop("p.b", "偶関数・奇関数", .settled, layer: 0, row: 1, reviews: 1),
            drop("p.c", "積分の線形性", .settled, layer: 1, row: 0, reviews: 0),
            drop(focus, name, before, layer: 1, row: 1),
            drop("p.d", "周期 2π のフーリエ係数", .waiting, layer: 2, row: 0),
            drop("p.e", "フーリエ級数の収束", .open(0.45), layer: 2, row: 1),
            drop("p.f", "パーセバルの等式", .closed, layer: 3, row: 0),
        ]
        let links: [TimelineSkillDropLink] = [
            .init(from: "p.a", to: "p.c"), .init(from: "p.b", to: focus), .init(from: "p.a", to: focus),
            .init(from: focus, to: "p.d"), .init(from: "p.c", to: "p.d"), .init(from: "p.d", to: "p.e"), .init(from: "p.e", to: "p.f"),
        ]
        var unit: [TimelineSkillDrop] = graph.map { $0.id == focus ? drop(focus, name, settled ? .settled : .waiting, layer: 1, row: 1) : $0 }
        for index in 0..<33 { unit.append(drop("p.rest\(index)", "スキル \(index)", .closed, layer: 4 + index / 8, row: index % 8)) }
        return TimelineGoalReached(
            kind: settled ? .settled : .cleared, skillID: focus, skillName: name,
            dots: settled ? [.correct] : [.correct, .correct, .wrong, .correct, .correct],
            solvedCount: settled ? 6 : 5, seconds: settled ? 512 : 439, dayCount: settled ? 3 : 2, unit: unit,
            graph: TimelineSkillDropGraph(drops: graph, links: links, caption: nil)
        )
    }
    #endif

    #if DEBUG
    /// 画面の確かめ用(`STRUIS_MOCK_TIMELINE_SEED_MARKS=スキルのID:個数`、または `スキルのID:oxoo` のような ○× の並び): きのうの
    /// 答案をスキルに付けて、区切りの直前の状態を作る。
    private func seedMarksForDemoIfNeeded() async {
        guard !didSeedDemoMarks, let text: String = ProcessInfo.processInfo.environment["STRUIS_MOCK_TIMELINE_SEED_MARKS"] else { return }
        didSeedDemoMarks = true
        let parts: [Substring] = text.split(separator: ":")
        guard parts.count == 2, let cardID: String = machine.queue.last?.id ?? current?.id else { return }
        let marks: [Bool] = Int(parts[1]).map { Array(repeating: true, count: $0) } ?? parts[1].map { $0 == "o" }
        let skillID: String = String(parts[0])
        await commit { machine in machine.seedMarks(skillID: skillID, marks: marks, cardID: cardID) }
    }
    #endif

    /// 採点の結果が出た後、次の 1 枚を決める(AI を待たない)。カードは解いて撮る問題だけで(`TimelineCards.Kind.isRetired`)、どの問題にするかは、今日の記録を
    /// 読んだモデルが5枚の中で決める(アプリの決まりで差し込まない)。
    private func decide() async {
        #if DEBUG
        await seedMarksForDemoIfNeeded()
        #endif
        guard let card = current, let attempt = lastAttempt else { return }
        if let session = machine.warmupSession(of: card) {
            await decideWarmup(after: card, session: session)
            return
        }
        let outcome: TimelineRules.Outcome
        switch attempt.verdict {
        case "correct": outcome = .correct
        case "wrong": outcome = .wrong
        default: return
        }
        let base = card.easierOf.flatMap { machine.cards[$0] }
        var initial = TimelineRules.next(after: card, outcome: outcome, queue: machine.queue.filter { $0.id != card.id }, rapid: [],
                                         wrongBefore: card.origin == "easier", base: base)
        // 区切りの直後の次の 1 枚(`-timeline-step-up NO` の時は出さない): この答案でスキルが通ったら、手元のカードから、
        // 通ったスキルを使って新しいスキルが要る問題を次に出し、通ったスキルだけの問題は外す。
        stepUp = nil
        if Self.isStepUpEnabled, outcome == .correct, card.origin != "easier", let step: TimelineStepUp = machine.stepUp(after: card, attemptID: attempt.id) {
            initial.cardID = step.cardID
            initial.requestBatch = false
            initial.discardIDs += step.discardIDs
            stepUp = step
        }
        // 区切りの結果の画面(`-timeline-goal-screen NO` の時は出さない): この答案でカードのスキルが区切りに届いていれば、
        // 「次へ」で次の問題へ進む前に、どのくらい終わったかを全画面で 1 回見せる。
        goalReached = nil
        isGoalScreenPresented = false
        if Self.isGoalScreenEnabled, outcome == .correct {
            goalReached = machine.goalReached(by: attempt.id, card: card)
        }
        let returnTo = returnToID
        let next = await commitValue { machine -> TimelineRules.Next in
            var next = initial
            // 1回目の × では下りない: 同じ点を数値だけ変えた問題があればそれを次に出す。数値を変えた問題も × なら、やさしくした問題。
            if let baseID = next.makeEasierOf { next.cardID = machine.makeEasier(of: baseID, preferVariant: card.origin == "batch") }
            // やり方の確認の後の「同じ形」を解いた: 元の問題に戻る。
            if outcome == .correct, card.origin == "easier", let returnTo { next.cardID = returnTo }
            if !next.discardIDs.isEmpty { machine.discard(ids: next.discardIDs) }
            return next
        } ?? initial
        if card.origin == "easier", returnTo != nil, outcome == .correct { returnToID = nil }
        decided = await warmupBefore(next)
        authorWarmupTemplateIfNeeded()
    }

    /// 結果の画面の「次へ」・下の帯を上に送る。
    func goNext() async {
        if case .pageResult = phase {
            await finishPage()
            return
        }
        if phase == .solving, let card = current, isPageCard(card) {
            await advanceInPage()
            return
        }
        if phase == .solving, current != nil, decided == nil {
            await skip()
            return
        }
        if isInReview {
            await continueReview()
            return
        }
        // 区切りに届いた時は、結果の画面の「次へ」で区切りの結果の画面を出し、予告があれば「続ける」で次の問題へ進む。
        if goalReached != nil, !isGoalScreenPresented, case .result = phase {
            isGoalScreenPresented = true
            return
        }
        #if DEBUG && targetEnvironment(simulator)
        if !usesPages, isReviewWalkthrough, isGoalScreenPresented, goalReached?.skillID == "quad.vertex_form",
           let id = await commitValue({ machine in Self.addPreviewReview(to: &machine) }) {
            goalReached = nil
            isGoalScreenPresented = false
            stepUp = nil
            show(id)
            return
        }
        #endif
        let next = decided
        // 解く時間がいつもの2倍を超えても2択カードは出さない(飛ばした時と同じ理由。`skip()` を見てください)。
        // 戻った時の計算練習(#155)の × は、続けての × に数えない。
        // 自分で付けた × も数えない(なぜ違ったかが分かるのは、撮って採点した後)。
        let counted = machine.orderedAttempts.filter { machine.cards[$0.cardId]?.origin != TimelineWarmup.origin && TimelineRules.countsTowardWrongStreak($0) }
        if next?.requestBatch == true || TimelineRules.twoWrongInARow(counted) {
            await requestBatch(force: next?.requestBatch == true)
        }
        goalReached = nil
        isGoalScreenPresented = false
        // iPhone のページの間: ページの外のカード(タップで答えるカードなど)の後は、ページの次の番号へ戻る。
        if usesPages, let pageCard = nextPageCardID() {
            show(pageCard)
            return
        }
        show(next?.cardID ?? machine.queue.first?.id)
        // 5 問の区切り: 自分で付けた × が溜まっていれば、見直しのカードを挟む(iPhone のページの間は出さない)。
        if !usesPages, TimelineRules.reviewDue(machine.orderedAttempts) { isReviewCardPresented = true }
    }

    /// 解き方のステップを開く。答えも見えるので、その問題は「やり方を見た」にする(このページの結果から開いた「あとで」の
    /// 問題は、次のページの ⑸ に戻る。見た後に写した答えで定着にしないため)。
    func openShortcut(cardID: String, source: TimelineShortcutRequest.Source) {
        assistedIDs.insert(cardID)
        if cardID == currentID { assisted = true }
        shortcutRequest = TimelineShortcutRequest(cardID: cardID, source: source)
    }

    /// 新しい手順を押した: やり方の確認(ヒントありの扱いになる)。
    func openHowto() {
        assisted = true
        if let id = currentID { assistedIDs.insert(id) }
        phase = .howto
    }

    /// やり方の確認の「同じ形を 1 問解く」: そのカードのやさしい版を出し、解いたら元の問題に戻る。
    func solveSameForm() async {
        guard let card = current else { return }
        let cardID = card.id
        guard let easier = await commitValue({ machine in machine.makeEasier(of: cardID) }) ?? nil else { phase = .solving; return }
        returnToID = card.id
        // やり方を見た直後に解く「同じ形」も、ヒントありとして数える。
        assistedIDs.insert(easier)
        show(easier)
    }

    func closeHowto() { phase = .solving }

    // MARK: - 2択カード

    private func openDip(_ trigger: TimelineRules.DipTrigger) async {
        guard let id = await commitValue({ machine in machine.recordDip(trigger: trigger) }) else { return }
        phase = .dip(id, trigger)
    }

    /// さわるだけの20秒を出せるか: 次に出す問題に、範囲と軸の図(場合分け)がある。
    var toyCard: TimelineCardRecord? {
        let candidates = [upcoming, current].compactMap { $0 } + machine.queue
        return candidates.first { $0.payload["howto"]?["diagram"]?["kind"]?.stringValue == "range_vs_axis" }
    }

    func chooseToy() async {
        guard case .dip(let id, _) = phase else { return }
        await commit { machine in machine.chooseDip(id: id, chosen: "toy") }
        phase = .toy
    }

    /// さわるだけの後の「この形を解く」: 図のあった問題へ。
    func solveToyForm() {
        show(toyCard?.id ?? decided?.cardID ?? machine.queue.first?.id)
    }

    func chooseContinue() async {
        guard case .dip(let id, let trigger) = phase else { return }
        await commit { machine in machine.chooseDip(id: id, chosen: "continue") }
        if trigger == .away {
            // さっきの問題に戻る(時間は戻った時から数え直さない)。
            phase = .solving
            return
        }
        show(decided?.cardID ?? machine.queue.first?.id)
    }

    // MARK: - やめどき

    func stopForToday() {
        isStopSheetPresented = false
        phase = .finished
    }

    func resumeAfterFinish() {
        if let current, current.status != "answered" { phase = .solving } else { show(machine.queue.first?.id) }
    }

    /// 他のアプリに移って戻ってきた(SwiftUI の scenePhase)。5分以上なら戻った時の計算練習(#155)。
    /// `hasDraft`: 書く面に書きかけの線がある(練習を先に出すと消えてしまうので、答えを送った後に出す)。
    func scenePhaseChanged(_ scenePhase: ScenePhase, hasDraft: Bool = false) async {
        switch scenePhase {
        case .background:
            awayStartedAt = Date()
        case .active:
            guard let away = awayStartedAt else { return }
            awayStartedAt = nil
            let seconds = Date().timeIntervalSince(away)
            await warmupOnReturn(awaySeconds: seconds, hasDraft: hasDraft)
        default:
            break
        }
    }

    // MARK: - 戻った時の計算練習(#155)

    /// 既定の送り口。単体テストとモックのターンでは頼まない(テストは `drillTransport` を差し替える)。
    nonisolated static var defaultDrillTransport: (any DrillAuthoringTransport)? {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return nil }
        #if DEBUG
        if MockTurnRunner.isEnabled { return nil }
        #endif
        return AppDrillAuthoringTransport()
    }

    private var drillTemplates: DrillTemplateStore { DrillTemplateStore(queue: ledger.queue) }

    /// アプリに戻った(5分以上離れていた): 計算のつまずきの易しい問題を 2〜3 問出してから元に戻る。
    /// 解いている途中で離れていた時は、30分未満なら答えを送った後に、30分以上なら先に出す。
    /// `launch`: アプリを開き直した時。
    func warmupOnReturn(awaySeconds seconds: TimeInterval, midCard explicit: Bool? = nil, launch: Bool = false, hasDraft: Bool = false) async {
        let midCard: Bool = explicit ?? (phase == .solving && current?.status != "answered")
        if current.map({ machine.warmupSession(of: $0) != nil }) == true { return }
        guard newWorkDenial() == nil else { return }
        var timing = TimelineWarmup.timing(awaySeconds: seconds, midCard: midCard)
        // iPhone: ウォームアップはシートで重ねて出すので、解いている問題(紙の上)を消さない。答えの後に回さず、すぐ出す。
        if usesPages {
            if timing != .none { await presentWarmupSheet() }
            return
        }
        // 書く面に書きかけがある: 先に出すと線が消えるので、答えを送った後に出す。
        if timing == .now, midCard, hasDraft { timing = .afterAnswer }
        switch timing {
        case .none:
            return
        case .afterAnswer:
            warmupAfterAnswer = true
        case .now:
            // 先に出す練習が、答えの後に出すと決めていた練習の代わりになる(2 回続けて出さない)。
            warmupAfterAnswer = false
            switch phase {
            case .solving:
                _ = await startWarmup(returnTo: currentID)
            case .result:
                // 結果の画面: 次に決めた 1 枚の前に挟む(次がもう練習なら、そのまま。戻り先を上書きしない)。
                if let decided, decided.cardID.flatMap({ machine.cards[$0] })?.origin != TimelineWarmup.origin {
                    self.decided = await warmupBefore(decided, force: true)
                }
            default:
                break
            }
        }
    }

    /// 練習を今すぐ始める(出せたら true)。終わったら `returnTo` に戻る。
    func startWarmup(returnTo: String?) async -> Bool {
        let session: String = LedgerID.make()
        warmupReturnID = returnTo
        // 解いている途中の問題の、前面にいた時間を残す(練習の後に戻った時に続きから数える。練習の時間は入れない)。
        let interrupted: (id: String, seconds: Double)? = currentID.flatMap { id in id == returnTo && phase == .solving ? (id, elapsed) : nil }
        guard let first = await makeWarmupCard(session: session, after: nil) else { warmupReturnID = nil; return false }
        if let interrupted { suspendedSeconds[interrupted.id] = interrupted.seconds }
        show(first)
        return true
    }

    /// 答えを送った後に出すと決めていれば、次の 1 枚の前に練習を挟む。
    private func warmupBefore(_ next: TimelineRules.Next, force: Bool = false) async -> TimelineRules.Next {
        guard warmupAfterAnswer || force else { return next }
        warmupAfterAnswer = false
        let session: String = LedgerID.make()
        warmupReturnID = next.cardID
        guard let first = await makeWarmupCard(session: session, after: nil) else { warmupReturnID = nil; return next }
        var warmup = next
        warmup.cardID = first
        warmup.reveal = false
        return warmup
    }

    /// 練習のカードの結果が出た: もう 1 問か、元に戻るか。
    private func decideWarmup(after card: TimelineCardRecord, session: String) async {
        let results: [Bool] = machine.warmupResults(session: session)
        if TimelineWarmup.wantsAnother(results: results), let next = await makeWarmupCard(session: session, after: card) {
            decided = TimelineRules.Next(cardID: next)
            return
        }
        decided = await finishWarmup(session: session)
    }

    /// 練習を終える(× が多ければ次の依頼に一言を残す)。戻る先を返す。
    private func finishWarmup(session: String) async -> TimelineRules.Next {
        await commit { machine in machine.finishWarmup(session: session) }
        let target: String? = warmupReturnID.flatMap { id in
            machine.cards[id].flatMap { $0.status == "unused" || $0.status == "shown" ? ($0.origin == TimelineWarmup.origin ? nil : id) : nil }
        }
        warmupReturnID = nil
        return TimelineRules.Next(cardID: target ?? machine.queue.first?.id)
    }

    /// 練習の 1 問を作って差し込む。点の型があれば端末で作り(AI を待たない)、無ければ手元の速攻の問題を使う。
    private func makeWarmupCard(session: String, after previous: TimelineCardRecord?) async -> String? {
        let store = drillTemplates
        if previous?.payload["warmup_from"]?.stringValue != "rapid" {
            // 解く範囲を固定していれば、その範囲のスキルだけ(戻っただけで選んだ単元の外を出さない)。
            let pinned: String? = TimelineScope.pinnedUnit(workbook: workbook)?.id
            let inScope: (String) -> Bool = { [machine, workbook] id in
                guard let pinned, let skill = machine.skills[id] else { return true }
                return TimelineGraphSchedule.unitID(of: skill, workbook: workbook) == pinned
            }
            let skillID: String? = previous?.payload["warmup"]?.stringValue
                ?? machine.warmupCandidates.first { inScope($0) && (try? store.template(for: $0)) != nil }
            if let skillID, let template = try? store.template(for: skillID), let generator = try? DrillGenerator(template: template) {
                let used: Set<String> = Set(machine.warmupCards(session: session).map { $0.prompt + "\u{1F}" + $0.math })
                var random = SystemRandomNumberGenerator()
                var problem: DrillProblem? = nil
                var last: DrillProblem? = previous.map { DrillProblem(prompt: $0.prompt, math: $0.math, answer: $0.answerKey) }
                for _ in 0..<8 {
                    guard let candidate = try? generator.next(using: &random, avoiding: last) else { break }
                    problem = candidate
                    if !used.contains(candidate.key) { break }
                    last = candidate
                }
                if let problem {
                    let title: String = machine.skills[skillID]?.name ?? template.title
                    return await commitValue { machine in machine.insertWarmup(skillID: skillID, problem: problem, title: title, session: session) }
                }
            }
        }
        // 型の無い点では出さない(速攻の問題で代えるのは 2026-12-14 にやめた。型は `authorWarmupTemplateIfNeeded` が裏で作る)。
        return nil
    }

    /// 計算のつまずきの点に「問題の型」が無ければ、裏で 1 つ書かせる(次に戻った時から端末で作れる)。1 点につき 1 回。
    func authorWarmupTemplateIfNeeded() {
        guard let transport = drillTransport, newWorkDenial() == nil else { return }
        let store = drillTemplates
        // 解いた問題(「解く」カード)が無い点は飛ばして、次の候補を見る(型の手本が無いと頼めない)。
        var picked: (id: String, skill: TimelineSkillRecord, solved: [DrillSolvedExample])? = nil
        for id in machine.warmupCandidates where !warmupAuthored.contains(id) && ((try? store.needsAuthoring(skillID: id)) ?? false) {
            guard let skill = machine.skills[id] else { continue }
            let solved = DrillAuthoringClient.solvedExamples(skillID: id, timeline: machine)
            if !solved.isEmpty { picked = (id, skill, solved); break }
        }
        guard let picked else { return }
        let (skillID, skill, solved) = (picked.id, picked.skill, picked.solved)
        warmupAuthored.insert(skillID)
        let request = DrillAuthoringRequest(skillID: skillID, name: skill.name, kind: skill.kind, solved: solved)
        let assets = turns.assets
        Task.detached(priority: .utility) {
            do {
                let instructions: String = try await assets.text("prompt:drill_template_instructions")
                let templateSchema: String = try await assets.text("schema:drill_template")
                let replySchema: String = try DrillAuthoring.replySchema(templateSchema: templateSchema)
                let model: TurnModel = await assets.model(TimelineModels.role)
                let outcome = try await DrillAuthoringClient.author(request: request, instructions: instructions, replySchema: replySchema,
                                                                    model: model, transport: transport)
                guard try store.save(skillID: skillID, outcome: outcome, onlyIfSkillExists: true) else { return }
                timelineLog.info("drill template for \(skillID, privacy: .public): \(String(String(describing: outcome).prefix(80)), privacy: .public)")
            } catch {
                timelineLog.notice("drill template for \(skillID, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: - 裏で頼むもの

    /// 5枚を頼む。手元の未使用が1枚以下(5枚のうち4枚目を出した時点)で、この端末が頼んでいる最中でなければ。
    /// 手元にカードが無い(学習者が5枚を待っている)時は先回りにしない: 先回りは知識グラフ・例題の先回りの後ろに並び、
    /// 学習者の処理に枠を譲るので、何も出せないまま待たせることになる(2026-10-31 の実機で「問題を用意しています」のまま進まなかった)。
    func requestBatch(force: Bool = false) async {
        guard !workbook.units.isEmpty || machine.hasGraph else { return }
        // 利用枠を使い切ったら新しいカードを頼まない(頼んでも送られずに失敗するだけ)。待っていたなら、待ちを抜けて案内へ。
        if let denial = newWorkDenial() {
            switch phase {
            case .waiting, .batchFailed: if currentID == nil { stopForUsage(denial) }
            default: break
            }
            return
        }
        let learnerWaiting: Bool = currentID == nil
        let pending: Bool = await hasOwnPendingBatch(purpose: "cards")
        if pending, learnerWaiting {
            let id: String? = ownPendingBatchIDs(purpose: "cards").last
            awaitedBatchID = id
            // 先回りとして頼んでいた依頼を、学習者が待っている依頼として通し直す(枠を待っていれば、先回りを止めて先に通す)。
            if let id { await turns.promote(targetID: id) }
        }
        guard force ? !pending : TimelineRules.shouldRequestBatch(unusedCount: machine.queue.filter { $0.id != currentID }.count, pending: pending) else { return }
        let accuracy = machine.accuracy
        // 段の上限は全体の正答率ではなくスキルごとに決める(Issue #154)。依頼の行の skill_level_caps に入る。
        let cap: Int? = nil
        // 解く範囲を固定していれば、その単元を依頼の行に残す(届いたカードにその単元を付ける)。先へ進む判定から決まる材料も、
        // 頼んだ時の値を依頼の行に残す(AI への材料と受け取りの検査が同じ値を使う)。
        var fields = TimelineTurns.progressRequest(workbook: workbook, timeline: machine)
        if let pinnedUnit { fields["scope_unit_id"] = .string(pinnedUnit.id) }
        let request: LedgerJSON = .object(fields)
        // 行を書いてからターンに渡すまでの間は、まだ誰も働いていない。その間に別の呼び出しが持ち主のいない依頼と見て閉じないように印を付ける。
        batchRequestsInFlight += 1
        batchRequestEpoch += 1
        defer { batchRequestsInFlight -= 1 }
        guard let id = await commitValue({ machine in machine.insertBatchRequest(purpose: "cards", request: request, accuracy: accuracy, levelCap: cap) }) else { return }
        if learnerWaiting {
            awaitedBatchID = id
            // 持ち主のいない依頼を閉じた時に「もう一度」の画面へ移っていても、新しい依頼を待つ画面に戻す。
            if case .batchFailed = phase { phase = .waiting }
        }
        await turns.startTimeline(kind: .timelineBatch, targetID: id, prefetch: !learnerWaiting)
    }

    /// この端末が頼んだ `requested` の依頼(古い順)。
    private func ownPendingBatchIDs(purpose: String) -> [String] {
        ownBatchIDs.filter { id in machine.batches[id].map { $0.purpose == purpose && $0.status == "requested" } ?? false }
            .sorted { (machine.batches[$0]?.createdAt ?? "") < (machine.batches[$1]?.createdAt ?? "") }
    }

    /// `hasOwnPendingBatch` が最後に確かめた、この端末の依頼。
    private var ownBatchIDs: [String] = []
    /// 5枚の依頼の行を書いてターンに渡し終えるまでの呼び出しの数(0 でなければ、持ち主のいない依頼を閉じない)。
    private var batchRequestsInFlight = 0
    /// 5枚の依頼を書き始めるたびに増やす(働いているかを確かめている間に、別の呼び出しが頼み終えていないかを見る)。
    private var batchRequestEpoch = 0

    /// この端末が頼んで、まだ返事が来ていない依頼があるか。iCloud 同期で届いた他の端末の `requested` は数えない
    /// (その端末が閉じたままだと、こちらがいつまでも待つことになる。Issue #57)。
    /// 行は `requested` でも、それに働いているターンがもう無い依頼(組んでいる途中でアプリが止められた・反映に失敗した等)は、
    /// 失敗として閉じてから数える。閉じないと、その日はいつまでも「頼んでいる最中」と見なして次を頼まず、待ちから抜けない。
    private func hasOwnPendingBatch(purpose: String) async -> Bool {
        let ids: [String] = machine.batches.values.filter { $0.purpose == purpose && $0.status == "requested" }.map(\.id)
        guard !ids.isEmpty else {
            ownBatchIDs = []
            return false
        }
        let deviceID: String = ledger.deviceID
        guard let own: [String] = try? await ledger.read({ db in try ids.filter { try Ledger.isLocal(.timelineBatches, $0, deviceID: deviceID, db) } }) else {
            // 読めなかった: 頼み直さない(二重に頼まない)。
            return true
        }
        var live: [String] = []
        var orphaned: [String] = []
        let epoch: Int = batchRequestEpoch
        for id in own {
            if await turns.isWorking(on: id) { live.append(id) } else { orphaned.append(id) }
        }
        if batchRequestsInFlight > 0 || batchRequestEpoch != epoch {
            // 今まさに頼んでいる(行は書いたがターンに渡す前の)依頼かもしれない: 閉じずに、頼んでいる最中として数える。
            live += orphaned
            orphaned = []
        }
        if !orphaned.isEmpty {
            timelineLog.error("timeline: closing \(orphaned.count, privacy: .public) requested batch(es) with no turn working on them")
            let closing: [String] = orphaned
            await commit { machine in
                for id in closing where machine.batches[id]?.status == "requested" { machine.failBatch(id: id, error: TimelineTurns.abandonedBatch) }
            }
        }
        ownBatchIDs = live
        return !live.isEmpty
    }

    /// 5枚のターンが終わった(頼み直しの行は、終わりを知らせる前に書かれる)。待っている依頼が `requested` のまま、
    /// 働いているターンも無ければ、失敗として閉じて「もう一度」を出す(待ちの画面に置き去りにしない)。
    /// - Parameter finishing: 終わりを知らせたターン(まだ外れていないので、働いているターンに数えない)。
    private func batchTurnSettled(_ batchID: String, finishing: String? = nil) async {
        guard batchID == awaitedBatchID else { return }
        await reload()
        guard phase == .waiting, awaitedBatchID == batchID, machine.batches[batchID]?.status == "requested", batchRequestsInFlight == 0 else { return }
        let epoch: Int = batchRequestEpoch
        guard !(await turns.isWorking(on: batchID, excluding: finishing)), batchRequestEpoch == epoch, batchRequestsInFlight == 0 else { return }
        timelineLog.error("timeline: awaited batch \(batchID, privacy: .public) ended with no result; closing it")
        await commit { machine in
            if machine.batches[batchID]?.status == "requested" { machine.failBatch(id: batchID, error: TimelineTurns.abandonedBatch) }
        }
    }

    /// 待ちの画面の「止める」: 待っている5枚の依頼を止める(止まった依頼は失敗になり、「もう一度」を出す)。
    /// 採点中の「止める」。答案を失敗にして解く画面へ戻し、走っている読み取り・採点を切る。
    /// 先に失敗にするので、切れたターンが 2 段目を始めたり、後から正解で上書きしたりしない。
    func stopGrading() async {
        guard case .grading(let attemptID) = phase else { return }
        if machine.pages[attemptID] != nil {
            await stopPageGrading()
            return
        }
        await commit { machine in
            if machine.attempts[attemptID]?.verdict == "grading" {
                machine.failGrading(attemptID: attemptID, feedback: TimelineTurns.stoppedGrading)
            }
        }
        await turns.interrupt(targetID: attemptID)
    }

    /// 書く面の答案の画像を作れなかった。解く画面のまま、理由を出す。
    func noteInkExportFailed() {
        actionError = TimelineTurns.inkExportFailure
    }

    /// この端末が書いた、いちばん新しい「採点中」の答案。別の端末から同期された答案は含めない。
    private func localGradingAttempt() async -> TimelineAttemptRecord? {
        let candidates = machine.attempts.values.filter { $0.verdict == "grading" }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        guard !candidates.isEmpty else { return nil }
        let deviceID = ledger.deviceID
        let ids = Set(candidates.map(\.id))
        let own: Set<String>? = try? await ledger.read { db in
            try Set(ids.filter { try Ledger.isLocal(.timelineAttempts, $0, deviceID: deviceID, db) })
        }
        guard let own else { return nil }
        return candidates.last { own.contains($0.id) }
    }

    /// この端末の採点のターンが終わったのに、答案が「採点中」のまま残っていたら失敗にする(解く画面へ戻る)。
    /// 続きのターン(読み取りの次の採点、起動時に組み直す行)がある間は、そのまま待つ。
    /// 別の端末の答案は失敗にしない(その端末で採点が続いている)。
    func settleGradingIfAbandoned(_ attemptID: String, finishing: String? = nil) async {
        await reload()
        guard case .grading(let shown) = phase, shown == attemptID else { return }
        guard machine.attempts[attemptID]?.verdict == "grading" else { return }
        let deviceID = ledger.deviceID
        let local = (try? await ledger.read { db in try Ledger.isLocal(.timelineAttempts, attemptID, deviceID: deviceID, db) }) ?? false
        guard local else { return }
        guard !(await turns.isWorking(on: attemptID, excluding: finishing)) else { return }
        guard machine.attempts[attemptID]?.verdict == "grading" else { return }
        await commit { machine in
            if machine.attempts[attemptID]?.verdict == "grading" {
                machine.failGrading(attemptID: attemptID)
            }
        }
    }

    func stopBatch() async {
        guard phase == .waiting, let id = awaitedBatchID else { return }
        await turns.interrupt(targetID: id)
        // 枠を待つ前・組んでいる途中に止まって、ターンの行が残らなかった時も、待ちを抜ける。
        await batchTurnSettled(id)
    }

    /// 知識グラフを作る(初めて開いた時・新しい単元ができた時)・丸ごと見直す(きっかけが起きた時)。頼んだかは台帳の行で見る。
    /// 1段下りる依頼は、採点結果を反映する時に `TimelineTurns.apply` が出す。
    /// - Parameter units: 単元の分を頼むのを、この単元だけにする(nil なら全部の単元)。
    private func ensureGraphWork(units: Set<String>? = nil) async {
        // 利用枠を使い切ったら頼まない(枠が戻った後の、開いた時・単元ができた時・採点の後に頼む)。
        guard newWorkDenial() == nil else { return }
        guard let request = TimelineGraphSchedule.next(timeline: machine, workbook: workbook, units: units) else { return }
        let profile = OnboardingProfile.load()
        let workbook = self.workbook
        // 判定から行を書くまでの間に、別の判定が同じものを頼んでいないか(書き込みの中で確かめ直す)。
        guard let id = await commitValue({ machine in
            TimelineTurns.insertGraphRequest(request, timeline: &machine, workbook: workbook, profile: profile)
        }) ?? nil else { return }
        await turns.startTimeline(kind: .timelineGraph, targetID: id, prefetch: true)
    }

    /// 新しい形(`TimelinePlanMode`): その日最初に開いた時に、裏で Opus に計画を頼む。届くまでは前の計画で採点を続け、
    /// 届いたら次の採点から新しいスレッドにする(`TimelineTurns.sessionThread`)。
    private func ensurePlanWork() async {
        guard TimelinePlanMode.isOn, !workbook.units.isEmpty, newWorkDenial() == nil else { return }
        guard let id = await commitValue({ machine in TimelinePlanMode.requestPlan(trigger: .morning, timeline: &machine) }) ?? nil else { return }
        await turns.startTimeline(kind: .timelineGraph, targetID: id, prefetch: true)
    }


    // MARK: - ページ単位の撮影(iPhone、2026-12-14)

    /// iPhone で開いている(画面が決める。`start()` の前に入れる)。iPad は 1 問ずつの流れのまま。
    var usesPages = false
    /// 解き方のステップを開く(結果の画面から・戻ってきた問題で 2 回目の「あとで」)。
    var shortcutRequest: TimelineShortcutRequest?
    /// 戻った時のウォームアップの回(シート、撮った後は左下の小さなカプセル)。
    private(set) var warmupPageID: String?
    var isWarmupSheetPresented = false
    /// 左下のカプセルを消した回(全部 ○ で消えた・次のページの結果で消えた)。
    private(set) var warmupPillDismissed: Set<String> = []

    /// 今の開いているページ(iPhone だけ)。
    var page: TimelinePageRecord? { usesPages ? machine.openPage : nil }

    /// ページに入れるカード: 紙に解いて撮る問題。タップで答えるカード・問い・お知らせと、戻った時のウォームアップはページの外。
    func isPageCard(_ card: TimelineCardRecord) -> Bool {
        usesPages && TimelineCards.Kind(rawValue: card.kind)?.needsReading == true && card.origin != TimelineWarmup.origin
    }

    /// 今の問題の、このページでの番号(1...5)。ページの外のカードは nil。
    var pageNumber: Int? {
        guard let card = current, isPageCard(card) else { return nil }
        guard let page else { return 1 }
        if let slot = page.slots.first(where: { $0.cardId == card.id }) { return slot.number }
        return min(TimelinePageRules.size, page.slots.count + 1)
    }

    /// 今の問題が前のページの「あとで」から戻ってきた問題なら、その時の番号。
    var returnedFromNumber: Int? {
        guard let card = current, let page, page.returnCardId == card.id else { return nil }
        return machine.orderedPages.last { $0.id != page.id && $0.slots.contains { $0.cardId == card.id && $0.postponed } }?
            .slots.first { $0.cardId == card.id }?.number
    }

    /// ⑸ を出している(撮る)。撮り直し・もう一度の時も。
    var isPageReadyToCapture: Bool {
        guard let page, let number = pageNumber, phase == .solving else { return false }
        return number == TimelinePageRules.size || page.status != "open"
    }

    /// 撮った写真が読めなかった・採点できなかったページ(⑸ で撮り直す)。
    var pageRetryStatus: String? {
        guard let page, page.status == "unreadable" || page.status == "failed" else { return nil }
        return page.status
    }

    /// いつもの秒数(同じ段の直近 20 問の真ん中の値。使い始めは目安の秒数)。
    func usualSeconds(for card: TimelineCardRecord) -> Double? {
        let history: [(level: Int, seconds: Double)] = machine.orderedAttempts.compactMap { attempt in
            guard attempt.verdict == "correct" || attempt.verdict == "wrong", let card = machine.cards[attempt.cardId] else { return nil }
            return (card.level, attempt.seconds)
        }
        return TimelineRules.usualSeconds(level: card.level, history: history, estimatedSeconds: card.estimatedSeconds)
    }

    /// 今の問題を前面で解いている秒数。
    var currentElapsed: Double { elapsed }

    /// 「あとで」の輪を出すか。画面が 1 秒ごとに聞く。秒数は増えるだけなので、一度出たら次の問題へ進むまで出たまま(1 問につき 1 回)。
    /// 戻ってきた問題では出さない(もう一度「あとで」を押すと解き方に入るので、押させる方向に寄せない)。
    func showsNudge(_ card: TimelineCardRecord) -> Bool {
        guard isPageCard(card), phase == .solving, page?.status ?? "open" == "open", currentID == card.id else { return false }
        return TimelinePageRules.showsNudge(seconds: elapsed, usual: usualSeconds(for: card), isReturned: page?.returnCardId == card.id)
    }

    /// 下の帯に出す、今の問題の次の 1 問。
    private func pageUpcoming(after card: TimelineCardRecord) -> TimelineCardRecord? {
        guard var page else { return machine.queue.first { $0.id != card.id } }
        let number = pageNumber ?? 1
        if number < TimelinePageRules.size, page.status == "open" {
            if !page.slots.contains(where: { $0.cardId == card.id }) {
                page.slots.append(.init(number: number, cardId: card.id, seconds: 0, postponed: false, attemptId: nil))
            }
            let id = TimelinePageRules.nextCard(page: page, number: number + 1, queue: machine.queue.map(\.id), usable: { machine.isFreshForPage($0) })
            return id.flatMap { machine.cards[$0] }
        }
        return machine.queue.first { $0.id != card.id && $0.id != page.returnCardId }
    }

    /// ページの次の番号に出すカード(無ければ nil)。
    func nextPageCardID() -> String? {
        guard usesPages else { return nil }
        let queue: [String] = machine.queue.map(\.id)
        guard let page else {
            // まだページが無い: 前のページの結果で決めた順(無ければ手元の先頭)。
            return queue.first
        }
        guard page.status == "open", page.slots.count < TimelinePageRules.size else { return nil }
        // ⑸ に戻すと決めていた問題が、後で選んだ単元の外になった: 戻さない(ふつうの問題を出す)。
        var shown = page
        if let back = page.returnCardId, !isInScope(back) { shown.returnCardId = nil }
        return TimelinePageRules.nextCard(page: shown, number: page.slots.count + 1, queue: queue, usable: { machine.isFreshForPage($0) })
    }

    /// 今の解く範囲の中の問題か(範囲が「おまかせ」なら全部)。
    private func isInScope(_ cardID: String) -> Bool {
        guard let unitID = scopeUnitID, workbook.units[unitID] != nil, let card = machine.cards[cardID] else { return true }
        return !TimelineScope.isOutside(card, unitID: unitID, workbook: workbook, timeline: machine)
    }

    /// 下の帯を上に送った(⑴〜⑷): この番号を記録して、次の番号の問題を出す。⑸ では進まない(撮るまで)。
    func advanceInPage() async {
        guard let card = current, isPageCard(card), phase == .solving else { return }
        await ensurePageOpen(for: card)
        guard let page, page.status == "open", let number = pageNumber, number < TimelinePageRules.size else { return }
        let seconds = elapsed
        let pageID = page.id
        _ = await commitValue { machine in machine.recordPageSlot(pageID: pageID, cardID: card.id, seconds: seconds, postponed: false) }
        // やり方を見た後の「同じ形」を解いた: 次の番号で元の問題に戻る(紙ではその場で採点しないので、○ を待たない)。
        // ⑸ が戻す問題で埋まっているなら、元の問題はふつうの順で後に出る。
        if card.origin == "easier", let back = returnToID, machine.cards[back]?.status == "shown",
           !page.slots.contains(where: { $0.cardId == back }),
           number + 1 < TimelinePageRules.size || page.returnCardId == nil {
            returnToID = nil
            show(back)
            return
        }
        showNextInPage()
    }

    /// 「あとで」: この番号をあとでにして次の番号へ(⑸ ならその場で撮れる状態のまま)。戻ってきた問題で押した時は、
    /// ページに記録せずに解き方のステップ(無ければ解説)を開く。
    func postponeInPage() async {
        guard let card = current, isPageCard(card), phase == .solving else { return }
        await ensurePageOpen(for: card)
        guard let page, page.status == "open", let number = pageNumber else { return }
        if page.returnCardId == card.id {
            // 解き方(無ければ解説)を見せる: 答えも見えるので、この問題は「やり方を見た」にする(`openHowto` と同じ)。
            // 不意打ちの問題で、見た後に写した答えで定着にしないため。
            assisted = true
            assistedIDs.insert(card.id)
            shortcutRequest = TimelineShortcutRequest(cardID: card.id, source: .later)
            return
        }
        let seconds = elapsed
        let pageID = page.id
        _ = await commitValue { machine in machine.recordPageSlot(pageID: pageID, cardID: card.id, seconds: seconds, postponed: true) }
        if number < TimelinePageRules.size { showNextInPage() }
    }

    /// 撮ったページを送る。⑸ の問題(まだ記録していなければ)を足してから、写真を保存し、1 回の読み取りに回す。
    func submitPage(image data: Data) async {
        guard let card = current, isPageCard(card) else { return }
        await ensurePageOpen(for: card)
        guard var page else { return }
        let pageID = page.id
        let seconds = elapsed
        let assisted = assistedIDs
        do {
            let relative = "timeline-page-\(LedgerID.make()).jpg"
            try StruisPaths.prepare()
            try data.write(to: StruisPaths.captures.appendingPathComponent(relative), options: .atomic)
            #if DEBUG
            await seedMarksForDemoIfNeeded()
            pageCaptureStartedAt = Date()
            #endif
            try await ledger.commit { db in
                var machine = try TimelineMachine(loading: db)
                // 撮り直し: 前の答案(失敗にしたもの)はそのまま残し、開き直してから撮った答案を作る。
                machine.reopenPage(pageID: pageID)
                if machine.pages[pageID]?.slots.contains(where: { $0.cardId == card.id }) == false {
                    machine.recordPageSlot(pageID: pageID, cardID: card.id, seconds: seconds, postponed: false)
                }
                machine.capturePage(pageID: pageID, capturePath: relative, assisted: assisted)
                return (machine.events, ())
            }
            actionError = nil
            phase = .grading(pageID)
            await reload()
            page = machine.pages[pageID] ?? page
            if page.slots.allSatisfy(\.postponed) {
                await pageGradingChanged(page)
                return
            }
            await turns.startTimeline(kind: .timelinePageRead, targetID: pageID)
        } catch {
            timelineLog.error("timeline page capture failed: \(String(describing: error), privacy: .public)")
            actionError = "写真を保存できませんでした。もう一度撮ってください。"
        }
    }

    /// 採点できなかった(読み取りが失敗した)ページを、撮った写真のまま読み取り直す。
    func retryPage() async {
        guard let page, page.status == "failed", let path = page.capturePath else { return }
        let pageID = page.id
        let assisted = assistedIDs
        await commit { machine in
            machine.reopenPage(pageID: pageID)
            machine.capturePage(pageID: pageID, capturePath: path, assisted: assisted)
        }
        actionError = nil
        phase = .grading(pageID)
        await turns.startTimeline(kind: .timelinePageRead, targetID: pageID)
    }

    /// 採点中の「止める」(ページ): 読み取り・採点を切って、⑸ に戻す(撮った写真で「もう一度」を出す)。
    func stopPageGrading() async {
        guard case .grading(let pageID) = phase, machine.pages[pageID] != nil else { return }
        await commit { machine in machine.failPage(pageID: pageID, status: "failed", feedback: TimelineTurns.stoppedGrading) }
        await turns.interrupt(targetID: pageID)
        for attempt in machine.pageAttempts(pageID) { await turns.interrupt(targetID: attempt.id) }
    }

    /// このページの結果の「次へ」: 区切りに届いたスキルがあれば区切りの結果の画面、無ければ次のページの ⑴。
    func finishPage() async {
        guard case .pageResult(let pageID) = phase else { return }
        if goalReached != nil, !isGoalScreenPresented {
            isGoalScreenPresented = true
            return
        }
        #if DEBUG && targetEnvironment(simulator)
        let previewReview = isReviewWalkthrough && isGoalScreenPresented && goalReached?.skillID == "quad.vertex_form"
        #endif
        let announced = isGoalScreenPresented ? goalUpcoming : nil
        goalReached = nil
        isGoalScreenPresented = false
        // 左下のウォームアップのカプセル(× が残っていた回)は、次のページの結果を閉じた時に消す。
        if let warmup = warmupPageID, machine.pages[warmup]?.status == "graded" {
            warmupPillDismissed.insert(warmup)
            warmupPageID = nil
        }
        var opening = nextPagePlan(after: pageID)
        // 補充でキューの先頭が変わっても、予告した問題を先に出す。
        if let announced, !opening.priority.contains(announced.id) {
            opening.priority.append(announced.id)
        }
        let plan = opening
        let counted = machine.orderedAttempts.filter { machine.cards[$0.cardId]?.origin != TimelineWarmup.origin && TimelineRules.countsTowardWrongStreak($0) }
        let wantsBatch: Bool = pageWantsBatch || TimelineRules.twoWrongInARow(counted)
        pageWantsBatch = false
        await commit { machine in
            machine.closePage(pageID: pageID)
            var priority = plan.priority
            #if DEBUG && targetEnvironment(simulator)
            if previewReview {
                let review = Self.addPreviewReview(to: &machine)
                priority.insert(review, at: 0)
            }
            #endif
            machine.openPage(returnCardID: plan.returnID, priorityIDs: priority)
        }
        if wantsBatch || machine.queue.count < TimelinePageRules.size { await requestBatch(force: wantsBatch) }
        stepUp = nil
        show(nextPageCardID() ?? machine.queue.first?.id)
    }

    /// 区切りの予告には、次のページを開く時と同じ優先順を使う。「あとで」は⑸まで予約しておく。
    var goalUpcoming: TimelineCardRecord? {
        #if DEBUG
        if Self.hidesUpcomingForLayoutCheck { return nil }
        #endif
        guard case .pageResult(let pageID) = phase else {
            if usesPages, let id = nextPageCardID() { return machine.cards[id] }
            return upcoming
        }
        let plan = nextPagePlan(after: pageID)
        let id = plan.priority.first { $0 != plan.returnID } ?? machine.queue.first { $0.id != plan.returnID }?.id
        return id.flatMap { machine.cards[$0] }
    }

    private func nextPagePlan(after pageID: String) -> (returnID: String?, priority: [String]) {
        let pending = TimelinePageRules.pendingReturns(pages: machine.orderedPages, usable: { machine.isUsableForPage($0) && isInScope($0) })
        return (pending.first, pagePriority(after: pageID).filter { machine.isFreshForPage($0) })
    }

    /// 次のページの ⑴ から先に出すカード: 解き方のステップの練習 → 区切りの直後の 1 枚 → 誤答の類題(2 問まで)。
    private func pagePriority(after pageID: String) -> [String] {
        guard let page = machine.pages[pageID] else { return [] }
        let cardIDs = Set(page.slots.map(\.cardId))
        let made: [TimelineCardRecord] = machine.cards.values.filter { card in
            guard let base = card.easierOf, cardIDs.contains(base), card.status == "unused" else { return false }
            return true
        }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        let number: (TimelineCardRecord) -> Int = { card in page.slots.first { $0.cardId == card.easierOf }?.number ?? 0 }
        let practice = made.filter { $0.origin == "shortcut" }.sorted { number($0) < number($1) }.map(\.id)
        let variants = made.filter { $0.origin == "variant" || $0.origin == "easier" }.sorted { number($0) < number($1) }.map(\.id)
        return TimelinePageRules.priority(practice: practice, stepUp: stepUp?.cardID, variants: variants)
    }

    /// 次のページの ⑴ に、解き方のステップの練習を入れる(ステップの最後の「この解き方で1問」)。
    func addShortcutPractice(of cardID: String) async {
        _ = await commitValue { machine in machine.insertShortcutPractice(of: cardID) }
    }

    /// このページの結果の行(番号の順)。
    func pageRows(_ pageID: String) -> [TimelinePageRow] {
        guard let page = machine.pages[pageID] else { return [] }
        return page.slots.sorted { $0.number < $1.number }.compactMap { slot in
            guard let card = machine.cards[slot.cardId] else { return nil }
            let attempt = slot.attemptId.flatMap { machine.attempts[$0] }
            let offers = TimelinePageRules.offersShortcut(
                hasShortcut: TimelineShortcut(card.payload["shortcut"]) != nil, postponed: slot.postponed,
                verdict: attempt?.verdict, grade: attempt?.grade, route: attempt?.route
            )
            return TimelinePageRow(number: slot.number, card: card, attempt: attempt, postponed: slot.postponed,
                                   skillName: card.skills.first.map { skillName($0) } ?? card.typeName, offersShortcut: offers)
        }
    }

    /// 結果の行から開く、その問題の結果。
    func attempt(_ id: String) -> TimelineAttemptRecord? { machine.attempts[id] }

    /// 解き方のステップの最後のボタン。結果の画面から来た時は、次のページの ⑴ に練習を入れる。戻ってきた問題から来た時は、その問題へ戻る。
    func finishShortcut(_ request: TimelineShortcutRequest) async {
        shortcutRequest = nil
        if request.source == .result { await addShortcutPractice(of: request.cardID) }
    }

    /// 開いているページを、まだ開いていなければ開く(`show` が裏で開く前に、すぐに押された時)。
    private func ensurePageOpen(for card: TimelineCardRecord) async {
        guard usesPages, machine.openPage == nil else { return }
        let id = card.id
        await commit { machine in
            guard machine.openPage == nil else { return }
            let back = TimelinePageRules.pendingReturns(pages: machine.orderedPages, usable: { machine.isUsableForPage($0) }).first { $0 != id }
            machine.openPage(returnCardID: back, priorityIDs: [])
        }
    }

    private func showNextInPage() {
        let next = nextPageCardID()
        badge = nil
        if let next {
            show(next)
        } else {
            // 手元に次の問題が無い(5枚を待っている): 待ちの画面へ。届いたら `reload` が出す。
            show(nil)
        }
    }

    /// 採点の結果が変わった(読み取り・採点の答案が届いた)。
    private func pageGradingChanged(_ page: TimelinePageRecord) async {
        switch page.status {
        case "captured":
            guard machine.isPageSettled(page.id) else { return }
            // 読み取りの後の採点が通信の失敗・時間切れで終わった問題がある: ページを失敗にして、⑸ で「もう一度」を出す
            // (`05_grading.md` の「失敗の時」。済んだ ○× は残り、もう一度では済んでいない問題だけ採点し直す)。
            // 結果の画面に進めると、その問題をやり直す道が無かった。
            if machine.pageCaptureAttempts(page.id).contains(where: { $0.verdict == "failed" }) {
                let feedback = machine.pageCaptureAttempts(page.id).last { $0.verdict == "failed" }?.feedback ?? ""
                await commit { machine in machine.failPage(pageID: page.id, status: "failed", feedback: feedback) }
                if let updated = machine.pages[page.id] { await pageGradingChanged(updated) }
                return
            }
            await settlePage(page.id)
        case "unreadable", "failed":
            // 読めなかった・採点できなかった: ⑸ に戻して撮り直す(採点できなかった時は「もう一度」も出す)。
            let feedback: String? = machine.pageAttempts(page.id).last { $0.verdict == "failed" || $0.verdict == "unreadable" }?.feedback
            actionError = page.status == "unreadable" ? TimelineTurns.pageUnreadable : (feedback?.isEmpty == false ? feedback : TimelineTurns.gradingFailureMessage(capturePath: page.capturePath))
            lastAttemptID = nil
            if let last = page.slots.max(by: { $0.number < $1.number }), machine.cards[last.cardId] != nil {
                currentID = last.cardId
            }
            phase = .solving
        case "graded":
            phase = .pageResult(page.id)
        default:
            break
        }
    }

    /// 次のページで 5 枚を頼み直す(結果の中に、続きの 5 枚を捨てる判定があった)。
    private var pageWantsBatch = false
    private var settlingPageID: String?
    #if DEBUG
    private var pageCaptureStartedAt: Date?
    #endif

    /// ページの採点が全部終わった: 番号の順に、1 問ずつの時と同じ規則で次の問題を組み替え、結果の画面へ。
    private func settlePage(_ pageID: String) async {
        // 裏の読み直しと重なって、同じページを 2 回組み替えない。
        guard settlingPageID != pageID else { return }
        settlingPageID = pageID
        defer { settlingPageID = nil }
        #if DEBUG
        if let started = pageCaptureStartedAt {
            timelineLog.info("page graded in \(Int(Date().timeIntervalSince(started) * 1000), privacy: .public) ms")
            pageCaptureStartedAt = nil
        }
        #endif
        await commit { machine in machine.markPageGraded(pageID: pageID) }
        stepUp = nil
        goalReached = nil
        isGoalScreenPresented = false
        pageWantsBatch = false
        for attempt in machine.pageAttempts(pageID) {
            guard let card = machine.cards[attempt.cardId] else { continue }
            let outcome: TimelineRules.Outcome
            switch attempt.verdict {
            case "correct": outcome = .correct
            case "wrong": outcome = .wrong
            default: continue
            }
            let base = card.easierOf.flatMap { machine.cards[$0] }
            let next = TimelineRules.next(after: card, outcome: outcome, queue: machine.queue.filter { $0.id != card.id }, rapid: [],
                                          wrongBefore: card.origin == "easier", base: base)
            if next.requestBatch { pageWantsBatch = true }
            let preferVariant = card.origin == "batch"
            let discard = next.discardIDs
            let easierOf = next.makeEasierOf
            if easierOf != nil || !discard.isEmpty {
                await commit { machine in
                    if let id = easierOf { _ = machine.makeEasier(of: id, preferVariant: preferVariant) }
                    if !discard.isEmpty { machine.discard(ids: discard) }
                }
            }
            if outcome == .correct, card.origin != "easier" {
                if stepUp == nil, Self.isStepUpEnabled, let step = machine.stepUp(after: card, attemptID: attempt.id) {
                    stepUp = step
                    let ids = step.discardIDs
                    if !ids.isEmpty { await commit { machine in machine.discard(ids: ids) } }
                }
            }
            // 区切りに届いたスキルが 2 つ以上: 番号の小さい問題のスキルの画面だけ出す(`08_open.md` の 3)。
            if outcome == .correct, goalReached == nil, Self.isGoalScreenEnabled {
                goalReached = machine.goalReached(by: attempt.id, card: card)
            }
        }
        phase = .pageResult(pageID)
        await ensureGraphWork()
        await ensurePlanWork()
    }

    /// 読み取り・採点のターンが終わったのに、ページが「読み取り中」のまま止まっていたら失敗にする(⑸ に戻す)。
    func settlePageIfAbandoned(finishing: String? = nil) async {
        await reload()
        let ids: [String] = [phase.pageGradingID, warmupPageID].compactMap { $0 }
        for pageID in ids {
            guard let page = machine.pages[pageID], page.status == "captured", !machine.isPageSettled(pageID) else { continue }
            // 別の端末で撮ったページは失敗にしない(その端末で読み取り・採点が続いている)。
            guard await isLocalPage(pageID) else { continue }
            if await turns.isWorking(on: pageID, excluding: finishing) { continue }
            var working = false
            for attempt in machine.pageAttempts(pageID) where attempt.verdict == "grading" {
                if await turns.isWorking(on: attempt.id, excluding: finishing) { working = true; break }
            }
            if working { continue }
            // 読み取りは済んで、採点に回した答案だけが残った: その答案を失敗にして結果を出す。読み取りの前なら、ページを失敗に。
            let captured = machine.pageCaptureAttempts(pageID)
            let attemptsLeft = captured.filter { $0.verdict == "grading" }.map(\.id)
            let read = captured.contains { $0.verdict != "grading" } || captured.contains { $0.transcript?.isEmpty == false }
            await commit { machine in
                if read {
                    for id in attemptsLeft { machine.failGrading(attemptID: id) }
                } else {
                    machine.failPage(pageID: pageID, status: "failed", feedback: TimelineTurns.gradingFailureMessage(capturePath: page.capturePath))
                }
            }
        }
    }

    /// この端末で撮った(作った)ページか。別の端末のページは、読み取り・採点を始め直したり失敗にしたりしない
    /// (`settleGradingIfAbandoned` と同じ。写真がまだ届いていないと、始め直した読み取りが失敗して、元の端末の結果を消していた)。
    private func isLocalPage(_ pageID: String) async -> Bool {
        let deviceID = ledger.deviceID
        return (try? await ledger.read { db in try Ledger.isLocal(.timelinePages, pageID, deviceID: deviceID, db) }) ?? false
    }

    /// 起動した時: 途中のページに戻す。戻したら true。
    private func resumePage() async -> Bool {
        // 撮っていないウォームアップは、起動をまたいで持ち越す(シートで出し直す)。
        if let warmup = machine.openWarmup {
            warmupPageID = warmup.id
            isWarmupSheetPresented = true
        } else if let warmup = machine.orderedPages.last(where: { $0.isWarmup && $0.status == "captured" }) {
            warmupPageID = warmup.id
            if !machine.isPageSettled(warmup.id), await isLocalPage(warmup.id) { await turns.startTimeline(kind: .timelinePageRead, targetID: warmup.id) }
        }
        guard let page = machine.openPage else {
            // 結果の画面のまま閉じた: 結果の画面に戻す(次のページはまだ開いていない)。
            if let last = machine.orderedPages.last(where: { !$0.isWarmup }), last.status == "graded",
               TimelineRules.day(last.gradedAt ?? last.updatedAt) == machine.today {
                phase = .pageResult(last.id)
                return true
            }
            return false
        }
        switch page.status {
        case "captured":
            phase = .grading(page.id)
            if machine.isPageSettled(page.id) {
                await settlePage(page.id)
            } else if !(await isLocalPage(page.id)) {
                // 別の端末で撮ったページ: その端末の結果が届くのを待つ(ここでは始め直さない)。
            } else if !machine.pageCaptureAttempts(page.id).contains(where: { $0.verdict != "grading" }) {
                // 読み取りの前に閉じた: 読み取りからやり直す。起動時の後始末(`resumeUnfinished`)が組み直している・
                // 組み直す予定のものは、二重に頼まない。
                if !(await turns.isWorking(on: page.id)) {
                    await turns.startTimeline(kind: .timelinePageRead, targetID: page.id)
                }
            } else {
                for attempt in machine.pageAttempts(page.id) where attempt.verdict == "grading" {
                    if await turns.isWorking(on: attempt.id) { continue }
                    await turns.startTimeline(kind: .timelineGrading, targetID: attempt.id)
                }
            }
            return true
        case "unreadable", "failed":
            await pageGradingChanged(page)
            return true
        default:
            // 解いている途中: 出したまま答えていない問題、無ければ次の番号。
            let placed = Set(page.slots.map(\.cardId))
            if let shown = machine.cards.values.filter({ $0.status == "shown" && !placed.contains($0.id) && isPageCard($0) && !TimelineCards.Kind.isRetired($0.kind) }).max(by: { $0.updatedAt < $1.updatedAt }) {
                show(shown.id)
            } else if page.slots.count >= TimelinePageRules.size, let last = page.slots.last {
                // ⑸ まで記録した(⑸ を「あとで」にした)まま閉じた: ⑸ に戻して、撮れる状態にする。
                show(last.cardId)
            } else if let next = nextPageCardID() {
                show(next)
            } else {
                return false
            }
            return true
        }
    }

    // MARK: ウォームアップのシート(iPhone)

    /// 戻った時のウォームアップの回。
    var warmupPage: TimelinePageRecord? { warmupPageID.flatMap { machine.pages[$0] } }

    /// ウォームアップの 2 問(ア・イの順)。
    var warmupCards: [TimelineCardRecord] {
        (warmupPage?.plannedIds ?? []).compactMap { machine.cards[$0] }
    }

    /// 左下のカプセルを出すか。
    var showsWarmupPill: Bool {
        guard let page = warmupPage, !isWarmupSheetPresented, !warmupPillDismissed.contains(page.id) else { return false }
        return page.status != "open" || page.capturePath != nil
    }

    /// ウォームアップの判定(ア・イの順。採点中は nil)。
    var warmupResults: [(label: String, attempt: TimelineAttemptRecord?)] {
        guard let page = warmupPage else { return [] }
        return page.slots.sorted { $0.number < $1.number }.map { slot in
            (TimelinePageRules.label(slot.number, warmup: true), slot.attemptId.flatMap { machine.attempts[$0] })
        }
    }

    /// 戻った時(iPhone): 2 問のウォームアップをシートで出す。撮っていない回があればそれを出し直す。
    func presentWarmupSheet() async {
        guard newWorkDenial() == nil else { return }
        if let open = machine.openWarmup {
            warmupPageID = open.id
            isWarmupSheetPresented = true
            return
        }
        // 撮った後の回の採点を待っている間は、新しい回を重ねない。
        if let page = warmupPage, page.status == "captured" { return }
        let session: String = LedgerID.make()
        var ids: [String] = []
        var previous: TimelineCardRecord? = nil
        for _ in 0..<TimelinePageRules.warmupSize {
            guard let id = await makeWarmupCard(session: session, after: previous) else { break }
            ids.append(id)
            previous = machine.cards[id]
        }
        let made: [String] = ids
        guard made.count == TimelinePageRules.warmupSize else {
            if !made.isEmpty { await commit { machine in machine.discard(ids: made) } }
            authorWarmupTemplateIfNeeded()
            return
        }
        let returnNumber = pageNumber
        await commit { machine in machine.openWarmupPage(session: session, cardIDs: made, returnNumber: returnNumber) }
        warmupPageID = session
        isWarmupSheetPresented = true
        // 前面にいた時間はウォームアップの分を問題の秒数に入れない。
        if let id = currentID, phase == .solving { suspendedSeconds[id] = elapsed }
    }

    /// ウォームアップの 2 問を撮った: シートを小さなカプセルにして、裏で読み取る。
    func submitWarmup(image data: Data) async {
        guard let page = warmupPage else { return }
        let pageID = page.id
        do {
            let relative = "timeline-warmup-\(LedgerID.make()).jpg"
            try StruisPaths.prepare()
            try data.write(to: StruisPaths.captures.appendingPathComponent(relative), options: .atomic)
            try await ledger.commit { db in
                var machine = try TimelineMachine(loading: db)
                machine.reopenPage(pageID: pageID)
                machine.capturePage(pageID: pageID, capturePath: relative, assisted: [])
                return (machine.events, ())
            }
            await reload()
            isWarmupSheetPresented = false
            // 問題の時計を、ウォームアップの前の続きから数え直す。
            if let id = currentID, let seconds = suspendedSeconds.removeValue(forKey: id) { cardStartedAt = ActiveClock.shared.now - seconds }
            await turns.startTimeline(kind: .timelinePageRead, targetID: pageID)
        } catch {
            timelineLog.error("timeline warmup capture failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// カプセルの「撮り直す」: シートを出し直す。
    func retakeWarmup() {
        guard let page = warmupPage, page.status == "unreadable" || page.status == "failed" else { return }
        isWarmupSheetPresented = true
    }

    /// ウォームアップの採点が全部終わった: 全部 ○ ならカプセルを消す(少し見せてから)。
    private func settleWarmup(_ pageID: String) async {
        await commit { machine in
            guard machine.pages[pageID]?.status == "captured" else { return }
            machine.markPageGraded(pageID: pageID)
            machine.finishWarmup(session: pageID)
        }
        // 全部の問題に ○ が付いた時だけ消す。採点の失敗・読めなかった答案は結果に入らないので、数がそろわない時は残す
        // (カプセルの「撮り直す」を残すため)。
        let results = machine.warmupResults(session: pageID)
        if !results.isEmpty, results.count == machine.warmupCards(session: pageID).count, results.allSatisfy({ $0 }) {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2.4))
                guard let self, self.warmupPageID == pageID else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    self.warmupPillDismissed.insert(pageID)
                    self.warmupPageID = nil
                }
            }
        }
    }

    /// カプセルを閉じる(判定のシートの「⑵ に戻る」)。× のカプセルは次のページの結果まで残す。
    func dismissWarmupPill() {
        guard let id = warmupPageID, machine.pages[id]?.status == "graded" else { return }
        warmupPillDismissed.insert(id)
        warmupPageID = nil
    }

    // MARK: - 台帳

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            await self?.reload()
        }
    }

    func reload() async {
        do {
            let (timeline, workbook) = try await ledger.read { db in (try TimelineMachine(loading: db), try WorkbookMachine(loading: db)) }
            machine = timeline
            self.workbook = workbook
        } catch {
            timelineLog.error("timeline reload failed: \(String(describing: error), privacy: .public)")
            return
        }
        // この端末で単元ができた: その単元の分のグラフを頼むか決める。iCloud 同期で他の端末の単元が届いただけなら頼まない
        // (作った端末が頼む。2台で同じ依頼を重ねない。Issue #57)。
        let unitIDs = Set(workbook.units.keys)
        let added = knownUnitIDs.map { unitIDs.subtracting($0) } ?? []
        knownUnitIDs = unitIDs
        // 今ある単元に、この端末で小単元が足された(撮り足した授業の回。#132): その単元の分も頼む。
        let subunitIDs = Set(workbook.subunits.keys)
        let addedSubunits = knownSubunitIDs.map { subunitIDs.subtracting($0) } ?? []
        knownSubunitIDs = subunitIDs
        if started, !added.isEmpty || !addedSubunits.isEmpty {
            let deviceID = ledger.deviceID
            let workbook = self.workbook
            let own = Set((try? await ledger.read { db in
                try added.filter { try Ledger.isLocal(.workbookUnits, $0, deviceID: deviceID, db) }
                    + addedSubunits.filter { try Ledger.isLocal(.workbookSubunits, $0, deviceID: deviceID, db) }.compactMap { workbook.subunits[$0]?.unitId }
            }) ?? [])
            if !own.isEmpty { await ensureGraphWork(units: own) }
        }
        // ページの採点の途中: 全部の答案の結果が揃ったら、このページの結果へ。読めなかった時は ⑸ に戻って撮り直す。
        if case .grading(let pageID) = phase, let page = machine.pages[pageID], !page.isWarmup {
            await pageGradingChanged(page)
        }
        if let id = warmupPageID, let page = machine.pages[id], page.status == "captured", machine.isPageSettled(id) {
            await settleWarmup(id)
        }
        // 採点の結果が届いた。
        if case .grading(let attemptID) = phase, let attempt = machine.attempts[attemptID], attempt.verdict != "grading" {
            if attempt.verdict == "correct" || attempt.verdict == "wrong" {
                phase = .result
                await decide()
                // 採点結果を反映した: 見直し・1段下りるのきっかけを見る。
                await ensureGraphWork()
                // 開いたまま日をまたいだ時も、その日の計画を頼む。
                await ensurePlanWork()
            } else {
                // 読めなかった・採点できなかった: 書き直してもらう。書く面の答案には「撮ってください」と言わない。
                let fallback = TimelineTurns.gradingFailureMessage(capturePath: attempt.capturePath)
                actionError = TimelineTurns.learnerFacingFeedback(capturePath: attempt.capturePath, comment: attempt.feedback, fallback: fallback)
                lastAttemptID = nil
                phase = .solving
            }
        }
        // 範囲を固定している: 届いた5枚のうち範囲の外の分を捨てる(固定する前に頼んでいた5枚)。
        await discardOutsideScope(keeping: currentID)
        // 5枚が届いた。
        let waiting: Bool
        switch phase {
        case .waiting, .batchFailed: waiting = true
        default: waiting = false
        }
        if waiting, let next = nextPageCardID() ?? machine.queue.first?.id {
            awaitedBatchID = nil
            show(next)
        } else if phase == .waiting, let id = awaitedBatchID, let batch = machine.batches[id], batch.status == "failed" {
            // 待っていた5枚の依頼が失敗した: 待ちを抜けて、理由とやり直しのボタンを出す。
            awaitedBatchID = nil
            phase = .batchFailed(batch.error ?? "")
        }
        // 届いた5枚が全部範囲の外だった: 待ったまま止まらないよう、範囲の中の5枚を頼み直す。
        if phase == .waiting, pinnedUnit != nil, machine.queue.isEmpty,
           awaitedBatchID.flatMap({ machine.batches[$0]?.status }) != "requested" {
            await requestBatch()
        }
        if phase == .guide, !workbook.units.isEmpty {
            phase = .waiting
            await requestBatch()
        }
    }

    func dismissError() { actionError = nil }

    /// 5枚の依頼が失敗した画面の「もう一度」。
    func retryBatch() async {
        guard case .batchFailed = phase else { return }
        phase = .waiting
        await requestBatch(force: true)
    }

    private func commit(_ block: @escaping @Sendable (inout TimelineMachine) -> Void) async {
        do {
            try await ledger.commit { db in
                var machine = try TimelineMachine(loading: db)
                block(&machine)
                return (machine.events, ())
            }
            await reload()
        } catch {
            timelineLog.error("timeline commit failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// 自分で付けた ○× を書く。写真の採点と同じく、単元ホームの合格に数える答えなら単元ホームの台帳にも書く。
    private func commitSelfGrade(cardID: String, correct: Bool, seconds: Double, assisted: Bool) async -> String? {
        do {
            let id: String = try await ledger.commit { db in
                var machine = try TimelineMachine(loading: db)
                let recorded = machine.recordSelfGradeOutcome(cardID: cardID, correct: correct, seconds: seconds, assisted: assisted)
                var extra: [LedgerEvent] = []
                if let attempt = machine.attempts[recorded.id] {
                    extra = try TimelineTurns.unitHomeEvents(result: recorded.outcome, attempt: attempt, timeline: machine, db: db)
                }
                return (machine.events + extra, recorded.id)
            }
            await reload()
            return id
        } catch {
            timelineLog.error("timeline self-grade commit failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func commitValue<T: Sendable>(_ block: @escaping @Sendable (inout TimelineMachine) -> T) async -> T? {
        do {
            let value = try await ledger.commit { db in
                var machine = try TimelineMachine(loading: db)
                let value = block(&machine)
                return (machine.events, value)
            }
            await reload()
            return value
        } catch {
            timelineLog.error("timeline commit failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}

extension TimelineStore.Phase {
    /// ページの採点中なら、そのページの ID(ふつうの採点中は答案の ID なので、ページの記録があるかで分ける)。
    @MainActor var pageGradingID: String? {
        if case .grading(let id) = self { return id }
        return nil
    }
}

/// 解き方のステップを開く元。
struct TimelineShortcutRequest: Identifiable, Equatable {
    enum Source: Equatable {
        /// このページの結果の画面から(最後は「この解き方で1問」)。
        case result
        /// 戻ってきた問題で、2 回目の「あとで」(最後は「もう一度解く」)。
        case later
    }
    var cardID: String
    var source: Source
    var id: String { cardID + (source == .result ? ":result" : ":later") }
}

/// このページの結果の 1 行。
struct TimelinePageRow: Identifiable, Equatable {
    var number: Int
    var card: TimelineCardRecord
    var attempt: TimelineAttemptRecord?
    var postponed: Bool
    var skillName: String
    var offersShortcut: Bool
    var id: Int { number }
}
