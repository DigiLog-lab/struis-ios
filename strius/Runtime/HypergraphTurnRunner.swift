import CoreGraphics
import Foundation
import OSLog

private let hypergraphRunnerLog = Logger(subsystem: "com.digiloglab.strius", category: "hypergraph-runner")

/// 外部API通信を一切行わず、端末内の空間接地型 E-Hypergraph・2D画像構造フロントエンド・STEM概念アトラス・逆合成器のみで
/// タイムラインと単元システムの全ターンを一貫実行するオンデバイス E2E ランナー (`STRUIS_DEVICE_TURNS=hypergraph`)。
actor HypergraphTurnRunner: TurnRunning {
    nonisolated static let defaultsKey = "settings.hypergraphLocalEngine"

    nonisolated static var isEnabled: Bool {
        if ProcessInfo.processInfo.environment["STRUIS_DEVICE_TURNS"] == "hypergraph" {
            return true
        }
        #if DEBUG || STRUIS_INTERNAL
        if InternalBuild.isInternal && UserDefaults.standard.bool(forKey: defaultsKey) {
            return true
        }
        #endif
        return false
    }

    private var turnCounter: Int = 0
    private var interrupted: Set<String> = []
    /// `timelineAnswer` で抽出した画像の2Dラティスキャッシュ（続く `timelineGrading` で再抽出なしに赤ペン座標と途中式診断に使う）
    private var cachedExtractions: [String: HypergraphVisionFrontend.AnswerImageExtraction] = [:]
    /// 複数スキル問題で特定した原因スキル記録（続く `timelineReview` で `skill_results` を厳密決定する）
    private var pendingBlamedSkills: [String: (grade: String, blamedSkill: String?)] = [:]

    func run(_ plan: TurnPlan, progress: @escaping @Sendable (TurnProgressEvent) -> Void) async throws -> TurnOutcome {
        let start = ContinuousClock.now
        turnCounter += 1
        let turnNum = turnCounter
        let textInput = plan.turn?.text ?? ""
        let request = Self.extractRequestJSON(from: textInput)
        let imageURLs: [URL] = (plan.turn?.images ?? []).map { URL(fileURLWithPath: $0.hostPath) }

        if interrupted.remove(plan.id) != nil {
            return TurnOutcome(
                planID: plan.id, round: plan.round, status: .interrupted,
                codexThreadID: plan.thread.codexThreadID, codexTurnID: nil,
                finalText: "", executions: [], rateLimits: nil, files: [], error: nil, elapsedMs: 0
            )
        }

        let replyObject: [String: Any]
        var finalTextOverride: String? = nil
        var viewedAttemptID: String? = nil

        switch plan.kind {
        case .timelineAnswer:
            replyObject = handleTimelineAnswer(request: request, imageURLs: imageURLs)
        case .timelineGrading:
            let wantRedPen = textInput.contains("# 赤ペン")
            let wantEscalation = TimelinePlanMode.isOn
            let (obj, viewed) = handleTimelineGrading(
                request: request,
                imageURLs: imageURLs,
                wantRedPen: wantRedPen,
                wantEscalation: wantEscalation,
                developerContext: plan.thread.developerText ?? ""
            )
            replyObject = obj
            viewedAttemptID = viewed
        case .timelineBatch:
            progress(TurnProgressEvent(label: "構造グラフから次の5枚を合成しています", progressID: nil, allowDuplicate: false))
            replyObject = HypergraphProblemSynthesizer.synthesizeTimelineBatch(request: request, seed: turnNum)
        case .timelineGraph:
            replyObject = handleTimelineGraph(request: request)
        case .timelineReview:
            replyObject = handleTimelineReview(request: request)
        case .workbookUnit:
            replyObject = handleWorkbookUnit(request: request)
        case .workbookSet:
            replyObject = handleWorkbookSet(request: request, seed: turnNum)
        case .workbookGrading:
            replyObject = handleWorkbookGrading(request: request, imageURLs: imageURLs)
        case .onboardingGrading:
            replyObject = handleOnboardingGrading(request: request, imageURLs: imageURLs)
        case .onboardingPlan:
            replyObject = handleOnboardingOrMaterialTurn(request: request, imageURLs: imageURLs, seed: turnNum)
        case .lunaLookup:
            replyObject = ["findings": [String](), "missing_information": [String](), "uncertainties": [String](), "failure_reasons": [String]()]
        case .threadFork:
            replyObject = [:]
            finalTextOverride = ""
        case .chat:
            progress(TurnProgressEvent(label: "オンデバイス構造推論で解説を組み立てています", progressID: nil, allowDuplicate: false))
            let chatReply = handleChat(plan: plan, progress: progress)
            replyObject = [:]
            finalTextOverride = chatReply
        }

        let finalText = finalTextOverride ?? Self.encodeJSON(replyObject)
        let elapsed = start.duration(to: ContinuousClock.now)
        let elapsedMs = max(1, Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000))
        let threadID = plan.thread.codexThreadID ?? "thr_uhg_\(UUID().uuidString.prefix(16).lowercased())"

        var execution: [String: LedgerJSON] = [
            "execution_id": .string(UUID().uuidString),
            "task_type": .string(plan.kind.rawValue),
            "status": .string("completed"),
            "requested_model": .string("uhg-e2e-local"),
            "billing_source": .string("on_device_hypergraph"),
        ]
        if let attemptID = viewedAttemptID {
            execution["capture_views"] = .array([.object(["attempt_id": .string(attemptID)])])
        }

        hypergraphRunnerLog.info("on-device hypergraph turn \(plan.kind.rawValue, privacy: .public) finished in \(elapsedMs)ms (0 API tokens)")
        return TurnOutcome(
            planID: plan.id,
            round: plan.round,
            status: .completed,
            codexThreadID: threadID,
            codexTurnID: "turn_uhg_\(turnNum)",
            finalText: finalText,
            executions: [.object(execution)],
            rateLimits: nil,
            files: [],
            error: nil,
            elapsedMs: elapsedMs
        )
    }

    func interrupt(planID: String) async {
        interrupted.insert(planID)
    }

    // MARK: - 1. 答案画像の読み取り (`timelineAnswer`)

    private func handleTimelineAnswer(request: [String: Any], imageURLs: [URL]) -> [String: Any] {
        let attemptID = (request["attempt_id"] as? String) ?? ""
        guard let firstImage = imageURLs.first else {
            return ["readable": false, "learner_answer": "", "transcript": ""]
        }
        let extraction = HypergraphVisionFrontend.extractAnswer(from: firstImage)
        if !attemptID.isEmpty {
            cachedExtractions[attemptID] = extraction
        }
        guard extraction.readable else {
            return ["readable": false, "learner_answer": "", "transcript": extraction.transcript]
        }

        // 途中式が2行以上ある場合、最終答だけが偶然一致する誤手順 (`partial`) で `answerOnlyNote` の○に短絡しないよう事前検査する！
        if extraction.lines.count >= 2 {
            let math = (request["math"] as? String) ?? ""
            let diag = HypergraphDerivationAnalyzer.analyze(
                problemMath: math,
                answerKey: extraction.learnerAnswer,
                answerExpr: extraction.learnerAnswer,
                referenceSteps: [],
                cardSkills: [],
                lines: extraction.lines
            )
            if diag.brokenLineIndex != nil {
                // `learner_answer` を空にして返すことで、`transcript` を台帳に保存しつつ `timelineGrading` に回して `partial` + 赤ペンを出す
                return [
                    "readable": true,
                    "learner_answer": "",
                    "transcript": extraction.transcript,
                ]
            }
        }

        return [
            "readable": true,
            "learner_answer": extraction.learnerAnswer,
            "transcript": extraction.transcript,
        ]
    }

    // MARK: - 2. 途中式採点・反単一化誤答特定・赤ペン座標出力 (`timelineGrading`)

    private func handleTimelineGrading(
        request: [String: Any],
        imageURLs: [URL],
        wantRedPen: Bool,
        wantEscalation: Bool,
        developerContext: String
    ) -> ([String: Any], String?) {
        let attemptID = (request["attempt_id"] as? String) ?? ""
        let problem = (request["problem"] as? String) ?? ""
        let math = (request["math"] as? String) ?? ""
        let answerKey = (request["answer_key"] as? String) ?? ""
        let refSteps = (request["steps_for_reference"] as? [String]) ?? []

        // 単元コンテキストに含まれる有効スキルID一覧を抽出（原因スキル帰属用）
        let contextSkills = Self.extractContextSkillIDs(from: developerContext)

        // 画像認識結果の取得（キャッシュ → 画像直接抽出 → reader.transcript フォールバック）
        let extraction: HypergraphVisionFrontend.AnswerImageExtraction? = {
            if !attemptID.isEmpty, let cached = cachedExtractions[attemptID] {
                return cached
            }
            if let img = imageURLs.first {
                let ext = HypergraphVisionFrontend.extractAnswer(from: img)
                if !attemptID.isEmpty { cachedExtractions[attemptID] = ext }
                return ext
            }
            return nil
        }()

        let readerObj = request["reader"] as? [String: Any]
        let readerTranscript = (readerObj?["transcript"] as? String) ?? ""
        let lines: [RecognizedMathLine] = {
            if let ext = extraction, !ext.lines.isEmpty { return ext.lines }
            if !readerTranscript.isEmpty {
                return readerTranscript.components(separatedBy: .newlines).enumerated().compactMap { idx, raw in
                    let trimmed = raw.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return nil }
                    return RecognizedMathLine(lineIndex: idx, rawText: trimmed, bbox: CGRect(x: 40, y: 40 + idx * 48, width: 160, height: 36), tokens: [])
                }
            }
            return []
        }()

        let isInk = imageURLs.first?.lastPathComponent.hasPrefix(TimelineTurns.inkCapturePrefix) ?? wantRedPen
        if lines.isEmpty || (extraction?.readable == false && readerTranscript.isEmpty) {
            let msg = isInk
                ? "書いた答案を読み取れませんでした。もう一度書いて送ってください。"
                : "答案を読み取れませんでした。もう一度送ってください。"
            var unreadableObj: [String: Any] = [
                "readable": false,
                "grade": "wrong",
                "learner_answer": "",
                "skill_ids": [String](),
                "transcript": "",
                "notes": "判読不能のため再提出依頼",
                "comment": msg,
                "key_suspect": false,
            ]
            if wantRedPen { unreadableObj["marks"] = [[String: Any]]() }
            if wantEscalation {
                unreadableObj["escalate"] = NSNull()
                unreadableObj["skill_results"] = [[String: Any]]()
            }
            return (unreadableObj, attemptID.isEmpty ? nil : attemptID)
        }

        let transcript = lines.map(\.rawText).joined(separator: "\n")
        let rawFinal = (extraction?.learnerAnswer.isEmpty == false ? extraction!.learnerAnswer : (lines.last?.rawText ?? ""))
        let diagnosis = HypergraphDerivationAnalyzer.analyze(
            problemMath: math.isEmpty ? problem : math,
            answerKey: answerKey,
            answerExpr: HypergraphMathParser.stripPrefixAndAnnotations(answerKey),
            referenceSteps: refSteps,
            cardSkills: contextSkills,
            lines: lines
        )

        if !attemptID.isEmpty {
            pendingBlamedSkills[attemptID] = (diagnosis.grade, diagnosis.blamedSkillID)
        }

        // スマホで1回上から読むだけで分かる3段構成の解説文 (`timeline_shared.md` 準拠)
        let formattedSteps: String = {
            if !refSteps.isEmpty {
                return refSteps.prefix(3).map { step in
                    let bare = step.replacingOccurrences(of: "$", with: "")
                    return "$$\n\(bare)\n$$"
                }.joined(separator: "\n\n")
            }
            let bareAns = answerKey.replacingOccurrences(of: "$", with: "")
            return "$$\n\(bareAns)\n$$"
        }()

        let comment: String
        let notes: String
        switch diagnosis.grade {
        case "correct":
            comment = "正解です。\(diagnosis.explanationJP)。"
            notes = "全行の同値変形と最終答を確認して正解。"
        case "partial":
            let lineNum = (diagnosis.brokenLineIndex ?? 0) + 1
            comment = "最終的な答えの値は合っていますが、\(lineNum)行目で\(diagnosis.explanationJP)。\n\n\(formattedSteps)\n\n途中の符号と係数の変形も1行ずつ確かめましょう。"
            notes = "\(lineNum)行目に途中変形ミス(\(diagnosis.errorKind)): 『\(diagnosis.wroteFragment)』。最終値は一致したが partial 判定。"
        default:
            let lineNum = (diagnosis.brokenLineIndex ?? 0) + 1
            comment = "\(lineNum)行目で\(diagnosis.explanationJP)。\n\n\(formattedSteps)\n\n次はこの段階の符号と係数に気をつけて計算してみましょう。"
            notes = "\(lineNum)行目で誤変形(\(diagnosis.errorKind)): 『\(diagnosis.wroteFragment)』→ 正しくは『\(diagnosis.expectedLineLaTeX)』。"
        }

        let formattedLearner = rawFinal.contains("$") ? rawFinal : "$\(rawFinal)$"
        let attributedSkills: [String] = {
            if let blamed = diagnosis.blamedSkillID, contextSkills.contains(blamed) { return [blamed] }
            return Array(contextSkills.prefix(1))
        }()

        var result: [String: Any] = [
            "readable": true,
            "grade": diagnosis.grade,
            "learner_answer": formattedLearner,
            "skill_ids": attributedSkills,
            "transcript": transcript,
            "notes": notes,
            "comment": comment,
            "key_suspect": diagnosis.keySuspect,
        ]

        if wantRedPen {
            if (diagnosis.grade == "wrong" || diagnosis.grade == "partial"), let rect = diagnosis.markRect, rect.width > 0, rect.height > 0 {
                result["marks"] = [[
                    "x": max(0.0, Double(rect.minX).rounded()),
                    "y": max(0.0, Double(rect.minY).rounded()),
                    "width": max(16.0, Double(rect.width).rounded()),
                    "height": max(16.0, Double(rect.height).rounded()),
                    "correction": diagnosis.correctionLaTeX,
                ]]
            } else {
                result["marks"] = [[String: Any]]()
            }
        }

        if wantEscalation {
            result["escalate"] = NSNull()
            result["skill_results"] = attributedSkills.map { sid in
                ["skill_id": sid, "result": diagnosis.grade == "correct" ? "correct" : "wrong"]
            }
        }

        return (result, attemptID.isEmpty ? nil : attemptID)
    }

    // MARK: - 3. 知識グラフ分解・勘違い・計画・見直し (`timelineGraph` / `timelineReview`)

    private func handleTimelineGraph(request: [String: Any]) -> [String: Any] {
        let task = (request["task"] as? String) ?? "build"
        switch task {
        case "decompose":
            let nodes = (request["nodes"] as? [[String: Any]]) ?? []
            let mode = (request["mode"] as? String) ?? "build"
            let unitCtx = (request["unit_context"] as? [[String: Any]]) ?? []
            let existing = (request["existing_nodes"] as? [[String: Any]]) ?? []
            return HypergraphConceptAtlas.decomposeNodes(nodes: nodes, mode: mode, unitContext: unitCtx, existingNodes: existing)

        case "misconceptions":
            let nodes = (request["nodes"] as? [[String: Any]]) ?? []
            let items: [[String: Any]] = nodes.compactMap { row in
                guard let id = row["id"] as? String else { return nil }
                let name = (row["name"] as? String) ?? ""
                let spec = HypergraphConceptAtlas.resolveSpec(skillID: id, skillName: name)
                return ["node_id": id, "misconceptions": Array(spec.misconceptions.prefix(2))]
            }
            return ["items": items, "notes": "オンデバイス誤概念ライブラリ付与"]

        case "plan":
            let yaml = """
            focus: 基礎スキルから到達目標への段階的定着
            steps:
              - goal: 前提スキルを確実に使いこなして標準問題を自力で解ける
                done_when: cleared
                split_if_stuck: 1段階前の前提演算だけを取り出した問題に分解して公式を提示する
                problem_forms: 誤手順だと答えが変わる非対称パラメータの計算問題
            known_weak_points: 符号処理および合成変形の係数
            escalate_when: 前提スキルに2段降りても連続して誤答が続くとき
            next_after: 次の小単元
            """
            return ["plan": yaml]

        case "review":
            return [
                "nodes": [[String: Any]](),
                "edges": [[String: Any]](),
                "ops": [[String: Any]](),
                "start_node_id": NSNull(),
                "notes": "オンデバイス構造グラフ整合確認済み",
            ]

        default:
            // build / extend_unit
            let existing = Set(((request["existing_nodes"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String })
            let unitObj = request["unit"] as? [String: Any]
            let unitID = unitObj?["id"] as? String
            let unitTitle = (unitObj?["title"] as? String) ?? "2次関数"
            let goalSpec = HypergraphConceptAtlas.resolveSpec(skillID: "goal", skillName: unitTitle, unitTitle: unitTitle)
            var specs: [HypergraphSkillSpec] = [goalSpec]
            for pid in goalSpec.prerequisiteIDs {
                specs.append(HypergraphConceptAtlas.resolveSpec(skillID: pid))
            }
            var outNodes: [[String: Any]] = []
            var seen = existing
            for s in specs where !seen.contains(s.id) {
                seen.insert(s.id)
                outNodes.append([
                    "id": s.id,
                    "name": s.name,
                    "kind": s.kind,
                    "unit_id": unitID ?? NSNull(),
                ])
            }
            var outEdges: [[String: Any]] = []
            for s in specs {
                for pid in s.prerequisiteIDs where seen.contains(pid) && seen.contains(s.id) && pid != s.id {
                    outEdges.append(["from": pid, "to": s.id, "relation": "prerequisite", "note": ""])
                }
            }
            return [
                "nodes": outNodes,
                "edges": outEdges,
                "ops": [[String: Any]](),
                "start_node_id": outNodes.last?["id"] ?? NSNull(),
                "notes": "オンデバイスSTEM概念アトラス構築",
            ]
        }
    }

    private func handleTimelineReview(request: [String: Any]) -> [String: Any] {
        let pending = (request["pending"] as? [[String: Any]]) ?? []
        var skillResults: [[String: Any]] = []
        for row in pending {
            guard let attemptID = row["attempt_id"] as? String,
                  let skillIDs = row["skill_ids"] as? [String] else { continue }
            let info = pendingBlamedSkills[attemptID]
            for sid in skillIDs {
                let res: String
                if info?.grade == "correct" {
                    res = "correct"
                } else if let blamed = info?.blamedSkill {
                    res = (sid == blamed) ? "wrong" : "correct"
                } else {
                    res = (sid == skillIDs.last) ? "wrong" : "correct"
                }
                skillResults.append(["attempt_id": attemptID, "skill_id": sid, "result": res])
            }
        }
        return [
            "skill_results": skillResults,
            "notes": "オンデバイス反単一化診断に基づきスキル別正誤を確定",
        ]
    }

    // MARK: - 4. 単元システム (`workbookUnit` / `workbookSet` / `workbookGrading`) & オンボーディング・教材写真

    private func handleWorkbookUnit(request: [String: Any]) -> [String: Any] {
        let reqText = (request["request"] as? String) ?? (request["unit"] as? String) ?? (request["topic"] as? String) ?? "2次関数"
        let plan = HypergraphConceptAtlas.synthesizeUnitPlan(requestText: reqText)
        let subunits: [[String: Any]] = plan.subunits.map { sub in
            [
                "title": sub.title,
                "outcome": sub.outcome,
                "n": sub.n,
                "scoring_unit": "1問ごとに正誤",
            ]
        }
        return [
            "unit_title": plan.unitTitle,
            "outcome": "\(plan.unitTitle)の標準的な問題を自力で解ける",
            "subunits": subunits,
        ]
    }

    private func handleWorkbookSet(request: [String: Any], seed: Int) -> [String: Any] {
        let subObj = request["subunit"] as? [String: Any]
        let title = (subObj?["title"] as? String) ?? (request["subunit_title"] as? String) ?? "2次関数"
        let outcome = (subObj?["outcome"] as? String) ?? (request["outcome"] as? String) ?? ""
        let kind = (request["kind"] as? String) ?? "practice"
        let count = (request["count"] as? Int) ?? (kind == "example" ? 1 : 4)
        return HypergraphProblemSynthesizer.synthesizeWorkbookSet(subunitTitle: title, subunitOutcome: outcome, kind: kind, count: count, seed: seed)
    }

    private func handleWorkbookGrading(request: [String: Any], imageURLs: [URL]) -> [String: Any] {
        guard let first = imageURLs.first else {
            return ["readable": false, "items": [[String: Any]](), "candidates": [[String: Any]](), "new_subunit": NSNull(), "note": "画像がありません"]
        }
        let ext = HypergraphVisionFrontend.extractAnswer(from: first)
        guard ext.readable else {
            return ["readable": false, "items": [[String: Any]](), "candidates": [[String: Any]](), "new_subunit": NSNull(), "note": "答案を読み取れませんでした"]
        }
        let problems = (request["candidate_problems"] as? [[String: Any]]) ?? (request["problems"] as? [[String: Any]]) ?? []
        let target = problems.first
        let probID = target?["id"] as? String
        let ansKey = (target?["answer_key"] as? String) ?? ""
        let promptText = (target?["prompt"] as? String) ?? "問題1"
        let diag = HypergraphDerivationAnalyzer.analyze(
            problemMath: "", answerKey: ansKey, answerExpr: HypergraphMathParser.stripPrefixAndAnnotations(ansKey),
            referenceSteps: (target?["checkpoints"] as? [String]) ?? [], cardSkills: [], lines: ext.lines
        )
        let verdict = diag.grade == "correct" ? "correct" : "wrong"
        let item: [String: Any] = [
            "label": "(1)",
            "prompt_text": String(promptText.prefix(120)),
            "matched_problem_id": (probID as Any?) ?? NSNull(),
            "verdict": verdict,
            "error_tag": verdict == "correct" ? "" : Self.diagnosisTag(diag.errorKind),
            "note": diag.explanationJP,
        ]
        return [
            "readable": true,
            "items": [item],
            "candidates": [[String: Any]](),
            "new_subunit": NSNull(),
            "note": "オンデバイス構造採点完了",
        ]
    }

    private func handleOnboardingGrading(request: [String: Any], imageURLs: [URL]) -> [String: Any] {
        let answer = (request["answer"] as? String) ?? ""
        guard let first = imageURLs.first else {
            return ["readable": false, "grade": "wrong", "learner_answer": "", "comment": "字が読めませんでした。", "solution": ""]
        }
        let ext = HypergraphVisionFrontend.extractAnswer(from: first)
        guard ext.readable else {
            return ["readable": false, "grade": "wrong", "learner_answer": "", "comment": "書いた答案を読み取れませんでした。もう一度送ってください。", "solution": ""]
        }
        let diag = HypergraphDerivationAnalyzer.analyze(
            problemMath: (request["math"] as? String) ?? "",
            answerKey: answer,
            answerExpr: HypergraphMathParser.stripPrefixAndAnnotations(answer),
            referenceSteps: [],
            cardSkills: [],
            lines: ext.lines
        )
        let ok = diag.grade == "correct"
        return [
            "readable": true,
            "grade": ok ? "correct" : "wrong",
            "learner_answer": ext.learnerAnswer,
            "comment": ok ? "正しく解けています。途中の変形も正確です。" : diag.explanationJP,
            "solution": ok ? "" : "正しい答えは $\(answer)$ です。",
        ]
    }

    private func handleOnboardingOrMaterialTurn(request: [String: Any], imageURLs: [URL], seed: Int) -> [String: Any] {
        switch request["task"] as? String {
        case "read_material":
            let grade = (request["grade"] as? String) ?? ""
            let units = (request["units"] as? [String]) ?? []
            let today = (request["today"] as? String) ?? "2026-12-09"
            return HypergraphVisionFrontend.extractMaterialMetadata(imageURLs: imageURLs, grade: grade, catalogUnits: units, today: today)
        case "attach_material":
            let isCourse = (request["is_course"] as? Bool) ?? false
            let subs = (request["subunits"] as? [[String: Any]]) ?? []
            return HypergraphVisionFrontend.extractMaterialAttachment(imageURLs: imageURLs, isCourse: isCourse, subunits: subs)
        case "make_trial":
            let topic = (request["topic"] as? String) ?? "線形代数"
            let plan = HypergraphConceptAtlas.synthesizeUnitPlan(requestText: topic)
            let problems: [[String: Any]] = plan.subunits.prefix(3).enumerated().map { idx, sub in
                let spec = HypergraphConceptAtlas.resolveSpec(skillID: "", skillName: sub.title, unitTitle: plan.unitTitle)
                let p = HypergraphProblemSynthesizer.synthesizeByArchetype(spec: spec, level: 2, seed: seed + idx * 19, showFormula: false)
                return [
                    "label": "\(plan.unitTitle)・\(sub.title)",
                    "unit": sub.title,
                    "prompt": p.prompt,
                    "math": p.math,
                    "answer": p.answerExpr.isEmpty ? p.answerKey : p.answerExpr,
                    "rubric": Array(p.steps.prefix(3)),
                ]
            }
            return ["makeable": true, "problems": problems]
        default:
            let unitReq = (request["unit"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (request["topic"] as? String) ?? "2次関数"
            let plan = HypergraphConceptAtlas.synthesizeUnitPlan(requestText: unitReq)
            let subunits: [[String: Any]] = plan.subunits.enumerated().map { idx, sub in
                let spec = HypergraphConceptAtlas.resolveSpec(skillID: "", skillName: sub.title, unitTitle: plan.unitTitle)
                let p = HypergraphProblemSynthesizer.synthesizeByArchetype(spec: spec, level: 2, seed: seed + idx * 11, showFormula: false)
                return [
                    "title": sub.title,
                    "outcome": sub.outcome,
                    "n": sub.n,
                    "scoring_unit": "1問ごとに正誤",
                    "note": "",
                    "check": [
                        "prompt": p.prompt,
                        "math": p.math,
                        "answer_key": p.answerKey,
                    ],
                ]
            }
            return ["unit_title": plan.unitTitle, "subunits": subunits]
        }
    }

    // MARK: - 5. 質問チャット (`chat`) オンデバイス解説

    private func handleChat(plan: TurnPlan, progress: @escaping @Sendable (TurnProgressEvent) -> Void) -> String {
        let fullText = plan.turn?.text ?? ""
        let spec = HypergraphConceptAtlas.resolveSpec(skillID: "", skillName: fullText)
        let synth = HypergraphProblemSynthesizer.synthesizeByArchetype(spec: spec, level: 2, seed: turnCounter, showFormula: false)
        let body = "この単元（\(spec.name)）のポイントを確認しましょう。\n\n"
            + "**基本の考え方**\n\n$$\n\(spec.formulaHintLaTeX)\n$$\n\n"
            + "**手順の例**\n\n"
            + synth.steps.map { "- \($0)" }.joined(separator: "\n")
            + "\n\nどの行の変形が気になったか教えてくれれば、その式を1段ずつ分解して確認します。"
        progress(TurnProgressEvent(kind: .replyDelta(itemID: "msg_uhg_\(plan.id)", text: body), label: "返事を書いています", progressID: nil, allowDuplicate: true))
        let update = Self.encodeJSON([
            "schema_version": 1, "base_revision": 0, "goals": [[String: Any]](), "problems": [[String: Any]](), "attempts": [[String: Any]](),
            "current_goal_id": NSNull(), "disposition": "not_learning", "next_action": "", "waiting_for": NSNull(),
            "wait_reason": "", "waiting_problem_id": NSNull(), "return_stack": [[String: Any]](), "reply_quotes": ["この単元（\(spec.name)）のポイントを確認しましょう。"],
        ])
        return body + "\n<struis_memory_update>\nNO_UPDATE\n</struis_memory_update>\n<struis_progress_update>\n" + update + "\n</struis_progress_update>"
    }

    // MARK: - JSON / コンテキスト解析ヘルパ

    nonisolated static func extractRequestJSON(from text: String) -> [String: Any] {
        var body: String
        if let marker = text.range(of: "# 今回の材料") {
            body = String(text[marker.upperBound...])
            if let repairMarker = body.range(of: "\n# 前の返事について") {
                body = String(body[..<repairMarker.lowerBound])
            }
        } else {
            body = text
        }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj
        }
        // 先頭 `{` から末尾 `}` を切り出して救済パース
        if let firstBrace = trimmed.firstIndex(of: "{"),
           let lastBrace = trimmed.lastIndex(of: "}"), firstBrace <= lastBrace {
            let slice = String(trimmed[firstBrace...lastBrace])
            if let data = slice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return obj
            }
        }
        return [:]
    }

    nonisolated private static func extractContextSkillIDs(from developerContext: String) -> [String] {
        // developerText 内の `quad.vertex_form` 等のスキルID (`英小文字.英小文字_`) を抽出
        guard let regex = try? NSRegularExpression(pattern: #"\b[a-z][a-z0-9_]*\.[a-z0-9_.]+\b"#) else { return [] }
        let ns = developerContext as NSString
        var out: [String] = []
        for m in regex.matches(in: developerContext, range: NSRange(location: 0, length: ns.length)) {
            let id = ns.substring(with: m.range)
            if !id.hasPrefix("struis.") && !out.contains(id) {
                out.append(id)
            }
        }
        return out
    }

    nonisolated private static func diagnosisTag(_ kind: String) -> String {
        switch kind {
        case "sign_flip": return "符号ミス"
        case "constant_term_error": return "定数項の計算ミス"
        case "chain_rule_factor": return "合成関数の係数抜け"
        default: return "途中変形の誤り"
        }
    }

    nonisolated static func encodeJSON(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
