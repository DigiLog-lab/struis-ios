#if DEBUG
import Foundation
import GRDB

/// シミュレータ既定(バックエンド無し)で画面を回すための最小の問題集を台帳に入れる。
/// 本番経路の代替ではなく、DEBUG + simulator の既定フィクスチャ。空の台帳にだけ入れる。
nonisolated enum LedgerFixtures {
    /// `persona` は架空の学習者(`-persona-<名前>` から。Xcode のプレビューは直接渡す)。
    static func seedWorkbookIfEmpty(_ ledger: Ledger, persona: String? = persona(ProcessInfo.processInfo.arguments)) async {
        let empty = (try? await ledger.read { db in try WorkbookUnitRecord.fetchCount(db) == 0 }) ?? false
        // 単元の無い初回(オンボーディング → 単元づくり)を確かめる時は入れない。
        guard empty, !ProcessInfo.processInfo.arguments.contains("-workbook-empty") else { return }
        let arguments = ProcessInfo.processInfo.arguments
        let introduction = arguments.contains("-workbook-model-stage")
        // 例題の段から始める(要点の段を通らない)。例題そのものを確かめる UI テスト用。
        let example = arguments.contains("-workbook-example-stage")
        try? await ledger.commit { db in
            var machine = try WorkbookMachine(loading: db)
            var ids = ["unit-1", "sub-1", "sub-2", "sub-3"]
            machine.newID = { ids.isEmpty ? LedgerID.make() : ids.removeFirst() }
            machine.createUnit(
                title: "二次関数", outcome: "二次関数の基本問題が自力で解ける", source: "consult",
                subunits: [
                    WorkbookMachine.SubunitSpec(title: "頂点の座標が求められる", outcome: "平方完成で頂点を求める", n: 5, scoringUnit: "1問ごとに正誤"),
                    WorkbookMachine.SubunitSpec(title: "グラフの平行移動がわかる", outcome: "移動後の式を書ける", n: 5, scoringUnit: "1問ごとに正誤"),
                    WorkbookMachine.SubunitSpec(title: "最大値・最小値が求められる", outcome: "定義域つきで最大最小を求める", n: 6, scoringUnit: "1問ごとに正誤"),
                ],
                overview: .object(["unit_title": .string("二次関数"), "outcome": .string("二次関数の基本問題が自力で解ける")]),
                firstStage: example ? 2 : (introduction ? 1 : 3)
            )
            // 解く範囲の確かめ用: 科目の違う単元を足し、範囲は「おまかせ」から始める。
            if arguments.contains("-timeline-scope-demo") {
                TimelineScope.unitID = nil
                machine.createUnit(
                    title: "微分法", outcome: "いろいろな関数を微分できる", source: "consult",
                    subunits: [
                        WorkbookMachine.SubunitSpec(title: "導関数の計算", outcome: "積・商の微分ができる", n: 5, scoringUnit: "1問ごとに正誤"),
                        WorkbookMachine.SubunitSpec(title: "合成関数の微分", outcome: "合成関数を微分できる", n: 5, scoringUnit: "1問ごとに正誤"),
                        WorkbookMachine.SubunitSpec(title: "接線と法線", outcome: "接線の方程式を求められる", n: 5, scoringUnit: "1問ごとに正誤"),
                    ],
                    overview: .object(["unit_title": .string("微分法"), "outcome": .string("いろいろな関数を微分できる")]),
                    firstStage: 3
                )
                machine.createUnit(
                    title: "力学", outcome: "等加速度運動と運動方程式の基本問題が解ける", source: "consult",
                    subunits: [
                        WorkbookMachine.SubunitSpec(title: "等加速度直線運動", outcome: "速さと位置を求められる", n: 5, scoringUnit: "1問ごとに正誤"),
                        WorkbookMachine.SubunitSpec(title: "運動方程式", outcome: "運動方程式を立てて加速度を求められる", n: 5, scoringUnit: "1問ごとに正誤"),
                    ],
                    overview: .object(["unit_title": .string("力学"), "outcome": .string("等加速度運動と運動方程式の基本問題が解ける")]),
                    firstStage: 3
                )
            }
            // 表示崩れの洗い出し用: 長い単元名・名前の無い単元・同じ名前の単元・小単元の多い/少ない単元を並べる。
            // `-layout-stress-pin` を付けると、小単元の多い単元に固定した状態から始める(LearningTimelineView)。
            if arguments.contains("-layout-stress") {
                seedLayoutStress(&machine, few: arguments.contains("-layout-stress-few"))
            }
            if arguments.contains("-workbook-practice-ready") {
                try seedReadyPractice(&machine, subunitID: "sub-1")
            }
            if ProcessInfo.processInfo.arguments.contains("-texture-demo") {
                seedDemoCaptures(&machine)
            }
            var chatEvents: [LedgerEvent] = []
            if ProcessInfo.processInfo.arguments.contains("-workbook-long-chat") {
                chatEvents = try seedLongSubunitChat(&machine, subunitID: "sub-1")
            }
            if ProcessInfo.processInfo.arguments.contains("-screens-fixture") {
                chatEvents += try seedScreensFixture(&machine, subunitID: "sub-1")
            }
            var timelineEvents: [LedgerEvent] = []
            if arguments.contains("-timeline-warmup-demo") {
                timelineEvents = try seedWarmupDemo(db)
            }
            if arguments.contains("-self-grade-demo") {
                timelineEvents += try seedSelfGradeDemo(db)
            }
            if arguments.contains("-timeline-order-demo") {
                timelineEvents += try seedOrderDemo(db)
            }
            if arguments.contains("-timeline-shortcut-demo") {
                timelineEvents += try seedShortcutDemo(db)
            }
            if arguments.contains("-timeline-panel-demo") {
                timelineEvents += try seedPanelDemo(db, solveFirst: arguments.contains("-timeline-panel-solve"))
            }
            if let persona {
                timelineEvents += try seedPersona(persona, &machine, db)
            }
            return (machine.events + chatEvents + timelineEvents, ())
        }
        if arguments.contains("-timeline-warmup-demo"), let template = try? DrillTemplate.decode(json: warmupDemoTemplate), let json = try? template.canonicalJSON() {
            try? DrillTemplateStore(queue: ledger.queue).save(skillID: "demo.exp", outcome: .ready(json: json, numericallyChecked: true, problems: 100))
        }
    }

    // MARK: - 架空の学習者(`-persona-<名前>`)

    /// `ComfortProbeUITests` が「待ち」と「手数」を測るための架空の学習者。既定の単元(二次関数・`unit-1`)に足して入れる。
    /// - fresh: 既定の単元だけ。記録は無い(足すものは無い)。
    /// - returning: 3週間ぶり。単元3つ、定着したスキルの復習の期限が過ぎ、3週間前に解きかけた問題が残っている。
    /// - heavy: 2か月使い込んだ。単元12個(長い名前を含む)、スキル60個、解いた記録400問。
    /// 特定の人の使い方に寄せないよう、記録は決まった規則で作る(乱数を使わず、毎回同じ台帳になる)。
    static func persona(_ arguments: [String]) -> String? {
        arguments.first { $0.hasPrefix("-persona-") }.map { String($0.dropFirst("-persona-".count)) }
    }

    private static func seedPersona(_ name: String, _ machine: inout WorkbookMachine, _ db: Database) throws -> [LedgerEvent] {
        switch name {
        case "returning": return try seedReturning(&machine, db)
        case "heavy": return try seedHeavy(&machine, db)
        default: return []
        }
    }

    private static func personaUnit(_ machine: inout WorkbookMachine, _ title: String, _ subunits: [String]) -> String {
        machine.createUnit(
            title: title, outcome: "\(title)の基本問題が自力で解ける", source: "consult",
            subunits: subunits.map { WorkbookMachine.SubunitSpec(title: $0, outcome: "\($0)ができる", n: 5, scoringUnit: "1問ごとに正誤") },
            overview: .object(["unit_title": .string(title), "outcome": .string(title)]),
            firstStage: 3
        )
    }

    private static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// スキル 1 つ。`mastered` なら、`reviewDue` に復習の期限を置く(過去なら期限切れ)。
    private static func personaSkill(_ id: String, _ name: String, unit: String, mastered: Bool, lastDaysAgo: Double,
                                     reviewDue: Date?, now: Date) -> TimelineSkillRecord {
        let last = now.addingTimeInterval(-lastDaysAgo * 86_400)
        let dates: [String] = mastered ? (0..<3).map { day(last.addingTimeInterval(-Double($0) * 2 * 86_400)) }.reversed() : [day(last)]
        let at = LedgerClock.iso(last)
        return TimelineSkillRecord(
            id: id, name: name, kind: "procedure", unitId: unit, status: mastered ? "mastered" : "practicing",
            correctDates: dates, masteryThreshold: 3, attempts: mastered ? 5 : 3, lastCorrectAt: at,
            nextReviewAt: reviewDue.map(LedgerClock.iso), reviewCount: mastered ? 1 : 0, replacedBy: [],
            source: "initial", createdAt: LedgerClock.iso(last.addingTimeInterval(-14 * 86_400)), updatedAt: at
        )
    }

    /// 解いた記録を `from` から `to` まで等しい間隔で並べる。`wrongEvery` 問に 1 問を × にする。
    private static func seedHistory(_ timeline: inout TimelineMachine, prefix: String, skills: [TimelineSkillRecord],
                                    problems: Int, from start: Date, to end: Date, wrongEvery: Int) {
        let span = end.timeIntervalSince(start)
        for i in 0..<problems {
            let at = LedgerClock.iso(start.addingTimeInterval(span * Double(i) / Double(max(1, problems - 1))))
            let skill = skills[i % skills.count]
            let wrong = i % wrongEvery == wrongEvery - 1
            let cardID = "\(prefix)-c\(i)"
            timeline.put("fixture", TimelineCardRecord(
                id: cardID, batchId: nil, position: i, kind: "solve", level: 2, skills: [skill.id], typeName: skill.name,
                prompt: "\(skill.name)の問題(\(i + 1))", math: "x^2 - \(i % 9 + 2)x + \(i % 7)", question: "", answerKey: "\(i % 5 + 1)",
                answerExpr: "", checkpoints: [], commonMistakes: [], estimatedSeconds: 60, chain: nil, easierOf: nil, subunitId: nil,
                unitId: skill.unitId, payload: .emptyObject, origin: "batch", status: "answered", createdAt: at, updatedAt: at))
            timeline.put("fixture", TimelineAttemptRecord(
                id: "\(prefix)-a\(i)", cardId: cardID, capturePath: nil, verdict: wrong ? "wrong" : "correct",
                checkpointResults: .emptyArray, errors: .emptyArray, learnerAnswer: "\(i % 5 + (wrong ? 2 : 1))", cause: wrong ? "practice" : "unknown",
                seconds: Double(40 + i % 50), firstTry: true, assisted: false, skipReason: nil, keySuspect: false, countsForAccuracy: true,
                feedback: "", createdAt: at, gradedAt: at))
        }
    }

    private static let quadSkills = [
        ("quad.expand", "展開"), ("quad.vertex_form", "平方完成"), ("quad.axis_vs_range", "軸と範囲の位置"),
        ("quad.case_split", "場合分け"), ("quad.min_moving_range", "動く範囲の最小値"),
    ]

    private static func seedReturning(_ machine: inout WorkbookMachine, _ db: Database) throws -> [LedgerEvent] {
        TimelineScope.unitID = nil
        let now = Date()
        let diff = personaUnit(&machine, "微分法", ["導関数の計算", "合成関数の微分", "接線と法線"])
        let prob = personaUnit(&machine, "確率", ["場合の数", "条件付き確率"])
        var timeline = try TimelineMachine(loading: db)
        var skills: [TimelineSkillRecord] = []
        for (index, (id, name)) in quadSkills.enumerated() {
            // 前の 3 つは定着していて、復習の期限が 1〜2 週間前に過ぎている。
            let mastered = index < 3
            skills.append(personaSkill(id, name, unit: "unit-1", mastered: mastered, lastDaysAgo: 21 + Double(index),
                                       reviewDue: mastered ? now.addingTimeInterval(-Double(7 + index * 3) * 86_400) : nil, now: now))
        }
        for (index, name) in ["積の微分", "商の微分", "合成関数の微分", "接線の方程式"].enumerated() {
            skills.append(personaSkill("persona.diff.\(index)", name, unit: diff, mastered: index < 2, lastDaysAgo: 22,
                                       reviewDue: index < 2 ? now.addingTimeInterval(-10 * 86_400) : nil, now: now))
        }
        for (index, name) in ["順列", "組合せ", "条件付き確率"].enumerated() {
            skills.append(personaSkill("persona.prob.\(index)", name, unit: prob, mastered: false, lastDaysAgo: 23, reviewDue: nil, now: now))
        }
        for skill in skills { timeline.put("fixture", skill) }
        // 5週間前から3週間前まで、30問(3問に1問 ×)。
        seedHistory(&timeline, prefix: "persona-ret", skills: skills, problems: 30,
                    from: now.addingTimeInterval(-35 * 86_400), to: now.addingTimeInterval(-21 * 86_400), wrongEvery: 3)
        // 3週間前に出して、解かずにやめた問題。
        let left = LedgerClock.iso(now.addingTimeInterval(-21 * 86_400 + 600))
        timeline.put("fixture", TimelineCardRecord(
            id: "persona-ret-left", batchId: nil, position: 30, kind: "solve", level: 2, skills: ["quad.case_split"], typeName: "場合分け",
            prompt: "次の2次関数の最小値を求めなさい。", math: "y = x^2 - 2ax + 3 \\quad (0 \\le x \\le 2)", question: "", answerKey: "",
            answerExpr: "", checkpoints: [], commonMistakes: [], estimatedSeconds: 120, chain: nil, easierOf: nil, subunitId: nil,
            unitId: "unit-1", payload: .emptyObject, origin: "batch", status: "shown", createdAt: left, updatedAt: left))
        return timeline.events
    }

    private static func seedHeavy(_ machine: inout WorkbookMachine, _ db: Database) throws -> [LedgerEvent] {
        TimelineScope.unitID = nil
        let now = Date()
        let titles = ["微分法", "積分法", "数列", "ベクトル", "確率", "三角関数", "指数・対数関数", "複素数平面", "力学", "化学平衡",
                      "三角関数の直交性とフーリエ級数の収束、ギブズ現象と各点収束・一様収束の違いまで"]
        var units = ["unit-1"]
        for title in titles {
            units.append(personaUnit(&machine, title, (1...4).map { "\(title)の小単元\($0)" }))
        }
        var timeline = try TimelineMachine(loading: db)
        var skills: [TimelineSkillRecord] = []
        for (u, unit) in units.enumerated() {
            for k in 0..<5 {
                let id = u == 0 ? quadSkills[k].0 : "persona.heavy.\(u).\(k)"
                let name = u == 0 ? quadSkills[k].1 : "\(titles[u - 1].prefix(8))の技\(k + 1)"
                // 半分ほどが定着。復習の期限は、過ぎたもの・今日・先のものが混ざる。
                let mastered = (u + k) % 2 == 0
                let due = mastered ? now.addingTimeInterval(Double((u * 5 + k) % 15 - 5) * 86_400) : nil
                skills.append(personaSkill(id, name, unit: unit, mastered: mastered, lastDaysAgo: Double((u + k) % 10 + 1), reviewDue: due, now: now))
            }
        }
        for skill in skills { timeline.put("fixture", skill) }
        // 2か月前から昨日まで、400問(5問に1問 ×)。
        seedHistory(&timeline, prefix: "persona-heavy", skills: skills, problems: 400,
                    from: now.addingTimeInterval(-60 * 86_400), to: now.addingTimeInterval(-86_400), wrongEvery: 5)
        return timeline.events
    }

    /// `few` は単元を少なく(同じ名前の2つと長い名前の1つだけ)して、一覧の高さと同じ名前の見分けを確かめる。
    private static func seedLayoutStress(_ machine: inout WorkbookMachine, few: Bool) {
        TimelineScope.unitID = nil
        func unit(_ title: String, _ subunits: [String]) -> String {
            return machine.createUnit(
                title: title, outcome: title.isEmpty ? "" : "\(title)の基本問題が自力で解ける", source: "consult",
                subunits: subunits.map { WorkbookMachine.SubunitSpec(title: $0, outcome: "\($0)ができる", n: 5, scoringUnit: "1問ごとに正誤") },
                overview: .object(["unit_title": .string(title), "outcome": .string(title)]),
                firstStage: 3
            )
        }
        let fourier = (1...5).map { "フーリエ級数の性質 \($0)" }
        _ = unit("フーリエ解析", fourier)
        _ = unit("フーリエ解析", fourier)
        _ = unit("三角関数の直交性とフーリエ級数の収束、ギブズ現象と各点収束・一様収束の違いまで",
                        (1...13).map { "直交性を使って係数を求める練習・その\($0)" })
        if few { return }
        _ = unit("", (1...13).map { "小単元\($0)" })
        _ = unit("線形代数", ["行列の積"])
        _ = unit("Electromagnetic induction and Faraday's law in rotating frames", ["Lenz", "Faraday", "Eddy"])
        for title in ["確率", "数列", "ベクトル", "複素数平面", "積分法", "化学平衡"] {
            _ = unit(title, (1...4).map { "\(title)の小単元\($0)" })
        }
    }

    /// 戻った時の計算練習(#155)の確かめ用: 40 分前に、指数法則で 3 回 × のあと平方完成の問題を解いている途中だった。
    /// 起動すると、指数法則の型から作った問題が先に出る。
    private static func seedWarmupDemo(_ db: Database) throws -> [LedgerEvent] {
        var timeline = try TimelineMachine(loading: db)
        let at: String = LedgerClock.iso(Date().addingTimeInterval(-40 * 60))
        timeline.put("fixture", TimelineSkillRecord(id: "demo.exp", name: "指数法則", kind: "procedure", unitId: nil, status: "practicing", correctDates: [],
                                                    masteryThreshold: 3, attempts: 3, lastCorrectAt: nil, nextReviewAt: nil, reviewCount: 0, replacedBy: [],
                                                    source: "initial", createdAt: at, updatedAt: at))
        func card(_ id: String, prompt: String, math: String, answer: String, skills: [String], status: String, position: Int) -> TimelineCardRecord {
            TimelineCardRecord(id: id, batchId: nil, position: position, kind: "solve", level: 2, skills: skills, typeName: "計算", prompt: prompt, math: math,
                               question: "", answerKey: answer, answerExpr: "", checkpoints: [], commonMistakes: [], estimatedSeconds: 60, chain: nil,
                               easierOf: nil, subunitId: nil, unitId: nil, payload: .emptyObject, origin: "batch", status: status, createdAt: at, updatedAt: at)
        }
        for i in 0..<3 {
            timeline.put("fixture", card("demo-w\(i)", prompt: "次の計算をしなさい。", math: "2^{\(i + 3)} \\times 2^{-5}", answer: "", skills: ["demo.exp"], status: "answered", position: i))
            timeline.put("fixture", TimelineAttemptRecord(
                id: "demo-a\(i)", cardId: "demo-w\(i)", capturePath: nil, verdict: "wrong", checkpointResults: .emptyArray, errors: .emptyArray, learnerAnswer: "",
                cause: "unknown", seconds: 40, firstTry: true, assisted: false, skipReason: nil, keySuspect: false, countsForAccuracy: true,
                feedback: "", createdAt: at, gradedAt: at))
        }
        timeline.put("fixture", card("demo-c1", prompt: "次の2次関数の頂点を求めなさい。", math: "y = x^2 - 6x + 5", answer: "(3, -4)", skills: [], status: "shown", position: 3))
        return timeline.events
    }

    /// 自分で丸付け(iPhone)の見た目の確かめ用: 解いている途中の微分の問題と、その前に解いた 1 問、次の 1 問。
    private static func seedSelfGradeDemo(_ db: Database) throws -> [LedgerEvent] {
        var timeline = try TimelineMachine(loading: db)
        let at: String = LedgerClock.now()
        func card(_ id: String, math: String, answer: String, status: String, position: Int) -> TimelineCardRecord {
            TimelineCardRecord(id: id, batchId: nil, position: position, kind: "solve", level: 2, skills: [], typeName: "計算", prompt: "次の関数を微分しなさい。",
                               math: math, question: "", answerKey: answer, answerExpr: "", checkpoints: [], commonMistakes: [], estimatedSeconds: 60, chain: nil,
                               easierOf: nil, subunitId: nil, unitId: nil, payload: .emptyObject, origin: "batch", status: status, createdAt: at, updatedAt: at)
        }
        timeline.put("fixture", card("sg-earlier", math: "y = (x^2 + 1)^4", answer: "$y' = 8x(x^2 + 1)^3$", status: "answered", position: -1))
        timeline.put("fixture", card("sg-done", math: "g(x) = \\sqrt{3x - 2}", answer: "$g'(x) = \\dfrac{3}{2\\sqrt{3x - 2}}$", status: "answered", position: 0))
        timeline.put("fixture", card("sg-now", math: "f(x) = (2x + 1)^3", answer: "$f'(x) = 6(2x + 1)^2$", status: "shown", position: 1))
        timeline.put("fixture", card("sg-next", math: "h(x) = \\sin(x^2)", answer: "$h'(x) = 2x\\cos(x^2)$", status: "unused", position: 2))
        return timeline.events
    }

    /// 並び替えのカードと、読めなかった時のお知らせの確かめ用: 2〜3行の手順と分数の入った手順を並べるカードと、次の 1 問。
    private static func seedOrderDemo(_ db: Database) throws -> [LedgerEvent] {
        var timeline = try TimelineMachine(loading: db)
        let at: String = LedgerClock.now()
        let steps: [LedgerJSON] = [
            .string("各電荷の電場の大きさ $E = k\\dfrac{|q|}{r^2}$ を、電荷ごとに求めます。"),
            .string("正の電荷からは遠ざかる向き、負の電荷へは近づく向きとして、各電場の $x$ 成分の符号を決めます。"),
            .string("2つの $x$ 成分を足し合わせます。"),
        ]
        let order = TimelineCardRecord(
            id: "od-now", batchId: nil, position: 0, kind: "order", level: 2, skills: [], typeName: "手順の並び替え",
            prompt: "$x$ 軸上の2つの点電荷が1点につくる電場の $x$ 成分を求める手順を、解く順に並べなさい。", math: "", question: "",
            answerKey: "", answerExpr: "", checkpoints: [], commonMistakes: [], estimatedSeconds: 60, chain: nil, easierOf: nil,
            subunitId: nil, unitId: nil, payload: .object(["steps": .array(steps), "shuffled": .array([.number(1), .number(0), .number(2)]),
                                                           "answer": .array([.number(0), .number(1), .number(2)])]),
            origin: "batch", status: "shown", createdAt: at, updatedAt: at)
        timeline.put("fixture", order)
        timeline.put("fixture", TimelineCardRecord(
            id: "od-next", batchId: nil, position: 1, kind: "solve", level: 2, skills: [], typeName: "計算",
            prompt: "$x$ 軸上の $x = 0$ に $+1\\,\\mathrm{nC}$、$x = 2\\,\\mathrm{m}$ に $-1\\,\\mathrm{nC}$ の点電荷があります。$x = 1\\,\\mathrm{m}$ の電場の $x$ 成分を求めなさい。",
            math: "", question: "", answerKey: "", answerExpr: "", checkpoints: [], commonMistakes: [], estimatedSeconds: 60, chain: nil,
            easierOf: nil, subunitId: nil, unitId: nil, payload: .emptyObject, origin: "batch", status: "unused", createdAt: at, updatedAt: at))
        return timeline.events
    }

    /// 解き方のステップ(ページ単位の撮影、2026-12-14)の確かめ用: 仕様の試作の ⑶(偶関数・奇関数で短く解ける定積分)。
    /// 出したままのカードにして、`TimelineStore` が起動の後に解き方のステップを開く(`-timeline-shortcut-demo`)。
    private static func seedShortcutDemo(_ db: Database) throws -> [LedgerEvent] {
        var timeline = try TimelineMachine(loading: db)
        let at: String = LedgerClock.now()
        func window(_ x: [Double], _ y: [Double]) -> LedgerJSON { .object(["x": .array(x.map(LedgerJSON.number)), "y": .array(y.map(LedgerJSON.number))]) }
        func plot(curves: [String], band: (Double, Double)? = nil, areas: [(String, Double, Double, String, Bool)] = [], ticks: [Double] = [-2, 0, 2]) -> LedgerJSON {
            .object([
                "curves": .array(curves.map { .object(["expr": .string($0)]) }),
                "window": window([-2.6, 2.6], [-14, 14]),
                "band": band.map { .object(["from": .number($0.0), "to": .number($0.1)]) } ?? .null,
                "areas": .array(areas.map { .object(["expr": .string($0.0), "from": .number($0.1), "to": .number($0.2), "label": .string($0.3), "faint": .bool($0.4)]) }),
                "ticks": .array(ticks.map(LedgerJSON.number)),
            ])
        }
        func step(_ text: String, _ focus: [String], _ plot: LedgerJSON) -> LedgerJSON {
            .object(["text": .string(text), "focus": .array(focus.map(LedgerJSON.string)), "plot": plot])
        }
        let shortcut: LedgerJSON = .object([
            "steps": .array([
                step("範囲が左右対称です", ["-2", "2"], plot(curves: [], band: (-2, 2))),
                step("この2つは奇関数です", ["x^3", "-5x"], plot(curves: ["x^3-5*x"])),
                step("奇関数の分は0になります", ["x^3", "-5x"], plot(curves: ["x^3-5*x"], areas: [("x^3-5*x", -2, 0, "＋", false), ("x^3-5*x", 0, 2, "−", false)])),
                step("残るのは偶関数だけです", ["3x^2"], plot(curves: ["3*x^2"], areas: [("3*x^2", -2, 0, "8", false), ("3*x^2", 0, 2, "8", false)])),
                step("片側を2倍して終わりです", ["3x^2"], plot(curves: ["3*x^2"], areas: [("3*x^2", -2, 0, "8", true), ("3*x^2", 0, 2, "8 ×2", false)])),
            ]),
            "result_math": .string("= 2\\int_0^2 3x^2\\,dx = 2\\times 8 = 16"),
            "practice": .object(["prompt": .string("次の定積分を求めなさい。"), "math": .string("\\int_{-1}^{1} (x^5 + 2x^2 - x)\\,dx"),
                                 "answer_key": .string("4/3"), "answer_expr": .string("4/3")]),
        ])
        timeline.put("fixture", TimelineCardRecord(
            id: "shortcut-demo", batchId: nil, position: 0, kind: "solve", level: 3, skills: [], typeName: "定積分",
            prompt: "次の定積分を求めなさい。", math: "\\int_{-2}^{2} (x^3 + 3x^2 - 5x)\\,dx", question: "", answerKey: "16", answerExpr: "16",
            checkpoints: [], commonMistakes: [], estimatedSeconds: 90, chain: nil, easierOf: nil, subunitId: nil, unitId: nil,
            payload: .object(["shortcut": shortcut]), origin: "batch", status: "shown", createdAt: at, updatedAt: at))
        return timeline.events
    }

    /// iPad の問題のパネル(#176)の確かめ用: 条件を改行して並べた「理由を選ぶ」のカードと、書いて解く計算のカード。
    /// `-timeline-panel-solve` を足すと、計算のカードを先に出す(畳んで書く所を確かめる)。
    private static func seedPanelDemo(_ db: Database, solveFirst: Bool) throws -> [LedgerEvent] {
        var timeline = try TimelineMachine(loading: db)
        let at: String = LedgerClock.now()
        let problem: String = "点 $A$ に $q_A = +2.0 \\times 10^{-9}\\,\\mathrm{C}$、\n点 $B$ に $q_B = -3.0 \\times 10^{-9}\\,\\mathrm{C}$ があります。\n2 点の電荷の間にはたらく力について、次の問いに答えなさい。"
        let options: [LedgerJSON] = ["どちらも正の電荷で、同じ向きに力が働くから", "異符号の電荷は引き合うから", "正の電荷の方が大きさが大きいから", "距離が近いと電荷は反発するから"].map(LedgerJSON.string)
        timeline.put("fixture", TimelineCardRecord(
            id: "pn-reason", batchId: nil, position: solveFirst ? 1 : 0, kind: "reason", level: 2, skills: [], typeName: "理由を選ぶ",
            prompt: "この 2 つの電荷の間にはたらく力が引力になるのはなぜですか。", math: "", question: "", answerKey: "", answerExpr: "",
            checkpoints: [], commonMistakes: [], estimatedSeconds: 40, chain: nil, easierOf: nil, subunitId: nil, unitId: nil,
            payload: .object(["problem": .string(problem), "question": .string("この 2 つの電荷の間にはたらく力が引力になるのはなぜですか。"),
                              "options": .array(options), "answer_index": .number(1)]),
            origin: "batch", status: solveFirst ? "unused" : "shown", createdAt: at, updatedAt: at))
        timeline.put("fixture", TimelineCardRecord(
            id: "pn-solve", batchId: nil, position: solveFirst ? 0 : 1, kind: "solve", level: 2, skills: [], typeName: "計算",
            prompt: "$x$ 軸上の原点 $O$ に $q_1 = +2.0 \\times 10^{-9}\\,\\mathrm{C}$、\n$x = 3\\,\\mathrm{m}$ の点 $P$ に $q_2 = +4.0 \\times 10^{-9}\\,\\mathrm{C}$ の点電荷を置きます。\n$x = 1\\,\\mathrm{m}$ の点の電場の $x$ 成分を求めなさい。",
            math: "", question: "", answerKey: "", answerExpr: "", checkpoints: [], commonMistakes: [], estimatedSeconds: 90, chain: nil,
            easierOf: nil, subunitId: nil, unitId: nil, payload: .emptyObject, origin: "batch", status: solveFirst ? "shown" : "unused",
            createdAt: at, updatedAt: at))
        return timeline.events
    }

    private static let warmupDemoTemplate: String = #"""
    {"format": 1, "skill_id": "demo.exp", "title": "指数法則", "subject": "math",
     "variables": [{"name": "a", "kind": "choice", "options": [2, 3, 5]},
                   {"name": "m", "kind": "integer", "min": -4, "max": 6, "exclude": [0, 1]},
                   {"name": "n", "kind": "integer", "min": -4, "max": 6, "exclude": [0, 1]},
                   {"name": "k", "kind": "integer", "min": -3, "max": 5, "exclude": [0, 1]}],
     "lets": [{"name": "ans", "expr": "a^(m + n - k)"}],
     "constraints": ["m + n - k >= -3", "m + n - k <= 4"],
     "prompt": "次の計算をしなさい。",
     "math": "{a}^{{m}} \\times {a}^{{n}} \\div {a}^{{k}}",
     "answer": "${ans}$",
     "checks": [{"kind": "value", "tex": "{a}^{{m}} \\times {a}^{{n}} \\div {a}^{{k}}", "equals": "ans"}]}
    """#

    /// 分割採点の UI テストの準備: 類題に合格し、演習の一枚(5 問)を開いた状態にする。
    /// 画面で行う操作と同じ規則(WorkbookMachine)を通し、射影を直接書き換えない。
    static func seedReadyPractice(_ machine: inout WorkbookMachine, subunitID: String) throws {
        let firstSpec = try machine.nextSetSpec(subunitID: subunitID)
        let firstSet = machine.insertGeneratingSet(subunitID: subunitID, spec: firstSpec)
        let firstIDs = machine.addProblems(subunitID: subunitID,
            problems: [.init(prompt: "類題: y = x^2 - 2x の頂点の座標を求めよ")], source: "generated")
        machine.fillSet(setID: firstSet, problemIDs: firstIDs)
        let captureID = LedgerID.make()
        _ = try machine.createCapture(id: captureID, imagePath: "ci-setup.jpg", contentType: "image/jpeg",
            sha256: "0", byteCount: 1, subunitID: nil, setID: firstSet)
        let context = machine.gradingContext(capture: machine.captures[captureID]!)
        _ = try machine.applyGradingResult(captureID: captureID,
            graded: .init(readable: true, items: firstIDs.map {
                .init(label: "問1", promptText: "", matchedProblemId: $0, verdict: "correct", errorTag: "", note: "")
            }, candidates: [], newSubunit: nil, note: ""), context: context)
        let spec = try machine.nextSetSpec(subunitID: subunitID)
        let setID = machine.insertGeneratingSet(subunitID: subunitID, spec: spec)
        let ids = machine.addProblems(subunitID: subunitID,
            problems: (0..<spec.count).map { .init(prompt: "演習 \($0 + 1): 頂点の座標を求めよ") }, source: "generated")
        machine.fillSet(setID: setID, problemIDs: ids)
    }

    /// 固まらないことの確認用(E2E H2): 小単元 1 の会話に、数式入りの返事と全体像カードを含む 40 往復を入れる。
    /// その段の起動は済んだものとして記録する(新しいターンを起こさない)。
    private static func seedLongSubunitChat(_ machine: inout WorkbookMachine, subunitID: String) throws -> [LedgerEvent] {
        let (threadID, threadEvents) = try machine.ensureThread(subunitID: subunitID)
        var events = threadEvents
        let base = Date().addingTimeInterval(-7_200)
        var kickoffMessageID: String?
        for index in 0..<40 {
            let userID = LedgerID.make()
            let assistantID = LedgerID.make()
            let userText = index == 0 ? "[Struis からの起動メッセージ] 段階 1「要点」" : "質問 \(index): なぜ $(x - \(index))^2$ を展開すると $x^2 - \(2 * index)x + \(index * index)$ になるの？"
            let reply = index % 3 == 0
                ? "展開の確認です。\n\n$$ (x - \(index))^2 = x^2 - \(2 * index)x + \(index * index) $$\n\n- 1 行目: 2 乗を分ける\n- 2 行目: 係数をまとめる\n\n次の行を書いてみよう。"
                : "いい質問です。\(index) 回目の確認として、符号と係数を 1 つずつ見ていきましょう。まず $x$ の係数から。"
            let at = LedgerClock.iso(base.addingTimeInterval(Double(index) * 90))
            let later = LedgerClock.iso(base.addingTimeInterval(Double(index) * 90 + 30))
            events.append(.upsert("message.created", MessageRecord(
                id: userID, threadId: threadID, role: "user", status: "completed", plainText: userText,
                blocks: .array([.object(["kind": .string("text"), "payload": .object(["text": .string(userText)])])]),
                metadata: .object(index == 0 ? ["hidden": .bool(true)] : [:]), createdAt: at, completedAt: at
            )))
            var metadata: [String: LedgerJSON] = [:]
            if index == 20 { metadata["workbook_proposal_id"] = .string("fixture-proposal") }
            events.append(.upsert("message.created", MessageRecord(
                id: assistantID, threadId: threadID, role: "assistant", status: "completed", plainText: reply,
                blocks: .array([.object(["kind": .string("text"), "payload": .object(["text": .string(reply)])])]),
                metadata: .object(metadata), createdAt: later, completedAt: later
            )))
            if index == 0 { kickoffMessageID = userID }
        }
        if let kickoffMessageID { _ = machine.recordKickoff(subunitID: subunitID, key: "1:0", messageID: kickoffMessageID) }
        machine.put("proposal.created", WorkbookProposalRecord(
            id: "fixture-proposal", threadId: threadID, messageId: nil, status: "started", request: "二次関数",
            overview: .object([
                "unit_title": .string("二次関数"), "outcome": .string("二次関数の基本問題が自力で解ける"),
                "subunits": .array((1...6).map { .object(["title": .string("小単元 \($0)"), "outcome": .string("到達目標 \($0)"), "n": .number(10)]) }),
            ]),
            unitId: "unit-1", error: nil, createdAt: LedgerClock.now(), updatedAt: LedgerClock.now()
        ))
        return events
    }

    /// 画面の不整合の確認用(レーン D、2026-10-03)。実 Codex を使わずに、次の状態を台帳に作る。
    /// - 小単元 1 の会話: 長い表示用の数式(D5)、数式で始まる箇条書き(D6)、止まった返事と次の返事(D8・D15)
    /// - 自由質問の会話: 一覧のプレビューに LaTeX(D7)
    /// - 整理中の答案: 2 問の紙、同じ書き出しの候補、問題がまだ無い「判別式」の小単元(D12)
    private static func seedScreensFixture(_ machine: inout WorkbookMachine, subunitID: String) throws -> [LedgerEvent] {
        let (threadID, threadEvents) = try machine.ensureThread(subunitID: subunitID)
        var events = threadEvents
        let base = Date().addingTimeInterval(-3_600)
        var kickoffMessageID: String?
        let lines: [(role: String, status: String, text: String, retryable: Bool)] = [
            ("user", "completed", "[Struis からの起動メッセージ] 段階 1「要点」", false),
            ("assistant", "completed", "括弧の前の数は、括弧の中の各項に掛けます。\n\n係数が付いていても同じです。\n$$-2(3x-4)+5x=(-2)\\times 3x+(-2)\\times(-4)+5x=-6x+8+5x=-x+8$$\n\n判別式 $D=b^2-4ac$ の符号で、解の個数が決まります。\n- $D>0$: 異なる実数の解が2つ\n- $D=0$: 実数の解が1つ（重解）\n- $D<0$: 実数の解はない\n\n読み終えたら下の「先に進む」で例題へ進もう。", false),
            ("user", "completed", "x^2-6x+5 を平方完成して", false),
            ("assistant", "completed", "$x^2-6x+5=(x-3)^2-4$ です。頂点は $(3,-4)$ になります。", false),
            ("user", "completed", "判別式ってなんで b^2-4ac なの？", false),
            ("assistant", "failed", "停止しました。", true),
            ("user", "completed", "やっぱり、解の公式から説明して", false),
            ("assistant", "completed", "解の公式 $x=\\dfrac{-b\\pm\\sqrt{b^2-4ac}}{2a}$ の、根号の中が判別式です。根号の中が負だと実数の解はありません。", false),
        ]
        for (index, line) in lines.enumerated() {
            let id = LedgerID.make()
            let at = LedgerClock.iso(base.addingTimeInterval(Double(index) * 60))
            var metadata: [String: LedgerJSON] = [:]
            if index == 0 { metadata["hidden"] = .bool(true); kickoffMessageID = id }
            if line.retryable { metadata["retryable"] = .bool(true) }
            events.append(.upsert("message.created", MessageRecord(
                id: id, threadId: threadID, role: line.role, status: line.status, plainText: line.text,
                blocks: .array([.object(["kind": .string("text"), "payload": .object(["text": .string(line.text)])])]),
                metadata: .object(metadata), createdAt: at, completedAt: line.status == "completed" ? at : nil
            )))
        }
        if let kickoffMessageID { _ = machine.recordKickoff(subunitID: subunitID, key: "1:0", messageID: kickoffMessageID) }

        // D7: 自由質問の会話の一覧のプレビューに LaTeX。
        var (question, created) = ChatRepository.createThread(title: "新しい会話", preview: "\\(D>0\\) のときは解が 2 つです。")
        question.lastMessageAt = LedgerClock.iso(base.addingTimeInterval(600))
        events.append(created)
        events.append(.upsert("thread.touched", question))

        // D12: 問題がまだ無い「判別式」の小単元と、括弧の問題が並ぶ小単元、2 問の紙の整理中の答案。
        let unitID = machine.createUnit(
            title: "判別式と二次不等式", outcome: "判別式で解の個数を判断できる", source: "consult",
            subunits: [
                WorkbookMachine.SubunitSpec(title: "判別式を計算できる", outcome: "係数から判別式の値を計算する", n: 5, scoringUnit: "1問ごとに正誤"),
                WorkbookMachine.SubunitSpec(title: "判別式で解の個数がわかる", outcome: "判別式の符号から解の個数を答える", n: 5, scoringUnit: "1問ごとに正誤"),
            ],
            overview: .object(["unit_title": .string("判別式と二次不等式")]), firstStage: 4
        )
        _ = unitID
        let bracketIDs = machine.addProblems(
            subunitID: "sub-2",
            problems: ["$-2(3x-4)+5x$", "$3(x+2)-(x-5)$", "$-(2x-1)+4(x+3)$"].map {
                WorkbookMachine.ProblemSpec(prompt: "次の式の括弧を外し、同類項をまとめなさい。\($0)")
            },
            source: "fixture"
        )
        let at = LedgerClock.iso(Date().addingTimeInterval(-30))
        machine.put("capture.triaged", WorkbookCaptureRecord(
            id: "screens-triage", status: "triage", imagePath: "", contentType: "image/jpeg", sha256: "", byteCount: 0,
            context: .emptyObject, subunitId: nil, setId: nil,
            verdicts: .array([
                .object(["label": .string("(1)"), "prompt_text": .string("2x^2+3x-1=0 の判別式を求めよ。"), "verdict": .string("correct"), "error_tag": .string(""), "note": .string("")]),
                .object(["label": .string("(2)"), "prompt_text": .string("x^2-4x+4=0 の判別式を求めよ。"), "verdict": .string("wrong"), "error_tag": .string("符号"), "note": .string("")]),
            ]),
            summary: .object(["outcome": .string("unmatched")]),
            candidates: .array(bracketIDs.map { id in
                .object([
                    "problem_id": .string(id), "subunit_id": .string("sub-2"), "subunit_title": .string("グラフの平行移動がわかる"),
                    "prompt": .string(machine.problems[id]?.prompt ?? ""), "reason": .string(""),
                ])
            }),
            error: nil, createdAt: at, updatedAt: at, gradedAt: at
        ))
        return events
    }

    /// 質感の検証用。「最近」に判定済み 2 枚と判定中 1 枚を置く(台帳の行の見え方を撮るため)。
    private static func seedDemoCaptures(_ machine: inout WorkbookMachine) {
        let papers: [(String, String, [Bool]?, TimeInterval)] = [
            ("demo-cap-1", "sub-1", [true, true, false, true, true], -1_200),
            ("demo-cap-2", "sub-2", [true, false, false, true, false], -5_700),
            ("demo-cap-3", "sub-2", nil, -20),
        ]
        for (id, subunitID, marks, offset) in papers {
            let at = LedgerClock.iso(Date().addingTimeInterval(offset))
            if let marks {
                // マスの見え方(正解・誤答・未着手)を撮るため、問題と試行も入れる。
                let problemIDs = machine.addProblems(
                    subunitID: subunitID,
                    problems: marks.indices.map { WorkbookMachine.ProblemSpec(prompt: "例題 \($0 + 1)") }, source: "fixture"
                )
                _ = machine.recordAttempts(
                    captureID: id, subunitID: subunitID, setID: nil,
                    verdicts: zip(problemIDs, marks).map { WorkbookMachine.Verdict(problemID: $0, verdict: $1 ? "correct" : "wrong", errorTag: "", note: "") },
                    capturedAt: at
                )
            }
            let verdicts: [LedgerJSON] = (marks ?? []).enumerated().map { index, ok in
                .object(["label": .string("\(index + 1)"), "verdict": .string(ok ? "correct" : "wrong")])
            }
            let correct = (marks ?? []).filter { $0 }.count
            let summary: LedgerJSON = marks == nil ? .emptyObject : .object(["result": .object([
                "correct": .number(Double(correct)), "total": .number(5), "score": .number(Double(correct) / 5), "passed": .bool(correct >= 4),
            ])])
            machine.put(marks == nil ? "capture.created" : "capture.graded", WorkbookCaptureRecord(
                id: id, status: marks == nil ? "identifying" : "graded", imagePath: "", contentType: "image/jpeg", sha256: "", byteCount: 0,
                context: .emptyObject, subunitId: subunitID, setId: nil, verdicts: .array(verdicts), summary: summary,
                candidates: .array([]), error: nil, createdAt: at, updatedAt: at, gradedAt: marks == nil ? nil : at
            ))
        }
    }

    /// 旧 in-memory フィクスチャと同じ「前回の続き」の会話 1 本 (UI テストの前提)。
    static let chatThreadID = "10000000-0000-0000-0000-000000000001"

    static func seedChatIfEmpty(_ ledger: Ledger) async {
        let empty = (try? await ledger.read { db in try ThreadRecord.fetchCount(db) == 0 }) ?? false
        guard empty else { return }
        let base = Date().addingTimeInterval(-600)
        let lines: [(String, String, String)] = [
            ("20000000-0000-0000-0000-000000000101", "assistant", "二次関数の途中式ですね。前回は、答えだけでなく途中式を自分の言葉で確認するところまで進めました。"),
            ("20000000-0000-0000-0000-000000000102", "user", "ここからもう一回確認したいです。"),
            ("20000000-0000-0000-0000-000000000103", "assistant", "了解です。まず式を一行ずつ見ます。どの行で符号が変わったかを声に出して説明してみてください。"),
            ("20000000-0000-0000-0000-000000000104", "user", "写真で送ります。"),
        ]
        try? await ledger.commit { db in
            var events: [LedgerEvent] = []
            let (thread, created) = ChatRepository.createThread(id: chatThreadID, title: "二次関数の途中式")
            events.append(created)
            for (index, line) in lines.enumerated() {
                let at = LedgerClock.iso(base.addingTimeInterval(Double(index) * 60))
                let row = MessageRecord(
                    id: line.0, threadId: chatThreadID, role: line.1, status: "completed", plainText: line.2,
                    blocks: .array([.object(["kind": .string("text"), "payload": .object(["text": .string(line.2)])])]),
                    metadata: .object([:]), createdAt: at, completedAt: at
                )
                events.append(.upsert("message.created", row))
            }
            var touched = thread
            touched.latestPreview = lines.last?.2
            touched.lastMessageAt = LedgerClock.iso(base.addingTimeInterval(Double(lines.count) * 60))
            events.append(.upsert("thread.touched", touched))
            return (events, ())
        }
    }
}
#endif
