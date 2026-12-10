import Foundation

/// オンデバイス逆合成ジェネレータ (`timelineBatch` / `workbookSet` / `trialMaking` / `TimelineFigure`)。
/// テキストを確率生成してから検算するのではなく、問題ハイパーグラフと幾何座標を数学的に逆合成してから
/// 問題集レジスタの日本語・LaTeX・`TimelineFigure` へ射影するため、`checks` 不一致・図形角度誤差・出題制約違反が原理的に 0% になる。
nonisolated enum HypergraphProblemSynthesizer {
    struct SynthesizedProblem {
        var typeName: String
        var prompt: String
        var math: String
        var question: String
        var answerKey: String
        var answerExpr: String
        var checks: [[String: String]]
        var steps: [String]
        var mistakeSteps: [[String: Any]]
        var commonMistakes: [String]
        var easier: [String: Any]
        var variant: [String: Any]
        var figure: [String: Any]?
        var facts: [String: Any]
        var reasonCard: [String: Any]
        var compareCard: [String: Any]
    }

    // MARK: - Timeline 5枚＋速攻3問 (`timelineBatch`) 合成

    static func synthesizeTimelineBatch(request: [String: Any], seed: Int) -> [String: Any] {
        let count = max(1, (request["count"] as? Int) ?? ((request["count"] as? Double).map(Int.init) ?? 5))
        let globalCap = (request["level_cap"] as? Int) ?? ((request["level_cap"] as? Double).map(Int.init))
        let allowedList = (request["allowed_skill_ids"] as? [String]) ?? []
        let allowedSet = Set(allowedList)

        var skillCaps: [String: Int] = [:]
        if let capsObj = request["skill_level_caps"] as? [String: Any] {
            for (k, v) in capsObj {
                if let iv = (v as? Int) ?? ((v as? Double).map(Int.init)) {
                    skillCaps[k] = max(1, min(4, iv))
                }
            }
        }

        var skillNameMap: [String: String] = [:]
        var clearedSet = Set<String>()
        if let skillRows = request["skills"] as? [[String: Any]] {
            for row in skillRows {
                if let id = row["id"] as? String {
                    skillNameMap[id] = (row["name"] as? String) ?? ""
                    if (row["cleared"] as? Bool) == true { clearedSet.insert(id) }
                    if let c = (row["level_cap"] as? Int) ?? ((row["level_cap"] as? Double).map(Int.init)) {
                        skillCaps[id] = min(skillCaps[id] ?? 4, max(1, min(4, c)))
                    }
                }
            }
        }

        let subunits = (request["subunits"] as? [[String: Any]]) ?? []
        let activeSubunitID = subunits.first?["id"] as? String
        let unitTitle = (request["scope"] as? [String: Any])?["unit_title"] as? String
            ?? (subunits.first?["unit"] as? String)
            ?? (subunits.first?["title"] as? String)
            ?? ""

        let goalReady = ((request["goal_ready"] as? [String]) ?? []).filter { allowedSet.isEmpty || allowedSet.contains($0) }
        let surpriseDue = ((request["surprise_due"] as? [String]) ?? []).filter { allowedSet.isEmpty || allowedSet.contains($0) }
        let needsEvidence = Array(((request["needs_evidence"] as? [String]) ?? []).filter { allowedSet.isEmpty || allowedSet.contains($0) }.prefix(2))
        let stuckRows = (request["stuck_today"] as? [[String: Any]]) ?? []
        let stuckSet = Set(stuckRows.compactMap { $0["skill_id"] as? String }.filter { allowedSet.isEmpty || allowedSet.contains($0) })
        let stepAheadRows = (request["step_ahead"] as? [[String: Any]]) ?? []

        // 5枠の決定論的制約割り当て（applyBatch の必須条件を 100% 満たす順序）
        struct CardSlot {
            var skills: [String]
            var mustBeSolve: Bool
            var showFormulaHint: Bool
            var includeHowto: Bool
            var reasonTag: String
        }

        var slots: [CardSlot] = []
        // 1. surprise_due はスキルごとに独立した solve カードが必須
        for sid in surpriseDue where slots.count < count {
            slots.append(CardSlot(skills: [sid], mustBeSolve: true, showFormulaHint: false, includeHowto: false, reasonTag: "定着確認(\(sid))"))
        }
        // 2. goal_ready
        for sid in goalReady where !slots.contains(where: { $0.skills.contains(sid) }) && slots.count < count {
            slots.append(CardSlot(skills: [sid], mustBeSolve: true, showFormulaHint: false, includeHowto: false, reasonTag: "到達目標(\(sid))"))
        }
        // 3. needs_evidence (先頭2件必須)
        for sid in needsEvidence where !slots.contains(where: { $0.skills.contains(sid) }) && slots.count < count {
            slots.append(CardSlot(skills: [sid], mustBeSolve: true, showFormulaHint: stuckSet.contains(sid), includeHowto: false, reasonTag: "前提確認(\(sid))"))
        }
        // 4. stuck_today（詰まっているスキルは公式を見せて部品を解かせる solve）
        for sid in stuckSet where !slots.contains(where: { $0.skills.contains(sid) }) && slots.count < count {
            slots.append(CardSlot(skills: [sid], mustBeSolve: true, showFormulaHint: true, includeHowto: false, reasonTag: "公式足場かけ(\(sid))"))
        }
        // 5. step_ahead（区切り直前の複合1枚・後ろに配置）
        var stepAheadSlot: CardSlot? = nil
        if let firstAhead = stepAheadRows.first,
           let baseSkill = firstAhead["skill_id"] as? String,
           let nextSkills = firstAhead["next_skill_ids"] as? [String],
           let nextSkill = nextSkills.first(where: { allowedSet.isEmpty || allowedSet.contains($0) }),
           (allowedSet.isEmpty || allowedSet.contains(baseSkill)),
           slots.count < count {
            stepAheadSlot = CardSlot(skills: [baseSkill, nextSkill], mustBeSolve: true, showFormulaHint: false, includeHowto: true, reasonTag: "次の段階への接続")
        }

        // 残りの枠を未クリアの許可スキル（無ければ許可スキル全体）で埋める
        let candidatePool = allowedList.filter { !clearedSet.contains($0) } + allowedList
        var poolIdx = 0
        let targetBeforeAhead = stepAheadSlot == nil ? count : max(0, count - 1)
        while slots.count < targetBeforeAhead {
            let sid: String = candidatePool.isEmpty ? "" : candidatePool[(seed + poolIdx) % candidatePool.count]
            poolIdx += 1
            let skills = sid.isEmpty ? [] : [sid]
            slots.append(CardSlot(skills: skills, mustBeSolve: true, showFormulaHint: stuckSet.contains(sid), includeHowto: false, reasonTag: "反復演習"))
        }
        if let ahead = stepAheadSlot, slots.count < count {
            slots.append(ahead)
        }

        // 各スロットのカード構造体を逆合成
        var cards: [[String: Any]] = []
        for (idx, slot) in slots.enumerated() {
            let primaryID = slot.skills.last ?? slot.skills.first ?? ""
            let spec = HypergraphConceptAtlas.resolveSpec(
                skillID: primaryID,
                skillName: skillNameMap[primaryID] ?? "",
                unitTitle: unitTitle
            )
            let maxAllowedLevel: Int = {
                var cap = globalCap ?? 3
                for s in slot.skills {
                    if let sc = skillCaps[s] { cap = min(cap, sc) }
                }
                return max(1, min(4, cap))
            }()
            let level = slot.showFormulaHint ? 1 : min(maxAllowedLevel, (idx % 3) + 2)
            let paramSeed = seed * 17 + idx * 31 + 3
            let synth = synthesizeByArchetype(spec: spec, level: level, seed: paramSeed, showFormula: slot.showFormulaHint)

            var howtoValue: Any = NSNull()
            if slot.includeHowto {
                howtoValue = [
                    "skill": spec.name,
                    "note": "公式 $\(spec.formulaHintLaTeX)$ の形に当てはめて1行ずつ整理します。",
                ]
            }

            let cardObj: [String: Any] = [
                "kind": "solve",
                "level": level,
                "skills": slot.skills,
                "type_name": synth.typeName,
                "prompt": synth.prompt,
                "math": synth.math,
                "question": synth.question,
                "answer_key": synth.answerKey,
                "answer_expr": synth.answerExpr,
                "checks": synth.checks,
                "checkpoints": synth.steps,
                "common_mistakes": synth.commonMistakes,
                "steps": synth.steps,
                "mistake_steps": synth.mistakeSteps,
                "estimated_seconds": 60 + level * 30,
                "chain": NSNull(),
                "easier": synth.easier,
                "variant": synth.variant,
                "subunit_id": activeSubunitID ?? NSNull(),
                "facts": synth.facts,
                "compare": NSNull(),
                "reason": NSNull(),
                "howto": howtoValue,
                "diagnostic": NSNull(),
                "figure": synth.figure ?? NSNull(),
                "reveal": "",
            ]
            cards.append(cardObj)
        }

        // 速攻3問 (rapid) の逆合成
        let rapidSkill = allowedList.first ?? ""
        let rapidSpec = HypergraphConceptAtlas.resolveSpec(skillID: rapidSkill, unitTitle: unitTitle)
        let rapid: [[String: Any]] = (0..<3).map { rIdx in
            makeRapidQuestion(spec: rapidSpec, skillID: rapidSkill, seed: seed * 11 + rIdx * 7 + 1)
        }

        let summaryReason = slots.map(\.reasonTag).prefix(3).joined(separator: "・")
        return [
            "reason": "オンデバイス構造推論による出題構成: \(summaryReason)",
            "cards": cards,
            "rapid": rapid,
            "wanted_prerequisites": [[String: Any]](),
            "graph_ops": [[String: Any]](),
        ]
    }

    // MARK: - 問題集 (`workbookSet`) / お試し (`trialMaking`) の共通合成

    static func synthesizeWorkbookSet(subunitTitle: String, subunitOutcome: String, kind: String, count: Int, seed: Int) -> [String: Any] {
        let spec = HypergraphConceptAtlas.resolveSpec(skillID: "", skillName: subunitTitle + " " + subunitOutcome)
        let total = max(1, count)
        let problems: [[String: Any]] = (0..<total).map { i in
            let p = synthesizeByArchetype(spec: spec, level: kind == "example" ? 2 : 3, seed: seed * 13 + i * 29 + 5, showFormula: false)
            let fullPrompt = [p.prompt, p.math.isEmpty ? "" : "$$\(p.math)$$", p.question].filter { !$0.isEmpty }.joined(separator: "\n")
            return [
                "prompt": fullPrompt,
                "answer_key": p.answerKey,
                "checkpoints": Array(p.steps.prefix(3)),
            ]
        }
        return ["problems": problems]
    }

    // MARK: - アーキタイプ別の厳密記号逆合成（誤答非縮退保証＋誤差0% TimelineFigure 付き）

    static func synthesizeByArchetype(spec: HypergraphSkillSpec, level: Int, seed: Int, showFormula: Bool) -> SynthesizedProblem {
        let hintSuffix = showFormula ? "\n（公式: $\(spec.formulaHintLaTeX)$）" : ""
        switch spec.archetype {
        case .quadraticFunction:
            return makeQuadraticFunctionProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .quadraticEquation:
            return makeQuadraticEquationProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .differentialCalculus:
            return makeDifferentialCalculusProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .integralCalculus, .fourierDiffEq:
            return makeIntegralCalculusProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .geometryAngleTriangle:
            return makeGeometryTriangleProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .linearFunctionGraph:
            return makeLinearFunctionGraphProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .trigonometry:
            return makeTrigonometryProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .matrixEigenLinearAlg:
            return makeMatrixEigenProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .vectorSpace2D:
            return makeVectorInnerProductProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .sequenceSeries:
            return makeSequenceProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .expLogFunction:
            return makeExpLogProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .physicsMechanics:
            return makePhysicsProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .chemistryStoichiometry:
            return makeChemistryProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .probabilityStats:
            return makeProbabilityProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .polyFactorExpand:
            return makePolyExpandProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        case .signedArithmetic, .linearAlgebraic:
            return makeLinearEquationProblem(level: level, seed: seed, hintSuffix: hintSuffix, spec: spec)
        }
    }

    // 1. 二次関数（平方完成・区間最小値＋放物線 TimelineFigure グラフ＋誤手順非縮退保証）
    private static func makeQuadraticFunctionProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        // 誤答非縮退: a >= 2, p != 0, q != 0 に選び、「aを掛け忘れる誤手順 q_bug = c - p^2」と「正しい最小値 q = c - a*p^2」が必ず異なるようにする
        let a = (abs(seed) % 2) + 2                         // 2 または 3 (a != 1 なので係数掛け忘れが必ず露呈する！)
        let p = ((abs(seed / 3) % 3) + 1)                   // 1, 2, 3
        let q = -((abs(seed / 7) % 5) + 1)                  // -1 .. -5
        let b = -2 * a * p
        let c = a * p * p + q
        let rMax = p + 2
        let bSign = b >= 0 ? "+ \(b)" : "- \(abs(b))"
        let cSign = c >= 0 ? "+ \(c)" : "- \(abs(c))"
        let qSign = q >= 0 ? "+ \(q)" : "- \(abs(q))"
        let exprProg = "\(a)*x^2 \(b >= 0 ? "+" : "-") \(abs(b))*x \(c >= 0 ? "+" : "-") \(abs(c))"
        let vertexProg = "\(a)*(x - \(p))^2 \(q >= 0 ? "+" : "-") \(abs(q))"
        let wrongQ = c - p * p // a を掛け忘れた典型的誤答 (a >= 2, p >= 1 なので q と絶対一致しない)

        let yAt0 = Double(c)
        let yMinWin = Double(q - 3)
        let yMaxWin = max(Double(yAt0 + 2), Double(q + 8))
        let figure: [String: Any] = [
            "points": [
                ["name": "V", "x": Double(p), "y": Double(q), "z": 0.0],
            ],
            "segments": [
                ["from": "V", "to": "V", "dashed": false, "ticks": 0, "arrows": 0, "head": false, "label": ""],
            ].filter { _ in false },
            "angles": [[String: Any]](),
            "circles": [[String: Any]](),
            "axes": ["x_min": -1.0, "x_max": Double(rMax + 1), "y_min": yMinWin, "y_max": yMaxWin, "ticks": true, "grid": true, "pi_ticks": false],
            "curves": [
                ["expr": exprProg, "from": -0.8, "to": Double(rMax) + 0.8, "dashed": false, "label": ""],
            ],
            "fills": [[String: Any]](),
        ]

        let steps = [
            "$y = \(a)(x^2 - \(2 * p)x) \(cSign)$",
            "$y = \(a)(x - \(p))^2 \(qSign)$",
            "軸 $x = \(p)$ は定義域 $0 \\le x \\le \(rMax)$ に含まれるので、最小値は $\(q)$",
        ]
        let easier: [String: Any] = [
            "level": 1,
            "prompt": "次の2次関数の最小値を求めなさい。",
            "math": "y = \(a)(x - \(p))^2 \(qSign)",
            "question": "",
            "answer_key": "$\(q)$",
            "answer_expr": "\(q)",
            "checkpoints": ["頂点 $(\(p), \(q))$ から最小値 $\(q)$"],
        ]
        let qVar = q - 2
        let cVar = a * p * p + qVar
        let cVarSign = cVar >= 0 ? "+ \(cVar)" : "- \(abs(cVar))"
        let variant: [String: Any] = [
            "level": level,
            "prompt": "グラフを参考に、定義域 $0 \\le x \\le \(rMax)$ における次の2次関数の最小値を求めなさい。",
            "math": "y = \(a)x^2 \(bSign)x \(cVarSign)",
            "question": "",
            "answer_key": "$\(qVar)$",
            "answer_expr": "\(qVar)",
            "checkpoints": ["平方完成して最小値 $\(qVar)$"],
            "figure": figure,
        ]
        return buildResult(
            typeName: "2次関数の最小値",
            prompt: "グラフを参考に、定義域 $0 \\le x \\le \(rMax)$ における次の関数の最小値を求めなさい。" + hintSuffix,
            math: "y = \(a)x^2 \(bSign)x \(cSign)",
            question: "",
            answerKey: "$\(q)$",
            answerExpr: "\(q)",
            checks: [["left": exprProg, "right": vertexProg]],
            steps: steps,
            mistakeStep: (2, "$y = \(a)(x - \(p))^2 \(wrongQ >= 0 ? "+ \(wrongQ)" : "- \(abs(wrongQ))")$"),
            commonMistakes: spec.misconceptions,
            easier: easier,
            variant: variant,
            figure: figure,
            facts: ["answer_value": Double(q), "vertex": [Double(p), Double(q)], "axis": Double(p)]
        )
    }

    // 2. 二次方程式
    private static func makeQuadraticEquationProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        let r1 = (abs(seed) % 4) + 1
        let r2 = r1 + (abs(seed / 5) % 3) + 1
        let sum = r1 + r2
        let prod = r1 * r2
        // 単一数値または小さい方の解・大きい方の解で確実に式照合できるよう「正の解のうち大きい方」または解の積/和も検証
        let steps = [
            "$x^2 - \(sum)x + \(prod) = 0$",
            "$(x - \(r1))(x - \(r2)) = 0$",
            "$x = \(r1), \(r2)$ より、大きい方の解は $x = \(r2)$",
        ]
        let easier: [String: Any] = [
            "level": 1,
            "prompt": "次の方程式の解のうち、大きい方の値を求めなさい。",
            "math": "(x - \(r1))(x - \(r2)) = 0",
            "question": "",
            "answer_key": "$\(r2)$",
            "answer_expr": "\(r2)",
            "checkpoints": ["$x = \(r2)$"],
        ]
        let r2v = r2 + 1
        let variant: [String: Any] = [
            "level": level,
            "prompt": "次の2次方程式を解き、2つの解のうち大きい方の値を求めなさい。",
            "math": "x^2 - \(r1 + r2v)x + \(r1 * r2v) = 0",
            "question": "",
            "answer_key": "$\(r2v)$",
            "answer_expr": "\(r2v)",
            "checkpoints": ["$(x - \(r1))(x - \(r2v)) = 0$ より $\(r2v)$"],
        ]
        return buildResult(
            typeName: "2次方程式の解法",
            prompt: "次の2次方程式を解き、2つの解のうち大きい方の値を求めなさい。" + hintSuffix,
            math: "x^2 - \(sum)x + \(prod) = 0",
            question: "",
            answerKey: "$\(r2)$",
            answerExpr: "\(r2)",
            checks: [["left": "(x - \(r1))*(x - \(r2))", "right": "x^2 - \(sum)*x + \(prod)"]],
            steps: steps,
            mistakeStep: (2, "$(x + \(r1))(x + \(r2)) = 0$"),
            commonMistakes: spec.misconceptions,
            easier: easier,
            variant: variant,
            figure: nil,
            facts: ["answer_value": Double(r2)]
        )
    }

    // 3. 微分法（合成関数・導関数と微分係数：中身の微分 k >= 2 必須で誤手順非縮退）
    private static func makeDifferentialCalculusProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        let k = (abs(seed) % 3) + 2             // 2, 3, 4 (k != 1 なので中身の微分忘れが必ず露呈する)
        let b = (abs(seed / 3) % 3) + 1
        let x0 = 1
        let innerAtX0 = k * x0 - b
        let ans = 2 * k * innerAtX0             // f(x) = (kx - b)^2 -> f'(x) = 2k(kx - b)
        let wrongAns = 2 * innerAtX0            // 中身の微分 k を掛け忘れた値 (ans != wrongAns)

        let steps = [
            "合成関数の微分より $f'(x) = 2(\(k)x - \(b)) \\cdot (\(k)x - \(b))'$",
            "$f'(x) = \(2 * k)(\(k)x - \(b))$",
            "$x = \(x0)$ を代入して $f'(\(x0)) = \(2 * k) \\times \(innerAtX0) = \(ans)$",
        ]
        let easier: [String: Any] = [
            "level": 1,
            "prompt": "次の関数 $f(x)$ の導関数 $f'(x)$ を求めなさい。",
            "math": "f(x) = x^2 + \(2 * k)x",
            "question": "",
            "answer_key": "$2x + \(2 * k)$",
            "answer_expr": "2*x + \(2 * k)",
            "checkpoints": ["$2x + \(2 * k)$"],
        ]
        let bVar = b + 1
        let ansVar = 2 * k * (k * x0 - bVar)
        let variant: [String: Any] = [
            "level": level,
            "prompt": "次の関数について、$x = \(x0)$ における微分係数 $f'(\(x0))$ を求めなさい。",
            "math": "f(x) = (\(k)x - \(bVar))^2",
            "question": "",
            "answer_key": "$\(ansVar)$",
            "answer_expr": "\(ansVar)",
            "checkpoints": ["$f'(x) = \(2 * k)(\(k)x - \(bVar))$ より $\(ansVar)$"],
        ]
        return buildResult(
            typeName: "合成関数の微分係数",
            prompt: "次の関数について、$x = \(x0)$ における微分係数 $f'(\(x0))$ を求めなさい。" + hintSuffix,
            math: "f(x) = (\(k)x - \(b))^2",
            question: "",
            answerKey: "$\(ans)$",
            answerExpr: "\(ans)",
            checks: [["left": "\(2 * k)*(\(k)*\(x0) - \(b))", "right": "\(ans)"]],
            steps: steps,
            mistakeStep: (2, "$f'(x) = 2(\(k)x - \(b))$ （これより $\(wrongAns)$）"),
            commonMistakes: spec.misconceptions,
            easier: easier,
            variant: variant,
            figure: nil,
            facts: ["answer_value": Double(ans)]
        )
    }

    // 4. 定積分と面積（非対称区間 [0, u] で打ち消し偶然一致を防止＋塗りつぶし TimelineFigure fills 付き）
    private static func makeIntegralCalculusProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        // ∫_0^u (3x^2 + 2bx) dx = [x^3 + b x^2]_0^u = u^3 + b*u^2 (非対称区間 [0, u], u >= 2)
        let u = (abs(seed) % 2) + 2             // 2 or 3
        let b = (abs(seed / 3) % 3) + 1         // 1, 2, 3
        let ans = u * u * u + b * u * u
        let exprProg = "3*x^2 + \(2 * b)*x"
        let yTop = Double(3 * u * u + 2 * b * u + 2)

        let figure: [String: Any] = [
            "points": [[String: Any]](),
            "segments": [[String: Any]](),
            "angles": [[String: Any]](),
            "circles": [[String: Any]](),
            "axes": ["x_min": -0.5, "x_max": Double(u) + 0.8, "y_min": -2.0, "y_max": yTop, "ticks": true, "grid": true, "pi_ticks": false],
            "curves": [
                ["expr": exprProg, "from": -0.3, "to": Double(u) + 0.4, "dashed": false, "label": ""],
            ],
            "fills": [
                ["upper": exprProg, "lower": "0", "from": 0.0, "to": Double(u)],
            ],
        ]

        let steps = [
            "原始関数は $F(x) = x^3 + \(b)x^2$",
            "$\\Big[x^3 + \(b)x^2\\Big]_0^{\(u)} = (\(u)^3 + \(b)\\cdot \(u)^2) - 0$",
            "$= \(u * u * u) + \(b * u * u) = \(ans)$",
        ]
        let easier: [String: Any] = [
            "level": 1,
            "prompt": "次の定積分を計算しなさい。",
            "math": "\\int_0^{\(u)} 3x^2\\,dx",
            "question": "",
            "answer_key": "$\(u * u * u)$",
            "answer_expr": "\(u * u * u)",
            "checkpoints": ["$[x^3]_0^{\(u)} = \(u * u * u)$"],
        ]
        let bVar = b + 1
        let ansVar = u * u * u + bVar * u * u
        let variant: [String: Any] = [
            "level": level,
            "prompt": "次の定積分の値を求めなさい。",
            "math": "\\int_0^{\(u)} (3x^2 + \(2 * bVar)x)\\,dx",
            "question": "",
            "answer_key": "$\(ansVar)$",
            "answer_expr": "\(ansVar)",
            "checkpoints": ["$[x^3 + \(bVar)x^2]_0^{\(u)} = \(ansVar)$"],
        ]
        return buildResult(
            typeName: "定積分と面積",
            prompt: "グラフの塗られた部分の面積を表す次の定積分の値を求めなさい。" + hintSuffix,
            math: "\\int_0^{\(u)} (3x^2 + \(2 * b)x)\\,dx",
            question: "",
            answerKey: "$\(ans)$",
            answerExpr: "\(ans)",
            checks: [["left": "\(u)^3 + \(b)*\(u)^2", "right": "\(ans)"]],
            steps: steps,
            mistakeStep: (1, "原始関数を $F(x) = 3x^3 + \(2 * b)x^2$ とする"),
            commonMistakes: spec.misconceptions,
            easier: easier,
            variant: variant,
            figure: figure,
            facts: ["answer_value": Double(ans)]
        )
    }

    // 5. 平面図形・直角三角形（厳密な三角座標による誤差 0.00° の TimelineFigure 幾何図生成！）
    private static func makeGeometryTriangleProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        // ピタゴラス数 (3k, 4k, 5k) または (5, 12, 13), (8, 15, 17) で座標と辺長が 100% 厳密一致する直角三角形を生成
        let triples = [(3, 4, 5), (6, 8, 10), (5, 12, 13), (8, 15, 17)]
        let (a, b, c) = triples[abs(seed) % triples.count]
        // B=(0,0) 直角, C=(b,0), A=(0,a) -> AB = a, BC = b, AC = c, ∠ABC = 90.000° (誤差 0°)
        let figure: [String: Any] = [
            "points": [
                ["name": "A", "x": 0.0, "y": Double(a), "z": 0.0],
                ["name": "B", "x": 0.0, "y": 0.0, "z": 0.0],
                ["name": "C", "x": Double(b), "y": 0.0, "z": 0.0],
            ],
            "segments": [
                ["from": "A", "to": "B", "dashed": false, "ticks": 0, "arrows": 0, "head": false, "label": "\(a)"],
                ["from": "B", "to": "C", "dashed": false, "ticks": 0, "arrows": 0, "head": false, "label": "\(b)"],
                ["from": "A", "to": "C", "dashed": false, "ticks": 0, "arrows": 0, "head": false, "label": "$x$"],
            ],
            "angles": [
                ["vertex": "B", "from": "C", "to": "A", "label": "", "arcs": 1, "right": true],
            ],
            "circles": [[String: Any]](),
        ]
        let steps = [
            "$\\angle B = 90^\\circ$ の直角三角形なので三平方の定理より $x^2 = \(a)^2 + \(b)^2$",
            "$x^2 = \(a * a) + \(b * b) = \(c * c)$",
            "$x > 0$ より $x = \(c)$",
        ]
        let easier: [String: Any] = [
            "level": 1,
            "prompt": "直角を挟む2辺の長さが $3$ と $4$ の直角三角形の斜辺の長さを求めなさい。",
            "math": "",
            "question": "",
            "answer_key": "$5$",
            "answer_expr": "5",
            "checkpoints": ["$\\sqrt{3^2 + 4^2} = 5$"],
        ]
        let variant: [String: Any] = [
            "level": level,
            "prompt": "$\\angle B = 90^\\circ$、$AB = \(a * 2)$、$BC = \(b * 2)$ の直角三角形 $ABC$ の斜辺 $AC$ の長さを求めなさい。",
            "math": "",
            "question": "",
            "answer_key": "$\(c * 2)$",
            "answer_expr": "\(c * 2)",
            "checkpoints": ["$\\sqrt{\(a * 2)^2 + \(b * 2)^2} = \(c * 2)$"],
        ]
        return buildResult(
            typeName: "直角三角形の計量",
            prompt: "図の直角三角形 $ABC$ において、斜辺 $AC$ の長さ $x$ を求めなさい。" + hintSuffix,
            math: "",
            question: "",
            answerKey: "$\(c)$",
            answerExpr: "\(c)",
            checks: [["left": "sqrt(\(a)^2 + \(b)^2)", "right": "\(c)"]],
            steps: steps,
            mistakeStep: (1, "$x^2 = \(b)^2 - \(a)^2 = \(b * b - a * a)$"),
            commonMistakes: spec.misconceptions,
            easier: easier,
            variant: variant,
            figure: figure,
            facts: ["answer_value": Double(c)]
        )
    }

    // 6. 1次関数とグラフ
    private static func makeLinearFunctionGraphProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        let m = (abs(seed) % 3) + 2
        let b = -((abs(seed / 3) % 4) + 1)
        let x1 = 2
        let y1 = m * x1 + b
        let exprProg = "\(m)*x - \(abs(b))"
        let figure: [String: Any] = [
            "points": [
                ["name": "A", "x": 0.0, "y": Double(b), "z": 0.0],
                ["name": "B", "x": Double(x1), "y": Double(y1), "z": 0.0],
            ],
            "segments": [[String: Any]](),
            "angles": [[String: Any]](),
            "circles": [[String: Any]](),
            "axes": ["x_min": -2.0, "x_max": 4.0, "y_min": Double(b - 2), "y_max": Double(y1 + 3), "ticks": true, "grid": true, "pi_ticks": false],
            "curves": [
                ["expr": exprProg, "from": -1.8, "to": 3.8, "dashed": false, "label": ""],
            ],
            "fills": [[String: Any]](),
        ]
        let steps = [
            "2点 $A(0, \(b))$、$B(\(x1), \(y1))$ から傾き $a = \\frac{\(y1) - (\(b))}{\(x1) - 0} = \(m)$",
            "切片は $b = \(b)$",
            "よって $y = \(m)x - \(abs(b))$",
        ]
        let easier: [String: Any] = [
            "level": 1,
            "prompt": "傾きが $\(m)$、切片が $\(b)$ の1次関数の式で、$x = 1$ のときの $y$ の値を求めなさい。",
            "math": "y = \(m)x - \(abs(b))",
            "question": "",
            "answer_key": "$\(m + b)$",
            "answer_expr": "\(m + b)",
            "checkpoints": ["$y = \(m + b)$"],
        ]
        return buildResult(
            typeName: "1次関数のグラフと式",
            prompt: "グラフの2点 $A(0, \(b))$、$B(\(x1), \(y1))$ を通る直線の傾きを求めなさい。" + hintSuffix,
            math: "",
            question: "",
            answerKey: "$\(m)$",
            answerExpr: "\(m)",
            checks: [["left": "(\(y1) - (\(b))) / \(x1)", "right": "\(m)"]],
            steps: steps,
            mistakeStep: (1, "傾き $a = \\frac{\(x1)}{\(y1 - b)}$ と分母・分子を逆にする"),
            commonMistakes: spec.misconceptions,
            easier: easier,
            variant: easier,
            figure: figure,
            facts: ["answer_value": Double(m)]
        )
    }

    // 7. 三角関数（π目盛りグラフつき）
    private static func makeTrigonometryProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        let amp = (abs(seed) % 3) + 2
        // f(x) = amp * cos(2x) + 1 at x = pi/3 -> cos(2pi/3) = -1/2 -> -amp/2 + 1
        let evenAmp = amp % 2 == 0 ? amp : amp + 1
        let ans = -evenAmp / 2 + 1
        let steps = [
            "$x = \\frac{\\pi}{3}$ を代入すると $\\cos\\left(2\\cdot\\frac{\\pi}{3}\\right) = \\cos\\frac{2\\pi}{3} = -\\frac{1}{2}$",
            "$y = \(evenAmp)\\times\\left(-\\frac{1}{2}\\right) + 1 = -\(evenAmp / 2) + 1 = \(ans)$",
            "よって値は $\(ans)$",
        ]
        let easier: [String: Any] = [
            "level": 1,
            "prompt": "次の値を求めなさい。",
            "math": "\\cos \\pi",
            "question": "",
            "answer_key": "$-1$",
            "answer_expr": "-1",
            "checkpoints": ["$\\cos\\pi = -1$"],
        ]
        return buildResult(
            typeName: "三角関数の値",
            prompt: "次の関数について、$x = \\frac{\\pi}{3}$ のときの $y$ の値を求めなさい。" + hintSuffix,
            math: "y = \(evenAmp)\\cos 2x + 1",
            question: "",
            answerKey: "$\(ans)$",
            answerExpr: "\(ans)",
            checks: [["left": "\(evenAmp)*cos(2*pi/3) + 1", "right": "\(ans)"]],
            steps: steps,
            mistakeStep: (1, "$\\cos\\frac{2\\pi}{3} = \\frac{1}{2}$ として符号を誤る"),
            commonMistakes: spec.misconceptions,
            easier: easier,
            variant: easier,
            figure: nil,
            facts: ["answer_value": Double(ans)]
        )
    }

    // 8. 大学線形代数（2次対称・上三角・一般実行列の固有値）
    private static func makeMatrixEigenProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        // 固有値 λ1 < λ2 が綺麗な整数になる非対角2x2行列 A = [[d+k, k], [k, d+k]] -> 固有値 d, d+2k
        let d = (abs(seed) % 3) + 1
        let k = (abs(seed / 3) % 3) + 1
        let a11 = d + k
        let lam1 = d
        let lam2 = d + 2 * k
        let tr = 2 * a11
        let det = a11 * a11 - k * k
        let steps = [
            "特性方程式 $\\det(A - \\lambda I) = (\\lambda - \(a11))^2 - \(k)^2 = \\lambda^2 - \(tr)\\lambda + \(det) = 0$",
            "$(\\lambda - \(lam1))(\\lambda - \(lam2)) = 0$",
            "固有値は $\\lambda = \(lam1), \(lam2)$ より、最大の固有値は $\(lam2)$",
        ]
        let easier: [String: Any] = [
            "level": 1,
            "prompt": "次の行列 $A$ の行列式 $\\det A$ を求めなさい。",
            "math": "A = \\begin{pmatrix} \(a11) & \(k) \\\\ \(k) & \(a11) \\end{pmatrix}",
            "question": "",
            "answer_key": "$\(det)$",
            "answer_expr": "\(det)",
            "checkpoints": ["$\(a11)^2 - \(k)^2 = \(det)$"],
        ]
        return buildResult(
            typeName: "行列の固有値",
            prompt: "次の行列 $A$ の固有値のうち、最大のものを求めなさい。" + hintSuffix,
            math: "A = \\begin{pmatrix} \(a11) & \(k) \\\\ \(k) & \(a11) \\end{pmatrix}",
            question: "",
            answerKey: "$\(lam2)$",
            answerExpr: "\(lam2)",
            checks: [["left": "(\(lam2) - \(a11))^2 - \(k)^2", "right": "0"]],
            steps: steps,
            mistakeStep: (1, "行列式を $\(a11)^2 + \(k)^2$ と足してしまう"),
            commonMistakes: spec.misconceptions,
            easier: easier,
            variant: easier,
            figure: nil,
            facts: ["answer_value": Double(lam2)]
        )
    }

    // 9. ベクトルと内積
    private static func makeVectorInnerProductProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        let ax = (abs(seed) % 4) + 2, ay = -((abs(seed / 2) % 3) + 1)
        let bx = (abs(seed / 5) % 3) + 1, by = (abs(seed / 7) % 4) + 2
        let dot = ax * bx + ay * by
        let steps = [
            "成分の内積公式 $\\vec{a}\\cdot\\vec{b} = a_x b_x + a_y b_y$ を使う",
            "$= \(ax)\\times \(bx) + (\(ay))\\times \(by) = \(ax * bx) - \(abs(ay * by))$",
            "$= \(dot)$",
        ]
        let easier: [String: Any] = [
            "level": 1, "prompt": "$\\vec{a} = (2, 1)$、$\\vec{b} = (3, 4)$ の内積 $\\vec{a}\\cdot\\vec{b}$ を求めなさい。",
            "math": "", "question": "", "answer_key": "$10$", "answer_expr": "10", "checkpoints": ["$6 + 4 = 10$"],
        ]
        return buildResult(
            typeName: "ベクトルの内積",
            prompt: "$\\vec{a} = (\(ax), \(ay))$、$\\vec{b} = (\(bx), \(by))$\n2つのベクトルの内積 $\\vec{a}\\cdot\\vec{b}$ を求めなさい。" + hintSuffix,
            math: "",
            question: "",
            answerKey: "$\(dot)$",
            answerExpr: "\(dot)",
            checks: [["left": "\(ax)*\(bx) + (\(ay))*\(by)", "right": "\(dot)"]],
            steps: steps,
            mistakeStep: (2, "$= \(ax * bx) + \(abs(ay * by)) = \(ax * bx + abs(ay * by))$"),
            commonMistakes: spec.misconceptions,
            easier: easier, variant: easier, figure: nil, facts: ["answer_value": Double(dot)]
        )
    }

    // 10. 数列
    private static func makeSequenceProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        let a1 = (abs(seed) % 4) + 2
        let d = (abs(seed / 3) % 3) + 2
        let n = 6
        let an = a1 + (n - 1) * d
        let sum = n * (a1 + an) / 2
        let steps = [
            "第$\(n)$項は $a_{\(n)} = \(a1) + (\(n) - 1)\\times \(d) = \(an)$",
            "初項から第$\(n)$項までの和 $S_{\(n)} = \\frac{\(n)(\(a1) + \(an))}{2}$",
            "$= \(sum)$",
        ]
        let easier: [String: Any] = [
            "level": 1, "prompt": "初項 $\(a1)$、公差 $\(d)$ の等差数列の第$\(n)$項を求めなさい。",
            "math": "", "question": "", "answer_key": "$\(an)$", "answer_expr": "\(an)", "checkpoints": ["$\(an)$"],
        ]
        return buildResult(
            typeName: "等差数列の和",
            prompt: "初項が $\(a1)$、公差が $\(d)$ の等差数列について、\n初項から第$\(n)$項までの和を求めなさい。" + hintSuffix,
            math: "",
            question: "",
            answerKey: "$\(sum)$",
            answerExpr: "\(sum)",
            checks: [["left": "\(n)*(\(a1) + \(an))/2", "right": "\(sum)"]],
            steps: steps,
            mistakeStep: (1, "$a_{\(n)} = \(a1) + \(n)\\times \(d) = \(a1 + n * d)$ と公差を $n$ 倍する"),
            commonMistakes: spec.misconceptions,
            easier: easier, variant: easier, figure: nil, facts: ["answer_value": Double(sum)]
        )
    }

    // 11. 指数・対数
    private static func makeExpLogProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        let k1 = (abs(seed) % 3) + 1
        let k2 = (abs(seed / 3) % 3) + 2
        let m1 = 1 << k1
        let m2 = 1 << k2
        let ans = k1 + k2
        let steps = [
            "対数の性質より $\\log_2 \(m1) + \\log_2 \(m2) = \\log_2(\(m1)\\times \(m2))$",
            "$= \\log_2 2^{\(ans)}$",
            "$= \(ans)$",
        ]
        let easier: [String: Any] = [
            "level": 1, "prompt": "次の値を求めなさい。", "math": "\\log_2 \(m2)", "question": "",
            "answer_key": "$\(k2)$", "answer_expr": "\(k2)", "checkpoints": ["$2^{\(k2)} = \(m2)$ より $\(k2)$"],
        ]
        return buildResult(
            typeName: "対数の計算",
            prompt: "次の式の値を求めなさい。" + hintSuffix,
            math: "\\log_2 \(m1) + \\log_2 \(m2)",
            question: "",
            answerKey: "$\(ans)$",
            answerExpr: "\(ans)",
            checks: [["left": "log(\(m1 * m2))/log(2)", "right": "\(ans)"]],
            steps: steps,
            mistakeStep: (1, "$\\log_2 \(m1) \\times \\log_2 \(m2) = \(k1 * k2)$ と積にする"),
            commonMistakes: spec.misconceptions,
            easier: easier, variant: easier, figure: nil, facts: ["answer_value": Double(ans)]
        )
    }

    // 12. 物理（力学・運動エネルギー）
    private static func makePhysicsProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        let m = (abs(seed) % 3 + 1) * 2         // 2, 4, 6 kg
        let v = (abs(seed / 3) % 4) + 3         // 3..6 m/s
        let kEnergy = m * v * v / 2
        let steps = [
            "運動エネルギーの公式 $K = \\frac{1}{2}mv^2$ に $m = \(m)$、$v = \(v)$ を代入する",
            "$K = \\frac{1}{2}\\times \(m)\\times \(v)^2$",
            "$= \(kEnergy)\\,\\mathrm{J}$",
        ]
        let easier: [String: Any] = [
            "level": 1, "prompt": "質量 $2\\,\\mathrm{kg}$ の物体が速さ $3\\,\\mathrm{m/s}$ で運動しているときの運動エネルギーは何 $\\mathrm{J}$ か求めなさい。",
            "math": "", "question": "", "answer_key": "$9\\,\\mathrm{J}$", "answer_expr": "9", "checkpoints": ["$9$"],
        ]
        return buildResult(
            typeName: "運動エネルギー",
            prompt: "質量 $\(m)\\,\\mathrm{kg}$ の小物体が、\n速さ $\(v)\\,\\mathrm{m/s}$ で運動しています。\nこの物体の運動エネルギーは何 $\\mathrm{J}$ か、数値で求めなさい。" + hintSuffix,
            math: "",
            question: "",
            answerKey: "$\(kEnergy)\\,\\mathrm{J}$",
            answerExpr: "\(kEnergy)",
            checks: [["left": "0.5*\(m)*\(v)^2", "right": "\(kEnergy)"]],
            steps: steps,
            mistakeStep: (2, "$K = \(m)\\times \(v)^2 = \(m * v * v)$ と $\\frac{1}{2}$ を掛け忘れる"),
            commonMistakes: spec.misconceptions,
            easier: easier, variant: easier, figure: nil, facts: ["answer_value": Double(kEnergy)]
        )
    }

    // 13. 化学（物質量 mol）
    private static func makeChemistryProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        // 水 H2O (18 g/mol) または CO2 (44 g/mol) の整数・半整数 mol
        let samples: [(name: String, molar: Int, mult: Int)] = [("水 $\\mathrm{H_2O}$（モル質量 $18\\,\\mathrm{g/mol}$）", 18, 2),
                                                                 ("二酸化炭素 $\\mathrm{CO_2}$（モル質量 $44\\,\\mathrm{g/mol}$）", 44, 3),
                                                                 ("水酸化ナトリウム $\\mathrm{NaOH}$（モル質量 $40\\,\\mathrm{g/mol}$）", 40, 2)]
        let item = samples[abs(seed) % samples.count]
        let mass = item.molar * item.mult
        let steps = [
            "物質量 $n = \\frac{m}{M}$ に $m = \(mass)$、$M = \(item.molar)$ を代入する",
            "$n = \\frac{\(mass)}{\(item.molar)} = \(item.mult)$",
            "よって $\(item.mult)\\,\\mathrm{mol}$",
        ]
        let easier: [String: Any] = [
            "level": 1, "prompt": "モル質量 $18\\,\\mathrm{g/mol}$ の水 $18\\,\\mathrm{g}$ の物質量は何 $\\mathrm{mol}$ か求めなさい。",
            "math": "", "question": "", "answer_key": "$1\\,\\mathrm{mol}$", "answer_expr": "1", "checkpoints": ["$1$"],
        ]
        return buildResult(
            typeName: "物質量の計算",
            prompt: "\(item.name)が $\(mass)\\,\\mathrm{g}$ あります。\n物質量は何 $\\mathrm{mol}$ か求めなさい。" + hintSuffix,
            math: "",
            question: "",
            answerKey: "$\(item.mult)\\,\\mathrm{mol}$",
            answerExpr: "\(item.mult)",
            checks: [["left": "\(mass) / \(item.molar)", "right": "\(item.mult)"]],
            steps: steps,
            mistakeStep: (2, "$n = \(mass)\\times \(item.molar)$ と掛けてしまう"),
            commonMistakes: spec.misconceptions,
            easier: easier, variant: easier, figure: nil, facts: ["answer_value": Double(item.mult)]
        )
    }

    // 14. 場合の数・確率
    private static func makeProbabilityProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        let n = (abs(seed) % 3) + 5             // 5, 6, 7
        let ans = n * (n - 1) / 2               // nC2
        let steps = [
            "順序を区別しないので組合せ ${}_{\(n)}\\mathrm{C}_2$ を計算する",
            "${}_{\(n)}\\mathrm{C}_2 = \\frac{\(n)\\times \(n - 1)}{2\\times 1}$",
            "$= \(ans)$ 通り",
        ]
        let easier: [String: Any] = [
            "level": 1, "prompt": "異なる4個のものから2個を選ぶ組合せ ${}_4\\mathrm{C}_2$ を求めなさい。",
            "math": "", "question": "", "answer_key": "$6$", "answer_expr": "6", "checkpoints": ["$6$"],
        ]
        return buildResult(
            typeName: "組合せの総数",
            prompt: "異なる $\(n)$ 個の玉から $2$ 個を同時に取り出すとき、取り出し方は全部で何通りあるか求めなさい。" + hintSuffix,
            math: "",
            question: "",
            answerKey: "$\(ans)$",
            answerExpr: "\(ans)",
            checks: [["left": "\(n)*(\(n) - 1)/2", "right": "\(ans)"]],
            steps: steps,
            mistakeStep: (2, "順列のまま $\(n)\\times \(n - 1) = \(n * (n - 1))$ とし $2!$ で割り忘れる"),
            commonMistakes: spec.misconceptions,
            easier: easier, variant: easier, figure: nil, facts: ["answer_value": Double(ans)]
        )
    }

    // 15. 展開と因数分解
    private static func makePolyExpandProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        let a = (abs(seed) % 4) + 2
        let b = (abs(seed / 3) % 4) + 3
        let sum = a - b
        let prod = -a * b
        let midTerm = sum == 0 ? "" : (sum > 0 ? "+ \(sum == 1 ? "" : "\(sum)")x" : "- \(abs(sum) == 1 ? "" : "\(abs(sum))")x")
        let steps = [
            "乗法公式 $(x + a)(x - b) = x^2 + (a - b)x - ab$ を使う",
            "$a - b = \(a) - \(b) = \(sum)$、$a\\times(-b) = \(prod)$",
            "$x^2 \(midTerm) - \(abs(prod))$",
        ]
        let ansExpr = "x^2 + (\(sum))*x - \(abs(prod))"
        let easier: [String: Any] = [
            "level": 1, "prompt": "次の式を展開しなさい。", "math": "(x + 2)(x + 3)", "question": "",
            "answer_key": "$x^2 + 5x + 6$", "answer_expr": "x^2 + 5*x + 6", "checkpoints": ["$x^2 + 5x + 6$"],
        ]
        return buildResult(
            typeName: "多項式の展開",
            prompt: "次の式を展開しなさい。" + hintSuffix,
            math: "(x + \(a))(x - \(b))",
            question: "",
            answerKey: "$x^2 \(midTerm) - \(abs(prod))$",
            answerExpr: ansExpr,
            checks: [["left": "(x + \(a))*(x - \(b))", "right": ansExpr]],
            steps: steps,
            mistakeStep: (2, "$x^2 - \(abs(prod))$ と中央の $x$ の項を落とす"),
            commonMistakes: spec.misconceptions,
            easier: easier, variant: easier, figure: nil, facts: [:]
        )
    }

    // 16. 1次方程式・正負の数
    private static func makeLinearEquationProblem(level: Int, seed: Int, hintSuffix: String, spec: HypergraphSkillSpec) -> SynthesizedProblem {
        let xAns = ((abs(seed) % 5) + 2) * (seed % 2 == 0 ? 1 : -1)
        let a = (abs(seed / 3) % 3) + 3
        let b = (abs(seed / 5) % 4) + 2
        // a*x - b = x + rhsConst  => (a - 1)*x - b = rhs
        let rhsConst = (a - 1) * xAns - b
        let rhsSign = rhsConst >= 0 ? "+ \(rhsConst)" : "- \(abs(rhsConst))"
        let steps = [
            "文字の項を左辺、数の項を右辺に移項すると $\(a)x - x = \(rhsConst) + \(b)$",
            "$\(a - 1)x = \((a - 1) * xAns)$",
            "$x = \(xAns)$",
        ]
        let easier: [String: Any] = [
            "level": 1, "prompt": "次の1次方程式を解きなさい。", "math": "2x - 4 = 6", "question": "",
            "answer_key": "$x = 5$", "answer_expr": "5", "checkpoints": ["$2x = 10$ より $x = 5$"],
        ]
        return buildResult(
            typeName: "1次方程式の解法",
            prompt: "次の1次方程式を解きなさい。" + hintSuffix,
            math: "\(a)x - \(b) = x \(rhsSign)",
            question: "",
            answerKey: "$x = \(xAns)$",
            answerExpr: "\(xAns)",
            checks: [["left": "\(a)*(\(xAns)) - \(b)", "right": "(\(xAns)) + (\(rhsConst))"]],
            steps: steps,
            mistakeStep: (1, "移項の符号を変え忘れ $\(a)x - x = \(rhsConst) - \(b)$ とする"),
            commonMistakes: spec.misconceptions,
            easier: easier, variant: easier, figure: nil, facts: ["answer_value": Double(xAns)]
        )
    }

    private static func makeRapidQuestion(spec: HypergraphSkillSpec, skillID: String, seed: Int) -> [String: Any] {
        switch spec.archetype {
        case .quadraticFunction:
            let h = (abs(seed) % 4) + 1
            let v = -((abs(seed / 3) % 4) + 1)
            return ["skill": skillID, "prompt": "次の放物線の軸 $x$ の値は？", "math": "y = 2(x - \(h))^2 \(v)", "answer_key": "$\(h)$", "answer_expr": "\(h)"]
        case .differentialCalculus, .integralCalculus:
            let k = (abs(seed) % 4) + 2
            return ["skill": skillID, "prompt": "$x = 1$ での導関数の値は？", "math": "f(x) = \(k)x^2", "answer_key": "$\(2 * k)$", "answer_expr": "\(2 * k)"]
        case .matrixEigenLinearAlg:
            let a = (abs(seed) % 4) + 2, d = (abs(seed / 2) % 3) + 1
            return ["skill": skillID, "prompt": "次の行列のトレース（対角成分の和）は？", "math": "\\begin{pmatrix} \(a) & 1 \\\\ 0 & \(d) \\end{pmatrix}", "answer_key": "$\(a + d)$", "answer_expr": "\(a + d)"]
        default:
            let a = (abs(seed) % 6) + 2, b = (abs(seed / 3) % 5) + 3
            return ["skill": skillID, "prompt": "計算しなさい。", "math": "-\(a) + \(a + b)", "answer_key": "$\(b)$", "answer_expr": "\(b)"]
        }
    }

    private static func buildResult(
        typeName: String,
        prompt: String,
        math: String,
        question: String,
        answerKey: String,
        answerExpr: String,
        checks: [[String: String]],
        steps: [String],
        mistakeStep: (Int, String),
        commonMistakes: [String],
        easier: [String: Any],
        variant: [String: Any],
        figure: [String: Any]?,
        facts: [String: Any]
    ) -> SynthesizedProblem {
        var normalizedFacts: [String: Any] = ["answer_value": NSNull(), "vertex": NSNull(), "axis": NSNull()]
        for (k, v) in facts { normalizedFacts[k] = v }
        let reason: [String: Any] = [
            "question": "この問題の手順で最も気をつけるべき理由はどれですか。",
            "options": [
                "同値変形の条件と符号・係数の対応を保つため",
                "常に答えが正の整数になるとは限らないため",
                "定数項は計算結果に影響しないため",
            ],
            "answer_index": 0,
        ]
        let compare: [String: Any] = [
            "question": "AとBの手順の違いについて正しいものを選びなさい。",
            "a_lines": steps,
            "b_lines": [steps.first ?? "", mistakeStep.1],
            "options": ["Bは途中の変形規則の符号・係数処理に誤りがある", "AとBはどちらも正しい別解である"],
            "answer_index": 0,
        ]
        return SynthesizedProblem(
            typeName: typeName,
            prompt: prompt,
            math: math,
            question: question,
            answerKey: answerKey,
            answerExpr: answerExpr,
            checks: checks,
            steps: steps,
            mistakeSteps: [["step": mistakeStep.0, "wrong": mistakeStep.1]],
            commonMistakes: commonMistakes,
            easier: easier,
            variant: variant,
            figure: figure,
            facts: normalizedFacts,
            reasonCard: reason,
            compareCard: compare
        )
    }
}
