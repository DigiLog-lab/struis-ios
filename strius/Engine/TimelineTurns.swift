import Foundation
import GRDB
import OSLog

private let timelineTurnLog = Logger(subsystem: "com.digiloglab.strius", category: "timeline-turns")

/// 学習タイムラインの AI のターン(Issue #46「5枚をまとめて作る呼び出し」「採点」「知識グラフ」)。今の構造化ターン
/// (`TurnPlan` → `ClaudeTurnRunner` → Messages API)に種類を足して回す。
///
/// 採点・出題・見直しは、キャッシュに乗せるため同じ順に並べる(2026-10-27):
/// 1. 基本指示(`prompt:base`・理想の動き・起こり得ること・道具の説明)= Claude の system の 1 つ目。3 つで 1 バイトも違わない
/// 2. 今日の記録(その日最初の単元とスキルの一覧、採点・見直し・申し出・足されたスキル)= system の 2 つ目以降、1 件 1 ブロック。
///    出来事ごとに書いた時点の文を台帳に保存し、後ろに足すだけ(`TimelineLogRecord`)
/// 3. 出力の形(JSON Schema の文)= 記録の後ろ
/// 4. 今回の仕事(1〜2 行)と、今回の材料 = 会話の最初の発話
/// 1 と 2 の最後に 1 時間のキャッシュの印を置く(`ClaudeRequestTranslator` の版 4)。作業フォルダの場所(処理ごとに違う)は
/// 先頭に入れない: 前の版は Skill を作業フォルダに置いていて、その場所が Skill の一覧として system に入り、毎回外れていた。
/// タイムラインの解く範囲(単元の固定)。nil は「おまかせ」(単元をまたいで出す)。端末ごとに持つ。
/// 固定すると、今の単元はその単元になり、5枚の依頼はその単元(と前提)のスキルだけに絞る。
nonisolated enum TimelineScope {
    static let defaultsKey = "timeline.scope.unit"

    static var unitID: String? {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap { $0.isEmpty ? nil : $0 } }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    /// 固定している単元(単元ホームに残っている時だけ)。
    static func pinnedUnit(workbook: WorkbookMachine) -> WorkbookUnitRecord? {
        unitID.flatMap { workbook.units[$0] }.flatMap { $0.status == "archived" ? nil : $0 }
    }

    /// カードの単元(小単元・スキルから引く)。引けなければ nil。
    static func unitID(of card: TimelineCardRecord, workbook: WorkbookMachine, timeline: TimelineMachine) -> String? {
        card.unitId ?? card.subunitId.flatMap { workbook.subunits[$0]?.unitId }
            ?? card.skills.lazy.compactMap { timeline.skills[$0].flatMap { TimelineGraphSchedule.unitID(of: $0, workbook: workbook) } }.first
    }

    /// 固定した単元の外のカードか。単元が引けないカードも外とみなす(固定して頼んだ5枚は単元を持つので残る)。
    /// 見直しが入れたお知らせ・問い(origin "review")は、答案についての話なので範囲で捨てない。
    static func isOutside(_ card: TimelineCardRecord, unitID: String, workbook: WorkbookMachine, timeline: TimelineMachine) -> Bool {
        if card.origin == "review" { return false }
        // スキルが他の単元のものだけなら、単元の印が付いていても外(固定して頼んでも、モデルが外の問題を返した時)。
        let skillUnits = Set(card.skills.compactMap { timeline.skills[$0].flatMap { TimelineGraphSchedule.unitID(of: $0, workbook: workbook) } })
        if !skillUnits.isEmpty, !skillUnits.contains(unitID) { return true }
        return self.unitID(of: card, workbook: workbook, timeline: timeline) != unitID
    }
}

nonisolated enum TimelineTurns {
    static let batchFailure = "次の問題を作れませんでした。"
    /// 紙の答案を採点できなかった時。手書きの答案には使わない(「撮ってください」とは言わない)。
    static let gradingFailure = "採点できませんでした。もう一度撮ってください。"
    /// 書く面の答案を採点できなかった時。
    static let inkGradingFailure = "採点できませんでした。もう一度送ってください。"
    /// 採点中に「止める」を押した時。
    static let stoppedGrading = "採点を止めました。もう一度送れます。"
    /// 書く面の画像を作れなかった時。
    static let inkExportFailure = "答案の画像を作れませんでした。もう一度送ってください。"
    /// 1段目(答えの読み取り)が時間切れや通信失敗で終わらなかった印。2段目で正解なら、スキルが2つ以上でも ○ を付ける。
    static let answerUnreadCause = "answer_unread"

    /// 採点できなかった時に学習者へ出す一言。書く面の答案には「撮ってください」と言わない。
    static func gradingFailureMessage(capturePath: String?) -> String {
        isInkCapture(capturePath) ? inkGradingFailure : gradingFailure
    }

    /// モデルの講評を、書く面の答案ではカメラの言葉(「撮ってください」「明るい場所で」)に置き換えない。
    static func learnerFacingFeedback(capturePath: String?, comment: String, fallback: String) -> String {
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if isInkCapture(capturePath), trimmed.isEmpty || asksForAPhoto(trimmed) { return fallback }
        return trimmed.isEmpty ? fallback : trimmed
    }

    /// 手書きの答案に出してはいけない、写真を撮り直す言葉。
    static func asksForAPhoto(_ text: String) -> Bool {
        text.contains("撮ってください") || text.contains("撮り直して") || text.contains("もう一度撮って") || text.contains("明るい場所")
    }
    /// 行は `requested` のまま、働いているターンが無くなった5枚の依頼を閉じる時の理由(台帳に残す)。
    static let abandonedBatch = "abandoned: no turn was working on this batch"

    /// 5枚の依頼が失敗した理由を、学習者に見せる一言にする(台帳の理由は英語の記録のまま)。
    /// 分からない理由は、そのまま出す(何が起きたかを隠さない)。
    static func batchFailureReason(_ error: String) -> String {
        let trimmed: String = error.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        if trimmed == "interrupted" { return "止めました。" }
        if trimmed == abandonedBatch { return "作っている途中で処理が止まっていました。" }
        if trimmed.hasPrefix("time limit") { return "時間内に問題が届かなかったので止めました。" }
        if trimmed == "unreadable batch" { return "AI の返事を問題として読めませんでした。" }
        if trimmed.hasPrefix("no acceptable cards") { return "使える問題が 1 つもありませんでした。" }
        return trimmed
    }

    /// 採点・出題・見直しの考える深さ(3 つで揃える。深さが違うとキャッシュが分かれることがある。2026-10-27)。
    static let tutorEffort = "medium"

    // MARK: - 先頭(採点・出題・見直しで共通)

    /// 今の単元(固定していればその単元。でなければ直近のカードの単元、なければ単元ホームの最初の単元)。
    static func currentUnit(workbook: WorkbookMachine, timeline: TimelineMachine) -> WorkbookUnitRecord? {
        if let pinned = TimelineScope.pinnedUnit(workbook: workbook) { return pinned }
        let recentUnit = timeline.orderedAttempts.reversed().lazy.compactMap { timeline.cards[$0.cardId] }.compactMap { card -> String? in
            card.unitId ?? card.subunitId.flatMap { workbook.subunits[$0]?.unitId }
        }.first
        return recentUnit.flatMap { workbook.units[$0] } ?? workbook.orderedUnits().first
    }

    /// 今の単元と小単元、その単元の「できること」(スキル)の名前と ID(依存関係は含めない)。今日の記録の最初の 1 件に入れる。
    static func sharedContext(workbook: WorkbookMachine, timeline: TimelineMachine) -> String {
        guard let unit = currentUnit(workbook: workbook, timeline: timeline) else { return "" }
        let skills = unitSkills(unit.id, workbook: workbook, timeline: timeline)
        return TimelineLogText.context(unit: unit, subunits: workbook.orderedSubunits(unitID: unit.id), skills: skills, changed: false)
    }

    static func unitSkills(_ unitID: String, workbook: WorkbookMachine, timeline: TimelineMachine) -> [TimelineSkillRecord] {
        timeline.activeSkills.filter { skill in skill.unitId == nil || TimelineGraphSchedule.unitID(of: skill, workbook: workbook) == unitID }
    }

    /// 依頼を組む前に、今日の記録に足りない分を足す(台帳に書く同じ書き込みの中で)。
    /// - その日最初の依頼: 今の単元とスキルの一覧(その日の先頭に入れる)
    /// - 単元が変わった: 新しい単元とスキルの一覧
    /// - 今の単元にスキルが足された: 足された分だけ
    /// - まだ記録に無い、結果の出た今日の答案(この版より前に解いた答案)
    static func syncLog(workbook: WorkbookMachine, timeline: inout TimelineMachine) {
        timeline.logMissedAttempts()
        guard let unit = currentUnit(workbook: workbook, timeline: timeline) else { return }
        let entries = timeline.todayLog
        let skills = unitSkills(unit.id, workbook: workbook, timeline: timeline)
        let lastUnit = entries.last { $0.kind == "context" || $0.kind == "unit" }?.unitId
        if !entries.contains(where: { $0.kind == "context" }) {
            timeline.appendLog(kind: "context", unitID: unit.id, skillIDs: skills.map(\.id),
                               text: TimelineLogText.context(unit: unit, subunits: workbook.orderedSubunits(unitID: unit.id), skills: skills, changed: false), first: true)
        } else if lastUnit != unit.id {
            timeline.appendLog(kind: "unit", unitID: unit.id, skillIDs: skills.map(\.id),
                               text: TimelineLogText.context(unit: unit, subunits: workbook.orderedSubunits(unitID: unit.id), skills: skills, changed: true))
        } else {
            let listed = Set(entries.flatMap(\.skillIds))
            let added = skills.filter { !listed.contains($0.id) }
            if !added.isEmpty {
                timeline.appendLog(kind: "skills", unitID: unit.id, skillIDs: added.map(\.id), text: TimelineLogText.skillsAdded(added))
            }
        }
    }

    /// 今日の記録(採点・出題・見直しのどの依頼にも付ける)。保存済みの文を保存した順に並べるだけで、答案の今の状態から
    /// 作り直さない(前に送った分が 1 バイトも変わらず先頭に残る)。1 件ごとに `ClaudeTranslation.blockSeparator` で区切り、
    /// 終わりに `ClaudeTranslation.logEnd` を置く。Claude への変換(版 4)で 1 件 1 ブロックにする。
    static func answerLog(timeline: TimelineMachine) -> String {
        let entries = timeline.todayLog
        let parts = ["# 今日の記録"] + (entries.isEmpty ? ["まだありません。"] : entries.map(\.text))
        return parts.joined(separator: ClaudeTranslation.blockSeparator) + ClaudeTranslation.logEnd
    }

    /// 採点・出題・見直しのスレッド。基本指示(system の 1 つ目: `prompt:base`・`timeline_shared`・道具の説明)は 3 つで
    /// 1 バイトも違わない。今日の記録は developer 指示に入れる(system の 2 つ目以降、1 件 1 ブロック)。
    static func tutorThread(composer: TurnComposer, planID: String, workbook: WorkbookMachine, timeline: TimelineMachine) async throws -> TurnPlan.ThreadSpec {
        let model = await composer.assets.model(TimelineModels.role)
        let effort = tutorEffort
        let shared = try await composer.assets.text("prompt:timeline_shared")
        // 道具の説明は今日の記録の前に置く(採点・出題・見直しでは developer 指示に足さない)。
        let base = try await composer.assets.ref("prompt:base", append: shared + "\n\n" + NativeToolRouter.instructions)
        return TurnPlan.ThreadSpec(
            codexThreadID: nil, mode: .start, cwd: TurnPlan.guestWorkspace(id: planID), model: model.model, effort: effort,
            ephemeral: true, baseInstructions: base, developerInstructions: nil,
            developerText: answerLog(timeline: timeline), injectDeveloperOnResume: false, config: TurnComposer.structuredConfig(effort: effort), lastTurnID: nil,
            provider: model.provider
        )
    }

    /// 新しい形(`TimelinePlanMode`)の採点のスレッド: 基本指示は今までと同じで、今日の記録の代わりに Opus の計画と
    /// スキルの一覧を入れる。1 時間以内に使ったスレッドがあれば、その続き(会話の履歴を持つ)。
    static func sessionThread(composer: TurnComposer, planID: String, workbook: WorkbookMachine, timeline: TimelineMachine) async throws -> TurnPlan.ThreadSpec {
        let (base, developer, planRow) = try await sessionPrefix(composer: composer, workbook: workbook, timeline: timeline)
        let effort = tutorEffort
        // 新しい計画が届いた後は、前の計画のスレッドを続けない(計画は先頭に入っているので、次の採点から新しいスレッドにする)。
        // 別の採点がスレッドを使っている間は、このターンは新しいスレッドで採点する(同じスレッドを 2 つのターンが同時に続けない)。
        let stored = TimelinePlanMode.session(planID: planRow?.id)
        let thread = TimelinePlanMode.reserve(turnID: planID) ? stored : nil
        TimelinePlanMode.remember(turnID: planID, planID: planRow?.id)
        return TurnPlan.ThreadSpec(
            codexThreadID: thread, mode: thread == nil ? .start : .resume, cwd: TurnPlan.guestWorkspace(id: planID), model: TimelinePlanMode.sessionModel,
            effort: effort, ephemeral: false, baseInstructions: base, developerInstructions: nil, developerText: developer,
            injectDeveloperOnResume: false, config: TurnComposer.structuredConfig(effort: effort), lastTurnID: nil, provider: .anthropic
        )
    }

    /// 新しい形の出題(5枚)のスレッド: 先頭は採点の続くスレッドと 1 バイトも同じにして(キャッシュを読む)、毎回新しく始める
    /// (採点と同時に走ることがあるので、続くスレッドには入れない)。直近の答案は材料の `recent_answers` で渡す。
    static func planBatchThread(composer: TurnComposer, planID: String, workbook: WorkbookMachine, timeline: TimelineMachine) async throws -> TurnPlan.ThreadSpec {
        let (base, developer, _) = try await sessionPrefix(composer: composer, workbook: workbook, timeline: timeline)
        let effort = tutorEffort
        return TurnPlan.ThreadSpec(
            codexThreadID: nil, mode: .start, cwd: TurnPlan.guestWorkspace(id: planID), model: TimelinePlanMode.sessionModel,
            effort: effort, ephemeral: true, baseInstructions: base, developerInstructions: nil, developerText: developer,
            injectDeveloperOnResume: false, config: TurnComposer.structuredConfig(effort: effort), lastTurnID: nil, provider: .anthropic
        )
    }

    /// 新しい形の先頭: 基本指示(今までと同じ)と、Opus の計画・Opus を呼ぶ決まり・今の単元とスキルの一覧。
    static func sessionPrefix(composer: TurnComposer, workbook: WorkbookMachine, timeline: TimelineMachine) async throws
        -> (base: TurnPlan.AssetRef, developer: String, planRow: TimelineBatchRecord?) {
        let shared = try await composer.assets.text("prompt:timeline_shared")
        let base = try await composer.assets.ref("prompt:base", append: shared + "\n\n" + NativeToolRouter.instructions)
        let planRow = TimelinePlanMode.latestPlanRow(timeline)
        let plan = planRow?.request["plan"]?.stringValue ?? "まだありません。"
        let context = sharedContext(workbook: workbook, timeline: timeline)
        let escalate = try await composer.assets.text("prompt:timeline_session_escalate").trimmingCharacters(in: .whitespacesAndNewlines)
        let developer = ["# この生徒の計画(上位の先生が書いたもの)\n\n" + plan + "\n\n" + escalate, context.isEmpty ? "# 今の単元\n\nまだありません。" : context]
            .joined(separator: ClaudeTranslation.blockSeparator)
        return (base, developer, planRow)
    }

    /// 知識グラフの依頼のスレッド(上位モデル。採点・出題とは先頭を共有しない)。
    /// 基本指示は、どの依頼でも同じ部分(`prompt:base`・`timeline_shared`)と、学習者の単元とスキルの一覧(スキルが増えるたびに
    /// 変わる)を `ClaudeTranslation.fixedEnd` で分ける。同じ部分だけが 1 時間のキャッシュに入り、続けて送る依頼がそれを読む。
    static func thread(composer: TurnComposer, planID: String, instructions: String, role: String, workbook: WorkbookMachine, timeline: TimelineMachine) async throws -> TurnPlan.ThreadSpec {
        let model = await composer.assets.model(role)
        let shared = try await composer.assets.text("prompt:timeline_shared")
        let base = try await composer.assets.ref("prompt:base", append: shared + ClaudeTranslation.fixedEnd + sharedContext(workbook: workbook, timeline: timeline))
        return TurnPlan.ThreadSpec(
            codexThreadID: nil, mode: .start, cwd: TurnPlan.guestWorkspace(id: planID), model: model.model, effort: model.effort,
            ephemeral: true, baseInstructions: base, developerInstructions: try await composer.assets.ref(instructions),
            developerText: nil, injectDeveloperOnResume: false, config: TurnComposer.structuredConfig(effort: model.effort), lastTurnID: nil,
            provider: model.provider
        )
    }

    /// 作業フォルダには何も置かない(Skill の本文は先頭の「道具」に書き、tool は直接呼ぶ)。
    static let workspace = TurnPlan.WorkspaceSpec(files: [], dirs: [])

    /// 会話の最初の発話: 今回の仕事と、今回の材料。`repair` は前の返事が決まった形に合わなかった理由(1 回だけ頼み直す時)。
    static func turnText(task: String, materials: LedgerJSON, repair: String? = nil) -> String {
        var text = task.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n# 今回の材料\n\n" + TurnComposer.dump(materials)
        if let repair, !repair.isEmpty {
            text += "\n\n# 前の返事について\n\n同じ仕事の前の返事は、決まった形として読めませんでした(\(repair))。同じ仕事を、決まった形の JSON 1 つだけでもう一度答えてください。"
        }
        return text
    }

    /// 返事が決まった形として読めなかった理由(頼み直す時に添える)。
    static func parseProblem(_ error: Error, text: String) -> String {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "返事が空でした" }
        switch error {
        case DecodingError.dataCorrupted(let context):
            return "JSON として読めません: " + context.debugDescription
        case DecodingError.keyNotFound(let key, let context):
            return "項目 " + (context.codingPath.map(\.stringValue) + [key.stringValue]).joined(separator: ".") + " がありません"
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            return "項目 " + context.codingPath.map(\.stringValue).joined(separator: ".") + " の型が違います: " + context.debugDescription
        default:
            return String(String(describing: error).prefix(300))
        }
    }

    // MARK: - 5枚

    /// 5枚を頼んだ時点の、先へ進む判定から決まる材料(Issue #154)。依頼の行(`request`)に書いて残し、AI への材料と
    /// 受け取りの検査の両方がこの同じ値を使う(頼んでから届くまでに答案が増えても、検査がずれないように)。
    static let progressKeys: Set<String> = ["skill_level_caps", "goal_ready", "goal_cleared", "needs_evidence", "surprise_due", "stuck_today", "step_ahead"]

    static func progressRequest(workbook: WorkbookMachine, timeline: TimelineMachine) -> [String: LedgerJSON] {
        let pinned = TimelineScope.pinnedUnit(workbook: workbook)
        let subunitIDs = workbook.orderedSubunits(unitID: pinned?.id, status: "active").map(\.id)
        let goals = timeline.goalStates(subunitIDs: subunitIDs)
        let caps = timeline.skillLevelCaps
        // 範囲を固定している時は、出せるスキル(`batchRequest` の allowed_skill_ids)と同じ範囲に絞る(範囲の外を必ず入れさせない)。
        let inScope: (String) -> Bool = { id in
            guard let pinned, let skill = timeline.skills[id] else { return true }
            return TimelineGraphSchedule.unitID(of: skill, workbook: workbook) == pinned.id
        }
        var fields: [String: LedgerJSON] = [
            "skill_level_caps": .object(caps.mapValues { .number(Double($0)) }),
            "goal_ready": .array(goals.filter { $0.ready && !$0.cleared && inScope($0.goalID) }.map { .string($0.goalID) }),
            "goal_cleared": .array(goals.filter(\.cleared).map { .string($0.goalID) }),
            "needs_evidence": .array(Array(Set(goals.flatMap(\.needsEvidence))).filter(inScope).sorted().map(LedgerJSON.string)),
            "surprise_due": .array(timeline.surpriseDueSkills.filter(inScope).prefix(TimelineRules.requiredSurpriseCards).map(LedgerJSON.string)),
            "stuck_today": .array(timeline.stuckSkills.filter { inScope($0.skill) }.map { .object(["skill_id": .string($0.skill), "failed_forms": .array($0.typeNames.map(LedgerJSON.string))]) }),
        ]
        // 区切りの直後の次の 1 枚(`-timeline-step-up NO` の時は渡さない): 区切りが近いスキルと、その次に要るスキルを渡して、
        // 区切りの直後に出す 1 枚を5枚の中に先に用意してもらう。無い時は欄ごと入れない(今まで通りの材料になる)。
        if TimelineRules.isStepUpEnabled {
            let ahead: [TimelineStepAhead] = timeline.stepAhead(inScope: inScope)
            if !ahead.isEmpty {
                fields["step_ahead"] = .array(ahead.map { row in
                    .object(["skill_id": .string(row.skillID), "next_skill_ids": .array(row.nextSkillIDs.map(LedgerJSON.string))])
                })
            }
        }
        return fields
    }

    /// 5枚を頼む時に渡す材料。直近の結果は今日の記録にあるので、ここには入れない。
    static func batchRequest(workbook: WorkbookMachine, timeline: TimelineMachine, batch: TimelineBatchRecord) -> LedgerJSON {
        let attempts = timeline.orderedAttempts
        let usedSkills = Set(attempts.suffix(10).compactMap { timeline.cards[$0.cardId] }.flatMap(\.skills))
        let unit = currentUnit(workbook: workbook, timeline: timeline)
        let pinned = TimelineScope.pinnedUnit(workbook: workbook)
        // 固定中は、その単元(と前提。前提の点は求めた点の単元を継ぐ)のスキルだけを出せるようにする。
        let allowedSkills = pinned.map { pin in
            timeline.activeSkills.filter { skill in TimelineGraphSchedule.unitID(of: skill, workbook: workbook) == pin.id }
        } ?? timeline.activeSkills
        // 先へ進む判定から決まる材料は、頼んだ時に依頼の行に書いたもの(前の版の依頼の行には無いので、その時はここで計算する)。
        let progress: [String: LedgerJSON] = batch.request["goal_ready"] == nil ? progressRequest(workbook: workbook, timeline: timeline)
            : (batch.request.objectValue ?? [:]).filter { progressKeys.contains($0.key) }
        let cleared = timeline.clearedSkills
        let caps = progress["skill_level_caps"]?.objectValue ?? [:]
        let stepAhead: [LedgerJSON] = progress["step_ahead"]?.arrayValue ?? []
        let mustShow = Set((["goal_ready", "needs_evidence", "surprise_due"].flatMap { progress[$0]?.arrayValue ?? [] }).compactMap(\.stringValue)
            + (progress["stuck_today"]?.arrayValue ?? []).compactMap { $0["skill_id"]?.stringValue }
            + stepAhead.compactMap { $0["skill_id"]?.stringValue } + stepAhead.flatMap { ($0["next_skill_ids"]?.arrayValue ?? []).compactMap(\.stringValue) })
        let skillRows = allowedSkills.filter { mustShow.contains($0.id) || usedSkills.contains($0.id) || (unit != nil && TimelineGraphSchedule.unitID(of: $0, workbook: workbook) == unit?.id) }
            .sorted { mustShow.contains($0.id) && !mustShow.contains($1.id) }.prefix(30).map { skill -> LedgerJSON in
            var row: [String: LedgerJSON] = [
                "id": .string(skill.id), "status": .string(TimelineGraph.statusLabels[skill.status] ?? skill.status),
                "attempts": .number(Double(skill.attempts)), "cleared": .bool(cleared.contains(skill.id)),
            ]
            if let cap = caps[skill.id] { row["level_cap"] = cap }
            return .object(row)
        }
        var flow: [String: LedgerJSON] = [:]
        if let lastCard = attempts.last.flatMap({ timeline.cards[$0.cardId] }), let chain = TimelineRules.chainPosition(lastCard) {
            flow["chain"] = .object(["position": .number(Double(chain.position)), "total": .number(Double(chain.total)), "card_id": .string(lastCard.id)])
        }
        if let resume = TimelineRules.resumeCard(cards: Array(timeline.cards.values), attempts: attempts, today: timeline.today) {
            flow["resume_from_yesterday"] = .string(resume.prompt)
        }
        let splits = timeline.changes.values.filter { $0.kind == "split_requested" && !$0.reviewed }.map(\.detail)
        let placement = timeline.changes.values.filter { $0.kind == "build" }.max { $0.createdAt < $1.createdAt }?.detail["start_node_id"]
        var request: [String: LedgerJSON] = [
            "count": .number(Double(TimelineRules.batchSize)),
            "accuracy_last_10": batch.accuracy.map { .number(($0 * 100).rounded() / 100) } ?? .null,
            "level_cap": batch.levelCap.map { .number(Double($0)) } ?? .null,
            "skills": .array(Array(skillRows)),
            "allowed_skill_ids": .array(allowedSkills.map { .string($0.id) }),
            // 段の上限は全部渡す(`skills` は 30 行までに絞るので、そこに無いスキルの上限も、受け取る時には確かめるため)。
            "skill_level_caps": .object(caps.filter { id, _ in allowedSkills.contains { $0.id == id } }),
            "flow": .object(flow),
            "goal_ready": progress["goal_ready"] ?? .emptyArray,
            "goal_cleared": progress["goal_cleared"] ?? .emptyArray,
            "needs_evidence": progress["needs_evidence"] ?? .emptyArray,
            "surprise_due": progress["surprise_due"] ?? .emptyArray,
            "stuck_today": progress["stuck_today"] ?? .emptyArray,
            "split_requests": .array(splits),
            "subunits": .array(workbook.orderedSubunits(unitID: pinned?.id, status: "active").map { .object(["id": .string($0.id), "title": .string($0.title), "unit": .string(workbook.units[$0.unitId]?.title ?? "")]) }),
        ]
        if !stepAhead.isEmpty { request["step_ahead"] = .array(stepAhead) }
        if attempts.isEmpty, let placement, placement != .null { request["placement_start"] = placement }
        if let pinned {
            request["scope"] = .object(["unit_id": .string(pinned.id), "unit_title": .string(pinned.title)])
        }
        if !batch.rejected.isEmpty { request["rejected_last_time"] = .array(batch.rejected.map(LedgerJSON.string)) }
        return .object(request)
    }

    /// 詰まりの兆し(1行)。同じ点で × が2回続いた時の、その点と誤答の種類。
    static func stuckLine(timeline: TimelineMachine) -> String? {
        let graded = timeline.orderedAttempts.filter { $0.verdict == "correct" || $0.verdict == "wrong" }.suffix(2)
        guard graded.count == 2, graded.allSatisfy({ $0.verdict == "wrong" }) else { return nil }
        let cards = graded.compactMap { timeline.cards[$0.cardId] }
        let shared = Set(cards.first?.skills ?? []).intersection(cards.last?.skills ?? [])
        guard let skillID = shared.sorted().first else { return "× が2回続いた" }
        let name = timeline.skills[skillID]?.name ?? skillID
        let kinds = graded.last.map { TimelineMachine.errorEntries($0).compactMap { $0["kind"]?.stringValue } } ?? []
        return "\(name)(\(skillID))で × が2回続いた。" + (kinds.isEmpty ? "" : "誤答の種類は " + kinds.joined(separator: "・"))
    }

    static func batch(composer: TurnComposer, planID: String, batchID: String, workbook: WorkbookMachine, timeline: TimelineMachine, repair: String? = nil) async throws -> TurnPlan {
        guard let batch = timeline.batches[batchID] else { throw LedgerError.notFound("timeline batch") }
        var request = batchRequest(workbook: workbook, timeline: timeline, batch: batch)
        var task: String = try await composer.assets.text("prompt:timeline_instructions")
        let thread: TurnPlan.ThreadSpec
        if TimelinePlanMode.isOn {
            // 新しい形: 今日の記録の代わりに、先頭の計画と、直近の答案(今日の記録の答案の行)で選ぶ。
            thread = try await planBatchThread(composer: composer, planID: planID, workbook: workbook, timeline: timeline)
            if case .object(var fields) = request {
                fields["recent_answers"] = .array(TimelinePlanMode.recentAnswers(timeline).map(LedgerJSON.string))
                request = .object(fields)
            }
            task = task.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + TimelinePlanMode.batchNote
        } else {
            thread = try await tutorThread(composer: composer, planID: planID, workbook: workbook, timeline: timeline)
        }
        return TurnPlan(
            id: planID, kind: .timelineBatch, round: repair == nil ? 1 : 2,
            thread: thread,
            turn: TurnPlan.TurnSpec(text: turnText(task: task, materials: request, repair: repair), images: [],
                                    outputSchema: try await composer.assets.json("schema:timeline_batch"), sandboxPolicy: "dangerFullAccess"),
            workspace: workspace, delegation: nil, collect: [], limits: .structured
        )
    }

    // MARK: - 採点

    /// 採点の材料: 答案の画像のほかに、問題・正しい答え・出題時の解き方の手順(参考として)。
    static func gradingRequest(attempt: TimelineAttemptRecord, card: TimelineCardRecord) -> LedgerJSON {
        var request: [String: LedgerJSON] = [
            "attempt_id": .string(attempt.id), "card_id": .string(card.id), "kind": .string(card.kind),
            "problem": .string(card.payload["problem"]?.stringValue ?? card.prompt), "math": .string(card.math), "question": .string(card.question),
            "answer_key": .string(card.answerKey),
            "steps_for_reference": card.payload["steps"] ?? .emptyArray,
        ]
        // 図形の問題は、生徒が見た図(点の座標・印を付けた角)も渡す。答案の「∠ABC」がどの角かは図で決まる。
        if let figure = card.payload["figure"], TimelineFigure(figure) != nil { request["figure"] = figure }
        // ページ単位の撮影: 写真はページ全体なので、どの番号の所を見るかを伝える。
        if let number = attempt.pageNumber {
            let label = TimelinePageRules.label(number, warmup: card.origin == TimelineWarmup.origin)
            request["page_number"] = .string(label)
            request["page_note"] = .string("写真は1ページ全体です。\(label) の部分だけを見て採点してください。ほかの番号の答えは見ないでください。")
        }
        switch TimelineCards.Kind(rawValue: card.kind) {
        case .fillLine:
            request["lines"] = card.payload["lines"] ?? .emptyArray
            request["hidden_line_index"] = card.payload["hidden"] ?? .null
            request["note"] = .string("生徒が書いたのは、隠した 1 行だけです。")
        case .inverse:
            request["target_vertex"] = card.payload["vertex"] ?? .null
            request["note"] = .string("正しい答えは 1 つではありません。")
        default: break
        }
        return .object(request)
    }

    static func grading(composer: TurnComposer, planID: String, attemptID: String, workbook: WorkbookMachine, timeline: TimelineMachine, repair: String? = nil) async throws -> TurnPlan {
        guard let attempt = timeline.attempts[attemptID], let card = timeline.cards[attempt.cardId], let path = attempt.capturePath else {
            throw LedgerError.notFound("timeline attempt")
        }
        let ext = (path as NSString).pathExtension.isEmpty ? "jpg" : (path as NSString).pathExtension
        let image = TurnPlan.ImageRef(path: "tutor_desk/inbox/timeline/\(attemptID).\(ext)", hostPath: StruisPaths.captures.appendingPathComponent(path).path,
                                      maxDimension: TimelineCaptureImage.requestMaxDimension)
        // 書く面の答案は、採点と同じ返事で赤ペンの場所も返させる(結果の画面で判定と一緒に出す。2026-11-09)。
        var task: String = try await composer.assets.text("prompt:timeline_grading_instructions")
        var schema: LedgerJSON = try await composer.assets.json("schema:timeline_grading")
        if isInkCapture(path) {
            task = task.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + (try await composer.assets.text("prompt:timeline_grading_red_pen"))
            schema = withRedPen(schema, marks: try await composer.assets.json("schema:timeline_grading_red_pen"))
        }
        // 新しい形: 計画の `escalate_when` に当たった時に、上位の先生(Opus)を呼ぶ理由を返させる(決まりはスレッドの先頭に置き、
        // 今回の仕事は今までと同じにする。2026-11-16 に今回の仕事へ足した時は、誤答で答案を拡大しなくなった)。
        if TimelinePlanMode.isOn {
            schema = TimelinePlanMode.withEscalation(schema)
        }
        // 読み取りの書き写しがあれば、それを答案として採点させる。画像は赤ペンの場所を決める書く面の答案にだけ付ける。
        var materials = gradingRequest(attempt: attempt, card: card)
        var images = [image]
        if usesReaderTranscript(attempt) {
            task = task.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + (try await composer.assets.text("prompt:timeline_grading_from_reader"))
            if case .object(var fields) = materials {
                fields["reader"] = .object(["transcript": .string(attempt.transcript ?? ""), "learner_answer": .string(attempt.learnerAnswer)])
                materials = .object(fields)
            }
            if !isInkCapture(path) { images = [] }
        }
        return TurnPlan(
            id: planID, kind: .timelineGrading, round: repair == nil ? 1 : 2,
            thread: TimelinePlanMode.isOn
                ? try await sessionThread(composer: composer, planID: planID, workbook: workbook, timeline: timeline)
                : try await tutorThread(composer: composer, planID: planID, workbook: workbook, timeline: timeline),
            turn: TurnPlan.TurnSpec(text: turnText(task: task, materials: materials, repair: repair),
                                    images: images, outputSchema: schema, sandboxPolicy: "dangerFullAccess"),
            workspace: workspace, delegation: nil, collect: [], limits: .structured
        )
    }

    // MARK: - 答えの読み取り(Issue #101)

    /// 答えの読み取りで ○ にした答案のメモ(今日の記録に載り、見直し・出題が読む)。
    static let answerOnlyNote = "最後の答えを正しい答えの式と照合して ○ にしました。途中の行は読んでいません。"

    /// 写真の答案を最初に回すターン: いつも答えの読み取り(Sonnet が字を書き写す)。正しい答えの式があるふつうの問題は、
    /// 最後の答えが一致すればそこで ○。それ以外は書き写しを付けて採点に回す(2026-11-17)。
    static func firstGradingKind(for card: TimelineCardRecord) -> TurnPlan.Kind {
        .timelineAnswer
    }

    /// 答えの読み取りで ○ にできるカード(正しい答えの式があるふつうの問題)。
    static func answerCanMatch(_ card: TimelineCardRecord) -> Bool {
        card.kind == TimelineCards.Kind.solve.rawValue && !card.answerExpr.isEmpty
    }

    /// 読み取りの書き写しを採点に渡すか: 採点待ちの答案で、読み取りが書き写しを残した時。読めなかった答案は今までどおり
    /// 画像で採点する。採点済みの答案の `transcript` は採点したモデルの書き起こしなので使わない。
    static func usesReaderTranscript(_ attempt: TimelineAttemptRecord) -> Bool {
        attempt.verdict == "grading" && !(attempt.transcript ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 答えの読み取りの返事。
    nonisolated struct AnswerRead: Codable, Sendable {
        var readable: Bool
        var learnerAnswer: String
        /// 答案の行の書き写し(採点のターンに画像の代わりに渡す)。
        var transcript: String = ""
        enum CodingKeys: String, CodingKey {
            case readable
            case learnerAnswer = "learner_answer"
            case transcript
        }
        init(readable: Bool, learnerAnswer: String, transcript: String = "") {
            self.readable = readable
            self.learnerAnswer = learnerAnswer
            self.transcript = transcript
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            readable = try c.decodeIfPresent(Bool.self, forKey: .readable) ?? false
            learnerAnswer = try c.decodeIfPresent(String.self, forKey: .learnerAnswer) ?? ""
            transcript = try c.decodeIfPresent(String.self, forKey: .transcript) ?? ""
        }
        static func parse(_ text: String) throws -> AnswerRead {
            try TimelineReply.decode(AnswerRead.self, from: text)
        }
    }

    /// 答えの読み取りの材料: 何を答える問題かだけ。正しい答えは渡さない(読み取りが正しい答えに引っ張られないように)。
    static func answerRequest(attempt: TimelineAttemptRecord, card: TimelineCardRecord) -> LedgerJSON {
        .object([
            "attempt_id": .string(attempt.id),
            "problem": .string(card.payload["problem"]?.stringValue ?? card.prompt), "math": .string(card.math), "question": .string(card.question),
        ])
    }

    /// 答えの読み取りのターン。採点・出題・見直しとは先頭を共有しない短い依頼(今日の記録も道具も付けない)で、考える深さは
    /// いちばん浅くする。待ち時間は、考える分と書き起こし・メモ・コメントを書く分が無くなる。
    static func answer(composer: TurnComposer, planID: String, attemptID: String, timeline: TimelineMachine) async throws -> TurnPlan {
        guard let attempt = timeline.attempts[attemptID], let card = timeline.cards[attempt.cardId], let path = attempt.capturePath else {
            throw LedgerError.notFound("timeline attempt")
        }
        let ext = (path as NSString).pathExtension.isEmpty ? "jpg" : (path as NSString).pathExtension
        let image = TurnPlan.ImageRef(path: "tutor_desk/inbox/timeline/\(attemptID).\(ext)", hostPath: StruisPaths.captures.appendingPathComponent(path).path,
                                      maxDimension: TimelineCaptureImage.requestMaxDimension)
        let model = await composer.assets.model(TimelineModels.role)
        let effort = "low"
        let thread = TurnPlan.ThreadSpec(
            codexThreadID: nil, mode: .start, cwd: TurnPlan.guestWorkspace(id: planID), model: TimelineModels.readerModel, effort: effort,
            ephemeral: true, baseInstructions: try await composer.assets.ref("prompt:timeline_answer_instructions"), developerInstructions: nil,
            developerText: "Answer only with one JSON object matching the supplied output schema.",
            injectDeveloperOnResume: false, config: TurnComposer.structuredConfig(effort: effort), lastTurnID: nil,
            provider: model.provider
        )
        return TurnPlan(
            id: planID, kind: .timelineAnswer, round: 1, thread: thread,
            turn: TurnPlan.TurnSpec(text: TurnComposer.dump(answerRequest(attempt: attempt, card: card)), images: [image],
                                    outputSchema: try await composer.assets.json("schema:timeline_answer"), sandboxPolicy: "dangerFullAccess"),
            workspace: workspace, delegation: nil, collect: [], limits: .structured
        )
    }

    // MARK: - ページの読み取り(ページ単位の撮影、2026-12-14)

    /// ページの読み取りの材料: ページで解いた問題の一覧(あとでの問題は入れない)。正しい答えは渡さない。
    static func pageReadRequest(page: TimelinePageRecord, timeline: TimelineMachine) -> LedgerJSON {
        let problems: [LedgerJSON] = page.slots.filter { !$0.postponed }.sorted { $0.number < $1.number }.compactMap { slot in
            guard let card = timeline.cards[slot.cardId] else { return nil }
            var item: [String: LedgerJSON] = [
                "number": .number(Double(slot.number)),
                "problem": .string(card.payload["problem"]?.stringValue ?? [card.prompt, card.question].filter { !$0.isEmpty }.joined(separator: " ")),
                "math": .string(card.math),
                "has_shortcut": .bool(TimelineShortcut(card.payload["shortcut"]) != nil),
            ]
            if page.isWarmup { item["label"] = .string(TimelinePageRules.label(slot.number, warmup: true)) }
            return .object(item)
        }
        return .object(["page_id": .string(page.id), "problems": .array(problems)])
    }

    /// ページの読み取りのターン。答えの読み取り(#101)と同じく、先頭を共有しない短い依頼で、考える深さはいちばん浅くする。
    static func pageRead(composer: TurnComposer, planID: String, pageID: String, timeline: TimelineMachine) async throws -> TurnPlan {
        guard let page = timeline.pages[pageID], let path = page.capturePath else { throw LedgerError.notFound("timeline page") }
        let ext = (path as NSString).pathExtension.isEmpty ? "jpg" : (path as NSString).pathExtension
        let image = TurnPlan.ImageRef(path: "tutor_desk/inbox/timeline/\(pageID).\(ext)", hostPath: StruisPaths.captures.appendingPathComponent(path).path,
                                      maxDimension: TimelineCaptureImage.requestMaxDimension)
        let model = await composer.assets.model(TimelineModels.role)
        let effort = "low"
        let thread = TurnPlan.ThreadSpec(
            codexThreadID: nil, mode: .start, cwd: TurnPlan.guestWorkspace(id: planID), model: TimelineModels.readerModel, effort: effort,
            ephemeral: true, baseInstructions: try await composer.assets.ref("prompt:timeline_page_read_instructions"), developerInstructions: nil,
            developerText: "Answer only with one JSON object matching the supplied output schema.",
            injectDeveloperOnResume: false, config: TurnComposer.structuredConfig(effort: effort), lastTurnID: nil,
            provider: model.provider
        )
        return TurnPlan(
            id: planID, kind: .timelinePageRead, round: 1, thread: thread,
            turn: TurnPlan.TurnSpec(text: TurnComposer.dump(pageReadRequest(page: page, timeline: timeline)), images: [image],
                                    outputSchema: try await composer.assets.json("schema:timeline_page_read"), sandboxPolicy: "dangerFullAccess"),
            workspace: workspace, delegation: nil, collect: [], limits: .structured
        )
    }

    /// ページの写真が読めなかった時の言葉(撮り直してもらう)。
    static let pageUnreadable = "ページ全体が写るように撮り直してください。"

    /// 読み取った答えが正しい答えの式と一致したか(ページの読み取りの 1 問分)。
    static func pageAnswerMatches(_ answer: PageRead.Answer, card: TimelineCardRecord) -> Bool {
        answerMatches(AnswerRead(readable: answer.readable, learnerAnswer: answer.learnerAnswer, transcript: answer.transcript), card: card)
    }

    /// 読み取った答えが正しい答えの式と一致したか。読めない・式として比べられない・一致しない時は nil か false。
    static func answerMatches(_ read: AnswerRead, card: TimelineCardRecord) -> Bool {
        guard read.readable else { return false }
        return TimelineCards.gradeWritten(card, learnerExpr: read.learnerAnswer) == true
    }

    // MARK: - 赤ペン

    /// 書く面から送った答案の画像の名前の頭(紙を撮った答案と分けるため。赤ペンは書く面の答案にだけ入れる)。
    static let inkCapturePrefix = "timeline-ink-"

    /// 書く面から送った答案か。
    static func isInkCapture(_ path: String?) -> Bool {
        guard let path else { return false }
        return (path as NSString).lastPathComponent.hasPrefix(inkCapturePrefix)
    }

    /// 赤ペンを入れる答案か: 書く面に書いた答案で、誤答か答えは合うが途中に誤り(2026-10-29。紙を撮った答案には付けない)。
    static func wantsMarks(_ attempt: TimelineAttemptRecord) -> Bool {
        isInkCapture(attempt.capturePath) && (attempt.grade == "wrong" || attempt.grade == "partial")
    }

    /// 採点の形に `marks`(赤ペンの形の `marks`)を足す。
    static func withRedPen(_ schema: LedgerJSON, marks: LedgerJSON) -> LedgerJSON {
        guard case .object(var root) = schema, case .object(var properties)? = root["properties"],
              let item = marks["properties"]?["marks"] else { return schema }
        properties["marks"] = item
        root["properties"] = .object(properties)
        root["required"] = .array((root["required"]?.arrayValue ?? []) + [.string("marks")])
        return .object(root)
    }

    /// このターンで、モデルがその答案を `struis.timeline_view_capture` で取り込んだか(実行記録の `capture_views`)。
    static func viewedCapture(_ executions: [LedgerJSON], attemptID: String) -> Bool {
        executions.contains { execution in
            (execution["capture_views"]?.arrayValue ?? []).contains { $0["attempt_id"]?.stringValue == attemptID }
        }
    }

    // MARK: - 見直し

    /// 見直しの材料: 直近の答案、スキルを決めずに置いた答案、生徒が納得していない答案。
    static func reviewRequest(targetID: String, timeline: TimelineMachine) -> LedgerJSON {
        let today = timeline.today
        let todays = timeline.orderedAttempts.filter { TimelineRules.day($0.createdAt, calendar: timeline.calendar) == today }
        let recent = todays.filter { $0.reviewedAt == nil && ($0.grade != nil || $0.id == targetID) }.suffix(5).map(\.id)
        let pending = timeline.orderedAttempts.filter { $0.skillsPending == true }.suffix(10).map { attempt -> LedgerJSON in
            .object(["attempt_id": .string(attempt.id), "skill_ids": .array((attempt.skillIds ?? []).map(LedgerJSON.string))])
        }
        let disputes = todays.filter { ($0.dispute ?? "").isEmpty == false && $0.reviewedAt == nil }.map { LedgerJSON.string($0.id) }
        return .object([
            "target_attempt_id": .string(targetID),
            "recent_attempt_ids": .array(recent.map(LedgerJSON.string)),
            "pending": .array(pending),
            "disputed_attempt_ids": .array(disputes),
        ])
    }

    /// 判定に納得できない時に生徒が添えた画像(見直しの依頼に、答案の写真の後に付ける)。
    static func disputeImageRefs(_ attempt: TimelineAttemptRecord) -> [TurnPlan.ImageRef] {
        (attempt.disputeImagePaths ?? []).enumerated().map { index, path in
            let ext = (path as NSString).pathExtension.isEmpty ? "jpg" : (path as NSString).pathExtension
            return TurnPlan.ImageRef(path: "tutor_desk/inbox/timeline/\(attempt.id)-dispute-\(index + 1).\(ext)",
                                     hostPath: StruisPaths.captures.appendingPathComponent(path).path,
                                     maxDimension: TimelineCaptureImage.requestMaxDimension)
        }
    }

    static func review(composer: TurnComposer, planID: String, attemptID: String, workbook: WorkbookMachine, timeline: TimelineMachine, repair: String? = nil) async throws -> TurnPlan {
        guard timeline.attempts[attemptID] != nil else { throw LedgerError.notFound("timeline attempt") }
        var images: [TurnPlan.ImageRef] = []
        if let attempt = timeline.attempts[attemptID], let path = attempt.capturePath {
            let ext = (path as NSString).pathExtension.isEmpty ? "jpg" : (path as NSString).pathExtension
            images.append(TurnPlan.ImageRef(path: "tutor_desk/inbox/timeline/\(attemptID).\(ext)", hostPath: StruisPaths.captures.appendingPathComponent(path).path,
                                            maxDimension: TimelineCaptureImage.requestMaxDimension))
        }
        if let attempt = timeline.attempts[attemptID] { images += disputeImageRefs(attempt) }
        return TurnPlan(
            id: planID, kind: .timelineReview, round: repair == nil ? 1 : 2,
            thread: try await tutorThread(composer: composer, planID: planID, workbook: workbook, timeline: timeline),
            turn: TurnPlan.TurnSpec(text: turnText(task: try await composer.assets.text("prompt:timeline_review_instructions"), materials: reviewRequest(targetID: attemptID, timeline: timeline), repair: repair),
                                    images: images, outputSchema: try await composer.assets.json("schema:timeline_review"), sandboxPolicy: "dangerFullAccess"),
            workspace: workspace, delegation: nil, collect: [], limits: .structured
        )
    }

    // MARK: - 知識グラフ

    /// 1回の分解で渡す点の数と、1つの構築で続ける段の数(費用の歯止め)。
    static let graphStepSize = 8
    static let graphStepLimit = 6
    static let misconceptionNodeLimit = 40

    /// 丸ごと見直す依頼(上位モデル)。
    static func reviewRequest(changeIDs: [String], timeline: TimelineMachine) -> LedgerJSON {
        var request: [String: LedgerJSON] = ["task": .string("review")]
        // 同じ一覧の見直しを二度頼まないための印(`TimelineGraphSchedule`)。
        request["change_ids"] = .array(changeIDs.map(LedgerJSON.string))
        let cleared = timeline.clearedSkills
        request["nodes"] = .array(timeline.activeSkills.map { .object(["id": .string($0.id), "name": .string($0.name), "kind": .string($0.kind),
                                                                     "status": .string($0.status), "cleared": .bool(cleared.contains($0.id))]) })
        request["edges"] = .array(timeline.edges.values.sorted { $0.id < $1.id }.map { .object(["from": .string($0.requiresSkillId), "to": .string($0.skillId), "relation": .string($0.relation), "note": .string($0.note)]) })
        let pending = timeline.changes.values.filter { !$0.reviewed }.sorted { $0.createdAt < $1.createdAt }
        request["app_changes"] = .array(pending.map { change in
            .object(["kind": .string(change.kind), "detail": change.detail, "evidence": .array(change.attemptIds.compactMap { id in
                guard let attempt = timeline.attempts[id], let card = timeline.cards[attempt.cardId] else { return nil }
                return .object(["attempt_id": .string(id), "prompt": .string(card.prompt + " " + card.math), "verdict": .string(attempt.verdict), "errors": attempt.errors])
            })])
        })
        return .object(request)
    }

    /// 1段分の分解の依頼。渡すのはまだ前提を調べていない点だけで、モデルには 3 つだけを答えさせる(典型的な問題を
    /// 1問手順に分けて書く / 各手順で使う、より小さい「できること」を挙げる / 既にある点から選べるものはその ID を使う)。
    static func decomposeRequest(mode: String, nodes: [TimelineSkillRecord], units: [String], depth: Int, workbook: WorkbookMachine,
                                 timeline: TimelineMachine, profile: OnboardingProfile?) -> LedgerJSON {
        let nodeJSON: [LedgerJSON] = nodes.map { node in
            let unitID = TimelineGraphSchedule.unitID(of: node, workbook: workbook)
            var object: [String: LedgerJSON] = [
                "id": .string(node.id), "name": .string(node.name), "kind": .string(node.kind),
                "unit_id": unitID.map(LedgerJSON.string) ?? .null, "unit_title": .string(unitID.flatMap { workbook.units[$0]?.title } ?? ""),
            ]
            // 一番上の点(小単元の到達目標)は、小単元の到達目標の文も渡す。
            if let subunit = node.unitId.flatMap({ workbook.subunits[$0] }) { object["goal"] = .string(subunit.outcome.isEmpty ? subunit.title : subunit.outcome) }
            return .object(object)
        }
        let contextUnits = Set(units + nodes.compactMap { TimelineGraphSchedule.unitID(of: $0, workbook: workbook) })
        var request: [String: LedgerJSON] = [
            "task": .string("decompose"), "mode": .string(mode), "depth": .number(Double(depth)),
            "units": .array(units.map(LedgerJSON.string)),
            "unit_context": .array(workbook.orderedUnits().filter { contextUnits.contains($0.id) }.map { unit in
                .object(["id": .string(unit.id), "title": .string(unit.title), "outcome": .string(unit.outcome),
                         "subunits": .array(workbook.orderedSubunits(unitID: unit.id).map { .string($0.title) })])
            }),
            "nodes": .array(nodeJSON),
            "existing_nodes": .array(timeline.activeSkills.prefix(300).map { .object(["id": .string($0.id), "name": .string($0.name), "kind": .string($0.kind)]) }),
            "only_direct_prerequisites": .bool(mode == "descend"),
        ]
        if let profile {
            request["grade"] = profile.grade.map(LedgerJSON.string) ?? .null
            request["subject"] = profile.subject.map(LedgerJSON.string) ?? .null
        }
        return .object(request)
    }

    /// よくある勘違いを付ける依頼(形が決まった後に 1 回)。
    static func misconceptionRequest(units: [String], workbook: WorkbookMachine, timeline: TimelineMachine) -> LedgerJSON? {
        let unitSet = Set(units)
        let nodes = timeline.activeSkills.filter { skill in
            skill.expansion == "done" && TimelineGraphSchedule.unitID(of: skill, workbook: workbook).map(unitSet.contains) == true
        }.prefix(misconceptionNodeLimit)
        guard !nodes.isEmpty else { return nil }
        return .object([
            "task": .string("misconceptions"), "units": .array(units.map(LedgerJSON.string)),
            "nodes": .array(nodes.map { .object(["id": .string($0.id), "name": .string($0.name), "kind": .string($0.kind)]) }),
        ])
    }

    /// 依頼の行を書く(グラフを頼むかの判定の後、同じ書き込みの中で)。もう頼んでいたら・頼むものが無ければ nil。
    static func insertGraphRequest(_ request: TimelineGraphSchedule.Request, timeline: inout TimelineMachine, workbook: WorkbookMachine, profile: OnboardingProfile?) -> String? {
        guard !TimelineGraphSchedule.isBlocked(request, timeline: timeline, workbook: workbook) else { return nil }
        switch request {
        case .build, .extend:
            let units: [String]
            if case .extend(let unitID) = request { units = [unitID] } else { units = workbook.orderedUnits().map(\.id) }
            // オンボーディングの「確認の1問」で合格にした小単元は、学ばずに進むと約束したので目標に入れない。
            timeline.addGoalNodes(units.flatMap { workbook.orderedSubunits(unitID: $0) }.filter { !WorkbookMachine.passedByCheck($0) })
            let unitSet = Set(units)
            let nodes = timeline.pendingSkills.filter { TimelineGraphSchedule.unitID(of: $0, workbook: workbook).map(unitSet.contains) == true }.prefix(graphStepSize)
            guard !nodes.isEmpty else { return nil }
            let mode = request == .build ? "build" : "extend"
            let body = decomposeRequest(mode: mode, nodes: Array(nodes), units: units, depth: 1, workbook: workbook, timeline: timeline, profile: profile)
            return timeline.insertBatchRequest(purpose: request == .build ? "graph_build" : "graph_extend", request: body, accuracy: nil, levelCap: nil)
        case .review(let changeIDs):
            return timeline.insertBatchRequest(purpose: "graph_review", request: reviewRequest(changeIDs: changeIDs, timeline: timeline), accuracy: nil, levelCap: nil)
        }
    }

    /// 1段下りる依頼(対象の 1 点の直前の前提だけを聞く。モデルは上位モデル)。見直しなどのモデルが
    /// `struis.timeline_descend` で出す。いつ下りるかはモデルに任せ、アプリは条件を決めない。
    static func insertDescend(skillID: String, timeline: inout TimelineMachine, workbook: WorkbookMachine, note: String = "") -> String? {
        guard let skill = timeline.skills[skillID], !TimelineGraphSchedule.descendRequested(timeline, skillID: skillID),
              TimelineGraphSchedule.upkeepAllowed(timeline) else { return nil }
        var body = decomposeRequest(mode: "descend", nodes: [skill], units: [], depth: 1, workbook: workbook, timeline: timeline, profile: OnboardingProfile.load())
        if case .object(var object) = body {
            object["skill_id"] = .string(skillID)
            if !note.isEmpty { object["reason"] = .string(note) }
            body = .object(object)
        }
        return timeline.insertBatchRequest(purpose: "graph_descend", request: body, accuracy: nil, levelCap: nil)
    }

    /// 1段を受け取った後: 今の単元の中身にまだ調べていない点が残っていれば次の段を、無ければよくある勘違いを頼む。
    static func continueGraph(after batch: TimelineBatchRecord, timeline: inout TimelineMachine, workbook: WorkbookMachine) -> String? {
        let units = (batch.request["units"]?.arrayValue ?? []).compactMap(\.stringValue)
        let unitSet = Set(units)
        let depth = batch.request["depth"]?.intValue ?? 1
        let pending = timeline.pendingSkills.filter { skill in
            unitSet.isEmpty || TimelineGraphSchedule.unitID(of: skill, workbook: workbook).map(unitSet.contains) == true
        }
        if !pending.isEmpty, depth < graphStepLimit {
            let nodes = Array(pending.prefix(graphStepSize))
            let ids = nodes.map(\.id).sorted()
            let asked = timeline.batches.values.contains { row in
                row.purpose.hasPrefix("graph") && (row.request["nodes"]?.arrayValue ?? []).compactMap { $0["id"]?.stringValue }.sorted() == ids
            }
            if !asked {
                let body = decomposeRequest(mode: "step", nodes: nodes, units: units, depth: depth + 1, workbook: workbook, timeline: timeline, profile: OnboardingProfile.load())
                return timeline.insertBatchRequest(purpose: "graph_step", request: body, accuracy: nil, levelCap: nil)
            }
        }
        guard !units.isEmpty,
              !timeline.batches.values.contains(where: { $0.purpose == "graph_misconceptions" && TimelineGraphSchedule.unitIDs(in: $0.request) == unitSet }),
              let body = misconceptionRequest(units: units, workbook: workbook, timeline: timeline) else { return nil }
        return timeline.insertBatchRequest(purpose: "graph_misconceptions", request: body, accuracy: nil, levelCap: nil)
    }

    /// 利用枠に数えない知識グラフの依頼(`UsageSetup.graph`)。1 つの単元の最初の構築は、構築(または単元の分の追加)1 回・
    /// 続きの段(`graphStepLimit` まで)・つまずきの洗い出し 1 回で、上位モデルのターンが 5〜7 回になる(実測で約 1 ドル。
    /// ライトの 1 週間の枠より大きい)。学習中に起きる見直し(`graph_review`)と 1 段下りる依頼(`graph_descend`)は、ここには入れず
    /// `upkeepPurposes` で扱う。
    static let setupPurposes: Set<String> = ["graph_build", "graph_extend", "graph_step", "graph_misconceptions"]

    /// 学習中の知識グラフの手入れ(`UsageSetup.graphUpkeep`)。利用枠に数えない代わりに、7 日に 1 回までしか頼まない
    /// (`TimelineGraphSchedule.upkeepAllowed`)。
    static let upkeepPurposes: Set<String> = ["graph_review", "graph_descend"]

    static func graph(composer: TurnComposer, planID: String, batchID: String, workbook: WorkbookMachine, timeline: TimelineMachine) async throws -> TurnPlan {
        guard let batch = timeline.batches[batchID] else { throw LedgerError.notFound("timeline graph request") }
        var request = batch.request.objectValue ?? [:]
        if !batch.rejected.isEmpty { request["rejected_last_time"] = .array(batch.rejected.map(LedgerJSON.string)) }
        let (instructions, schema) = switch request["task"]?.stringValue {
        case "decompose": ("prompt:timeline_decompose_instructions", "schema:timeline_decompose")
        case "misconceptions": ("prompt:timeline_misconceptions_instructions", "schema:timeline_misconceptions")
        case "plan": ("prompt:timeline_plan_instructions", "schema:timeline_plan")
        default: ("prompt:timeline_graph_instructions", "schema:timeline_graph")
        }
        var plan: TurnPlan = TurnPlan(
            id: planID, kind: .timelineGraph, round: 1,
            thread: try await thread(composer: composer, planID: planID, instructions: instructions, role: TimelineModels.graphRole, workbook: workbook, timeline: timeline),
            turn: TurnPlan.TurnSpec(text: TurnComposer.dump(.object(request)), images: [], outputSchema: try await composer.assets.json(schema), sandboxPolicy: "dangerFullAccess"),
            workspace: workspace, delegation: nil, collect: [], limits: .structured
        )
        // 初めての構築・単元の分の追加・つまずきの洗い出しは「初回の準備」。学習中の見直し・1 段下りる依頼は「手入れ」
        // (どちらも利用枠に数えない)。
        if setupPurposes.contains(batch.purpose) { plan.setup = .graph } else if upkeepPurposes.contains(batch.purpose) { plan.setup = .graphUpkeep }
        return plan
    }

    // MARK: - 反映

    nonisolated struct FollowUp: Sendable, Equatable {
        /// 同じ対象でターンを組み直す(受け取りを断って作り直させる)。
        var retry = false
        /// 返事が決まった形に合わなかった理由。あれば同じ中身に理由を添えて 1 回だけ頼み直す(`retry` と一緒に立つ)。
        var repair: String?
        /// 続けて頼むグラフの依頼(次の段・よくある勘違い・1段下りる)。
        var nextGraph: String?
        /// 結果を出した後に、生徒が次の問題を解いている間に見直す答案。
        var review: String?
        /// 答えの読み取りで ○ にできなかった答案(続けていつもの採点に回す)。
        var grading: String?
        /// ページの読み取りで ○ にできなかった答案(続けていつもの採点に回す。番号の順)。
        var gradings: [String] = []
    }

    static func apply(kind: TurnPlan.Kind, targetID: String, outcome: TurnOutcome, model: String, db: Database) throws -> (events: [LedgerEvent], followUp: FollowUp) {
        var timeline = try TimelineMachine(loading: db)
        var followUp = FollowUp()
        var extra: [LedgerEvent] = []
        switch kind {
        case .timelineBatch:
            guard timeline.batches[targetID]?.status == "requested" else { return ([], followUp) }
            timeline.noteUsage(batchID: targetID, model: model, executions: outcome.executions)
            guard outcome.status == .completed else {
                timelineTurnLog.error("timeline batch failed: \(outcome.error ?? "-", privacy: .public)")
                timeline.failBatch(id: targetID, error: outcome.error ?? outcome.status.rawValue)
                break
            }
            do {
                let parsed = try TimelineCards.Batch.parse(outcome.finalText)
                if timeline.applyBatch(id: targetID, batch: parsed) == .retry { followUp.retry = true }
            } catch {
                timelineTurnLog.error("timeline batch unreadable: \(String(describing: error), privacy: .public)")
                // 形に合わなかった: 理由を添えて 1 回だけ頼み直す(頼み直した返事も読めなければ失敗)。
                if outcome.round <= 1 {
                    followUp.retry = true
                    followUp.repair = parseProblem(error, text: outcome.finalText)
                } else {
                    timeline.failBatch(id: targetID, error: "unreadable batch")
                }
            }
        case .timelineGrading:
            guard let attempt = timeline.attempts[targetID], attempt.verdict == "grading" else {
                // 学習者が止めた後は結果を捨てる。続くスレッドの予約(10分)だけは、ここで外す。
                if TimelinePlanMode.isOn { TimelinePlanMode.touch(threadID: nil, turnID: outcome.planID) }
                return ([], followUp)
            }
            guard outcome.status == .completed else {
                timelineTurnLog.error("timeline grading failed: \(outcome.error ?? "-", privacy: .public)")
                // 新しい形: 組んだ時の計画の控えと、スレッドを使っている印を消す(失敗したスレッドは続けない)。
                if TimelinePlanMode.isOn { TimelinePlanMode.touch(threadID: nil, turnID: outcome.planID) }
                timeline.failGrading(attemptID: targetID, feedback: outcome.status == .interrupted ? stoppedGrading : nil)
                break
            }
            // 新しい形: 返事を読めるかに関わらず、次の採点(頼み直しを含む)が同じスレッドを続けられるように控える。
            if TimelinePlanMode.isOn { TimelinePlanMode.touch(threadID: outcome.codexThreadID, turnID: outcome.planID) }
            let grading: TimelineMachine.Grading
            do {
                grading = try TimelineMachine.Grading.parse(outcome.finalText)
            } catch {
                timelineTurnLog.error("timeline grading unreadable: \(String(describing: error), privacy: .public)")
                // 形に合わなかった: 答案は採点中のまま、理由を添えて 1 回だけ頼み直す。
                if outcome.round <= 1 {
                    followUp.retry = true
                    followUp.repair = parseProblem(error, text: outcome.finalText)
                } else {
                    timeline.failGrading(attemptID: targetID)
                }
                break
            }
            // 1段目が時間切れ・通信失敗で、2段目が正解にした答案。スキルが2つ以上でも、読み取りで ○ にした時と同じく
            // カードのスキルへ ○ を付ける(付けないと区切りの結果画面が出ない。2026-12-08)。
            let unread = timeline.attempts[targetID]?.cause == answerUnreadCause
            let result = timeline.applyGrading(attemptID: targetID, grading: grading, markAllSkills: unread && !TimelinePlanMode.isOn)
            if TimelinePlanMode.isOn {
                // 新しい形: 答案ごとの見直しは走らせない。スキルが 2 つ以上の答案の ○× は、採点の返事の `skill_results` で決める。
                let extras = try? TimelineReply.decode(TimelinePlanMode.Escalation.self, from: outcome.finalText)
                if timeline.attempts[targetID]?.skillsPending == true, let results = extras?.skillResults, !results.isEmpty {
                    timeline.decideSkills(results.map { .init(attemptID: targetID, skillID: $0.skillID, result: $0.result) })
                }
                // 計画の `escalate_when` に当たると返した: 決まり(1 日 1 回・新しい計画のあと 5 問)に合えば Opus を呼ぶ。
                if let reason = extras?.escalate?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                    if let id = TimelinePlanMode.requestPlan(trigger: .escalation, reason: reason, timeline: &timeline) {
                        followUp.nextGraph = id
                    } else {
                        timelineTurnLog.info("timeline: escalation not sent (limit)")
                    }
                }
            } else if result.verdict == "correct" || result.verdict == "wrong" {
                followUp.review = targetID
            }
            // 赤ペン: 答案を取り込んで確かめた場所だけ使う。確かめていなければ出さない(判定を遅らせないよう頼み直さない)。
            if let graded = timeline.attempts[targetID], wantsMarks(graded), !grading.marks.isEmpty {
                if viewedCapture(outcome.executions, attemptID: targetID) {
                    timeline.applyMarks(attemptID: targetID, marks: grading.marks)
                } else {
                    timelineTurnLog.error("timeline grading returned red pen without viewing the capture")
                }
            }
            extra = try unitHomeEvents(result: result, attempt: attempt, timeline: timeline, db: db)
        case .timelineAnswer:
            // 答えだけを読んで、正しい答えの式と一致すれば ○(途中は読まない)。それ以外は、失敗も含めていつもの採点に回す
            // (字が読めない・答えが違う・式として比べられないの判断は、いつもの採点に任せる)。見直しは頼まない: 途中を疑うのは、
            // 同じスキルで × が出て、その採点の後の見直しが手順の誤りを見つけた時だけ(timeline_shared.md「起こり得ること」)。
            guard let attempt = timeline.attempts[targetID], attempt.verdict == "grading", let card = timeline.cards[attempt.cardId] else { return ([], followUp) }
            // 学習者が「止める」を押した: 2段目へ進めず、解く画面へ戻す。
            if outcome.status == .interrupted {
                timeline.failGrading(attemptID: targetID, feedback: stoppedGrading)
                break
            }
            let read: AnswerRead? = outcome.status == .completed ? try? AnswerRead.parse(outcome.finalText) : nil
            guard let read, answerCanMatch(card), answerMatches(read, card: card) else {
                if outcome.status != .completed { timelineTurnLog.error("timeline answer failed: \(outcome.error ?? "-", privacy: .public)") }
                // 読めた書き写しは答案に残し、採点は画像の代わりにそれを読む(Haiku の手書きの読み違いを避ける)。
                var stored = attempt
                var changed = false
                if let read, read.readable, !read.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    stored.transcript = read.transcript
                    stored.learnerAnswer = read.learnerAnswer
                    changed = true
                }
                // 時間切れ・通信失敗(止めた時は上で戻している)。2段目が正解ならスキルへ ○ を付ける印。
                if outcome.status != .completed {
                    stored.cause = answerUnreadCause
                    changed = true
                }
                if changed { timeline.put("timeline.attempt_read", stored) }
                followUp.grading = targetID
                break
            }
            var grading = TimelineMachine.Grading(grade: "correct", learnerAnswer: read.learnerAnswer, skillIds: nil, notes: answerOnlyNote)
            grading.learnerExpr = read.learnerAnswer
            let result = timeline.applyGrading(attemptID: targetID, grading: grading, markAllSkills: true)
            extra = try unitHomeEvents(result: result, attempt: attempt, timeline: timeline, db: db)
        case .timelinePageRead:
            guard let page = timeline.pages[targetID], page.status == "captured" else { return ([], followUp) }
            // 学習者が止めた・時間切れ・通信の失敗: 写真は残し、撮り直すか「もう一度」で読み取りからやり直す。
            guard outcome.status == .completed else {
                timelineTurnLog.error("timeline page read failed: \(outcome.error ?? "-", privacy: .public)")
                timeline.failPage(pageID: targetID, status: "failed", feedback: outcome.status == .interrupted ? stoppedGrading : gradingFailureMessage(capturePath: page.capturePath))
                break
            }
            guard let read = try? PageRead.parse(outcome.finalText) else {
                timelineTurnLog.error("timeline page read unreadable")
                // 形に合わなかった: 全部いつもの採点に回す(採点は写真のその番号の所を見る)。
                followUp.gradings = timeline.pageAttempts(targetID).filter { $0.verdict == "grading" }.map(\.id)
                break
            }
            guard read.pageReadable else {
                timeline.failPage(pageID: targetID, status: "unreadable", feedback: pageUnreadable)
                break
            }
            let applied = timeline.applyPageRead(pageID: targetID, read: read) { card, answer in pageAnswerMatches(answer, card: card) }
            for item in applied.graded {
                extra += try unitHomeEvents(result: item.outcome, attempt: item.attempt, timeline: timeline, db: db)
            }
            followUp.gradings = applied.toGrade
        case .timelineReview:
            guard timeline.attempts[targetID] != nil else { return ([], followUp) }
            guard outcome.status == .completed else {
                // 見直しに失敗しても、生徒の流れは止めない(次の見直しで、まだ見ていない答案を一緒に見る)。
                timelineTurnLog.error("timeline review failed: \(outcome.error ?? "-", privacy: .public)")
                break
            }
            let review: TimelineMachine.Review
            do {
                review = try TimelineMachine.Review.parse(outcome.finalText)
            } catch {
                timelineTurnLog.error("timeline review unreadable: \(String(describing: error), privacy: .public)")
                if outcome.round <= 1 {
                    followUp.retry = true
                    followUp.repair = parseProblem(error, text: outcome.finalText)
                }
                break
            }
            timeline.applyReview(targetID: targetID, review: review)
            // 見直しで決まったスキルの ○× で小単元のゴールが先へ進んでよいになったら、単元ホームの小単元も合格にする。
            extra = try goalPassEvents(timeline: timeline, db: db)
        case .timelineGraph:
            guard let batch = timeline.batches[targetID], batch.status == "requested" else { return ([], followUp) }
            timeline.noteUsage(batchID: targetID, model: model, executions: outcome.executions)
            guard outcome.status == .completed else {
                timeline.failBatch(id: targetID, error: outcome.error ?? outcome.status.rawValue)
                break
            }
            switch batch.request["task"]?.stringValue {
            case "decompose":
                followUp = try applyDecomposition(batchID: targetID, text: outcome.finalText, timeline: &timeline, db: db)
            case "plan":
                guard let plan = (try? TimelineReply.decode(TimelinePlanMode.Reply.self, from: outcome.finalText))?.plan, !plan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      var row = timeline.batches[targetID] else {
                    timeline.failBatch(id: targetID, error: "unreadable plan")
                    break
                }
                var request = row.request.objectValue ?? [:]
                request["plan"] = .string(plan)
                request["log"] = nil
                row.request = .object(request)
                row.status = "ready"
                row.updatedAt = timeline.now()
                timeline.put("timeline.plan_ready", row)
            case "misconceptions":
                guard let output = try? JSONDecoder().decode(TimelineGraph.Misconceptions.self, from: Data(outcome.finalText.utf8)) else {
                    timeline.failBatch(id: targetID, error: "unreadable misconceptions")
                    break
                }
                let count = timeline.applyMisconceptions(output)
                markGraphReady(targetID, reason: "\(count) misconceptions. " + output.notes, timeline: &timeline)
            default:
                followUp = applyLegacyGraph(batchID: targetID, text: outcome.finalText, error: outcome.error, timeline: &timeline)
            }
        default:
            break
        }
        // このターンの中でモデルが `struis.timeline_descend` で出した依頼: ターンが終わった後に続けて頼む。
        if followUp.nextGraph == nil { followUp.nextGraph = try unstartedDescend(timeline: timeline, excluding: targetID, db: db) }
        return (timeline.events + extra, followUp)
    }

    /// 単元ホームの合格に数える答案なら、単元ホームの台帳にも書く。
    static func unitHomeEvents(result: TimelineMachine.GradingOutcome, attempt: TimelineAttemptRecord, timeline: TimelineMachine, db: Database) throws -> [LedgerEvent] {
        guard result.countsForUnitHome, let card = timeline.cards[attempt.cardId], let subunitID = card.subunitId else { return [] }
        var workbook = try WorkbookMachine(loading: db)
        let passed = workbook.recordTimelineAttempt(subunitID: subunitID, prompt: [card.prompt, card.math].filter { !$0.isEmpty }.joined(separator: " "),
                                                    answerKey: card.answerKey, checkpoints: card.checkpoints, verdict: result.verdict, attemptID: attempt.id)
        // 小単元のゴールが先へ進んでよいになったら、その小単元を合格にして次の小単元へ進める(Issue #154)。
        if !passed, let goal = timeline.goalStates(subunitIDs: [subunitID]).first, goal.cleared {
            _ = workbook.passSubunitByTimelineGoal(subunitID: subunitID)
        }
        return workbook.events
    }

    /// 単元ホームでまだ進めている小単元のうち、タイムラインのゴールが先へ進んでよいになったものを合格にする。
    private static func goalPassEvents(timeline: TimelineMachine, db: Database) throws -> [LedgerEvent] {
        var workbook = try WorkbookMachine(loading: db)
        let active = workbook.orderedSubunits(status: "active").map(\.id)
        for goal in timeline.goalStates(subunitIDs: active) where goal.cleared {
            _ = workbook.passSubunitByTimelineGoal(subunitID: goal.subunitID)
        }
        return workbook.events
    }

    /// 1段下りる依頼のうち、まだターンを始めていないもの(古い順の最初)。
    static func unstartedDescend(timeline: TimelineMachine, excluding targetID: String, db: Database) throws -> String? {
        let waiting = timeline.batches.values.filter { $0.purpose == "graph_descend" && $0.status == "requested" && $0.id != targetID }.sorted { $0.createdAt < $1.createdAt }
        for batch in waiting where try TurnRecord.filter(Column("target_id") == batch.id).fetchCount(db) == 0 {
            return batch.id
        }
        return nil
    }

    private static func markGraphReady(_ id: String, reason: String, timeline: inout TimelineMachine) {
        guard var batch = timeline.batches[id] else { return }
        batch.status = "ready"
        batch.reason = String(reason.prefix(500))
        batch.updatedAt = timeline.now()
        timeline.put("timeline.graph_ready", batch)
    }

    /// 受け取りを断って 1 回だけ作り直させる。2 回目は失敗にする(起動し直しても自動では頼み直さない)。
    private static func rejectGraph(_ id: String, problems: [String], timeline: inout TimelineMachine) -> FollowUp {
        guard var batch = timeline.batches[id] else { return FollowUp() }
        guard batch.retries < 1 else {
            timeline.failBatch(id: id, error: problems.joined(separator: "; "))
            return FollowUp()
        }
        batch.retries += 1
        batch.rejected = problems
        batch.updatedAt = timeline.now()
        timeline.put("timeline.graph_rejected", batch)
        return FollowUp(retry: true)
    }

    /// 1段分の分解を受け取る。循環の線だけを捨てて残りは受け取り、次の段(またはよくある勘違い)を続けて頼む。
    private static func applyDecomposition(batchID: String, text: String, timeline: inout TimelineMachine, db: Database) throws -> FollowUp {
        guard let batch = timeline.batches[batchID] else { return FollowUp() }
        guard let output = try? TimelineGraph.Decomposition.parse(text) else { return rejectGraph(batchID, problems: ["unreadable decomposition"], timeline: &timeline) }
        let requested: [String: String?] = Dictionary((batch.request["nodes"]?.arrayValue ?? []).compactMap { node -> (String, String?)? in
            guard let id = node["id"]?.stringValue else { return nil }
            return (id, node["unit_id"]?.stringValue)
        }, uniquingKeysWith: { first, _ in first })
        let descend = batch.request["mode"]?.stringValue == "descend"
        let result = timeline.applyDecomposition(output, requested: requested, descend: descend)
        let dug = requested.keys.filter { timeline.skills[$0]?.isDug == true }
        guard !dug.isEmpty else { return rejectGraph(batchID, problems: ["no requested node was decomposed: " + requested.keys.sorted().joined(separator: ", ")], timeline: &timeline) }
        var reason = "added \(result.added.count) nodes, \(result.edges) edges"
        if !result.droppedCycles.isEmpty { reason += "; dropped cycle edges " + result.droppedCycles.joined(separator: ", ") }
        if !result.removedRedundant.isEmpty { reason += "; removed redundant edges " + result.removedRedundant.joined(separator: ", ") }
        markGraphReady(batchID, reason: reason + (output.notes.isEmpty ? "" : ". " + output.notes), timeline: &timeline)
        guard !descend, let current = timeline.batches[batchID] else { return FollowUp() }
        return FollowUp(nextGraph: continueGraph(after: current, timeline: &timeline, workbook: try WorkbookMachine(loading: db)))
    }

    /// 前の版の依頼(点と線の JSON・見直しの操作の列)。
    private static func applyLegacyGraph(batchID: String, text: String, error: String?, timeline: inout TimelineMachine) -> FollowUp {
        guard let batch = timeline.batches[batchID] else { return FollowUp() }
        guard let output = try? JSONDecoder().decode(TimelineGraph.Output.self, from: Data(text.utf8)) else {
            timeline.failBatch(id: batchID, error: error ?? "unreadable graph")
            return FollowUp()
        }
        let problems: [TimelineGraph.Problem]
        if batch.purpose == "graph_review" {
            problems = timeline.applyGraphOps(output.ops, source: "review")
            if problems.isEmpty { timeline.markReviewed() }
        } else {
            problems = timeline.applyGraph(output, source: "initial", unitID: batch.request["unit"]?["id"]?.stringValue)
        }
        guard problems.isEmpty else { return rejectGraph(batchID, problems: problems.map(\.description), timeline: &timeline) }
        markGraphReady(batchID, reason: output.notes, timeline: &timeline)
        return FollowUp()
    }

    /// 組めなかった・走らせる前に止めた時の後始末。
    static func fail(kind: TurnPlan.Kind, targetID: String, error: String, db: Database) throws -> [LedgerEvent] {
        var timeline = try TimelineMachine(loading: db)
        switch kind {
        case .timelineBatch, .timelineGraph: timeline.failBatch(id: targetID, error: error)
        case .timelineGrading, .timelineAnswer: timeline.failGrading(attemptID: targetID)
        case .timelinePageRead: timeline.failPage(pageID: targetID, status: "failed", feedback: gradingFailureMessage(capturePath: timeline.pages[targetID]?.capturePath))
        default: break
        }
        return timeline.events
    }

    static func isTimeline(_ kind: TurnPlan.Kind) -> Bool {
        kind == .timelineBatch || kind == .timelineGrading || kind == .timelineGraph || kind == .timelineReview
            || kind == .timelineAnswer || kind == .timelinePageRead
    }
}

/// 今日の記録の 1 件の文(書いた時点の文のまま保存する。書式はモデルに決めさせないが、ここで並べる項目は固定)。
nonisolated enum TimelineLogText {
    static func clock(_ iso: String) -> String {
        guard let date = LedgerClock.parse(iso) else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// 今の単元と小単元、その単元のスキル(その日最初の依頼の時点。単元が変わった時はその単元の分)。
    static func context(unit: WorkbookUnitRecord, subunits: [WorkbookSubunitRecord], skills: [TimelineSkillRecord], changed: Bool) -> String {
        var lines = [changed ? "## 単元が変わった" : "## 今の単元", "- \(unit.title)(\(unit.id))"]
        for subunit in subunits { lines.append("  - 小単元: \(subunit.title)(\(subunit.id))") }
        if !skills.isEmpty {
            lines.append("## この単元のスキル")
            lines.append(contentsOf: skills.map { "- \($0.name)(\($0.id))" })
        }
        return lines.joined(separator: "\n")
    }

    static func skillsAdded(_ skills: [TimelineSkillRecord]) -> String {
        (["## スキルが足された"] + skills.map { "- \($0.name)(\($0.id))" }).joined(separator: "\n")
    }

    /// 答案の結果が出た時の 1 件: 問題、正しい答え、正誤、生徒の答え、書き起こし、採点メモ、生徒に見せた言葉、スキル。
    static func attempt(_ attempt: TimelineAttemptRecord, card: TimelineCardRecord, machine: TimelineMachine) -> String {
        var lines = ["## \(clock(attempt.createdAt)) 答案 \(attempt.id)(カード \(card.id))"]
        let problem = [card.payload["problem"]?.stringValue ?? card.prompt, card.math.isEmpty ? "" : "$\(card.math)$", card.question].filter { !$0.isEmpty }.joined(separator: " ")
        lines.append("問題: " + problem + "(\(TimelineCards.Kind(rawValue: card.kind)?.title ?? card.kind)・段 \(card.level)\(originNote(card)))")
        if !card.answerKey.isEmpty { lines.append("正しい答え: " + card.answerKey) }
        lines.append("結果: " + resultLine(attempt) + "・\(Int(attempt.seconds.rounded()))秒")
        if !attempt.learnerAnswer.isEmpty { lines.append("生徒の答え: " + attempt.learnerAnswer) }
        if let choice = attempt.checkpointResults.arrayValue?.first, card.kind == TimelineCards.Kind.ask.rawValue,
           let index = choice.intValue, let options = card.payload["options"]?.arrayValue?.compactMap(\.stringValue), options.indices.contains(index) {
            lines.append("問い: " + card.prompt + " → 生徒が選んだもの: " + options[index])
        }
        let skills = skillLine(attempt: attempt, card: card, machine: machine)
        if !skills.isEmpty { lines.append("スキル: " + skills) }
        if let transcript = attempt.transcript, !transcript.isEmpty { lines.append("書き起こし:\n" + transcript) }
        if let notes = attempt.notes, !notes.isEmpty { lines.append("メモ:\n" + notes) }
        if !attempt.feedback.isEmpty, attempt.grade != nil { lines.append("生徒に見せた言葉: " + attempt.feedback) }
        return lines.joined(separator: "\n")
    }

    static func skipReason(_ attempt: TimelineAttemptRecord) -> String {
        "## 答案 \(attempt.id) を飛ばした理由: " + (skipReasonLabel(attempt.skipReason) ?? attempt.skipReason ?? "")
    }

    /// 飛ばした理由の、AI に渡す言葉。
    static func skipReasonLabel(_ reason: String?) -> String? {
        switch reason {
        case "too_hard": "難しすぎる"
        case "too_easy": "簡単すぎる"
        case "broken": "問題がおかしい(問題文・答え・図のどこかが変だと生徒が言った)"
        default: nil
        }
    }

    static func dispute(_ attempt: TimelineAttemptRecord) -> String {
        var text = "## \(clock(attempt.disputedAt ?? attempt.createdAt)) 生徒からの申し出(答案 \(attempt.id)、判定に納得できない)\n" + (attempt.dispute ?? "")
        let images = TimelineTurns.disputeImageRefs(attempt)
        if !images.isEmpty {
            text += "\n生徒が画像を\(images.count)枚添えました(この答案の見直しの依頼に付けます): " + images.map(\.path).joined(separator: "、")
        }
        return text
    }

    /// 見直しの結果: 見直しメモと、確定したスキルの ○×。何も決めず、メモも無ければ書かない。
    static func review(targetID: String, notes: String, decided: [String: [String: String]], machine: TimelineMachine) -> String? {
        guard !notes.isEmpty || !decided.isEmpty else { return nil }
        var lines = ["## \(clock(machine.now())) 見直し(答案 \(targetID))"]
        if !notes.isEmpty { lines.append("見直しメモ:\n" + notes) }
        if !decided.isEmpty {
            lines.append("確定したスキル:")
            for (attemptID, marks) in decided.sorted(by: { $0.key < $1.key }) {
                lines.append("- 答案 \(attemptID): " + marks.keys.sorted().map { skillName($0, machine: machine) + (marks[$0] == "correct" ? " ○" : " ×") }.joined(separator: "、"))
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 前の判定を取り消して直した時の 1 件(取り消した判定とその理由)。
    static func revise(_ attempt: TimelineAttemptRecord, from previous: String, note: String, machine: TimelineMachine) -> String {
        var lines = ["## \(clock(machine.now())) 判定を直した(答案 \(attempt.id): \(gradeLabel(previous)) → \(gradeLabel(attempt.grade ?? attempt.verdict)))"]
        if !note.isEmpty { lines.append("理由: " + note) }
        if let marks = attempt.skillMarks, !marks.isEmpty {
            lines.append("スキル: " + marks.keys.sorted().map { skillName($0, machine: machine) + (marks[$0] == "correct" ? " ○" : " ×") }.joined(separator: "、"))
        }
        return lines.joined(separator: "\n")
    }

    private static func skillName(_ id: String, machine: TimelineMachine) -> String { "\(machine.skills[id]?.name ?? id)(\(id))" }

    private static func gradeLabel(_ grade: String) -> String {
        switch grade {
        case "correct": "正解"
        case "partial": "答えは合うが途中に誤り"
        case "wrong": "誤答"
        default: grade
        }
    }

    private static func originNote(_ card: TimelineCardRecord) -> String {
        switch card.origin {
        case "variant": "・数値だけ変えた問題"
        case "easier": "・やさしくした問題"
        case "rapid": "・速攻"
        case "review": "・見直しで入れた問題"
        case "history": "・前に解けた問題"
        default: TimelineRules.chainPosition(card).map { "・続きの \($0.position)/\($0.total)" } ?? ""
        }
    }

    private static func resultLine(_ attempt: TimelineAttemptRecord) -> String {
        switch attempt.grade ?? attempt.verdict {
        case "correct": "正解"
        case "partial": "答えは合うが途中に誤り"
        case "wrong": "誤答"
        case "skipped": "飛ばした" + (skipReasonLabel(attempt.skipReason).map { "(\($0))" } ?? "")
        case "grading": "採点中"
        case "unreadable": "字が読めなかった"
        case "failed": "採点できなかった"
        case "answered": "答えた"
        default: attempt.verdict
        }
    }

    private static func skillLine(attempt: TimelineAttemptRecord, card: TimelineCardRecord, machine: TimelineMachine) -> String {
        if let marks = attempt.skillMarks, !marks.isEmpty {
            return marks.keys.sorted().map { skillName($0, machine: machine) + (marks[$0] == "correct" ? " ○" : " ×") }.joined(separator: "、")
        }
        if let ids = attempt.skillIds, !ids.isEmpty {
            return ids.map { skillName($0, machine: machine) }.joined(separator: "、") + (attempt.skillsPending == true ? "(○× は見直しで決める)" : "")
        }
        return card.skills.map { skillName($0, machine: machine) }.joined(separator: "、")
    }
}
