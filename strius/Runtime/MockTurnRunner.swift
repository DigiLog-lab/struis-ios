#if DEBUG
import Foundation

/// Deterministic replies for turns in the simulator (`STRUIS_DEVICE_TURNS=mock`),
/// a port of `backend/src/struis/services/workbook_mock.py`. The Engine, the
/// ledger and every screen run their real code paths; only the model answer is
/// canned. Never used in release builds.
actor MockTurnRunner: TurnRunning {
    nonisolated static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["STRUIS_DEVICE_TURNS"] == "mock"
    }

    private var counter = 0
    private var interrupted: Set<String> = []
    /// 記録を書いた返事の数(返事ごとの記録の時間を選ぶ)。
    private var tails = 0
    /// UI テストが記録を終わらせる合図を待つ返事(`STRUIS_CI_TAIL_TOKEN`・`STRUIS_CI_TAIL_GATES` を渡した時だけ作る)。
    private var benchmarkGates: [CIBenchmarkTailGate] = []

    /// 返事の本文を流した後、後ろの記録(進み具合)を書いている時間(`STRUIS_MOCK_TAIL_DELAY_MS`)。0 なら本文も流さない。
    /// 本物のモデルが長い記録を書いている間の画面(送信・「先に進む」)を確かめる時に延ばす。
    /// 「40000,3000」のようにカンマで並べると、返事の順に使う(最後の値をその後の返事にも使う)。1 つ目の返事の記録の間に
    /// 送る場面を、Simulator の速さに左右されずに作る(並べた返事の記録は短くして待ち時間を延ばさない)。
    nonisolated static func tailDelay(forReply index: Int, setting: String?) -> Int {
        let values = (setting ?? "").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard let last = values.last else { return 0 }
        return index < values.count ? values[index] : last
    }

    nonisolated private static var tailDelaySetting: String? {
        ProcessInfo.processInfo.environment["STRUIS_MOCK_TAIL_DELAY_MS"]
    }

    /// 返事までの時間(`STRUIS_MOCK_TURN_DELAY_MS`。待ちの演出を目で確かめる時に延ばす)。
    nonisolated private static var delay: Int {
        Int(ProcessInfo.processInfo.environment["STRUIS_MOCK_TURN_DELAY_MS"] ?? "") ?? 250
    }

    func run(_ plan: TurnPlan, progress: @escaping @Sendable (TurnProgressEvent) -> Void) async throws -> TurnOutcome {
        try? await Task.sleep(for: .milliseconds(plan.kind == .threadFork ? 50 : Self.delay))
        counter += 1
        let request = Self.request(from: plan.turn?.text ?? "")
        let text: String
        switch plan.kind {
        case .workbookGrading: text = Self.json(Self.grading(request))
        case .workbookSet: text = Self.json(Self.set(request))
        case .workbookUnit: text = Self.json(Self.unit(request))
        case .chat:
            progress(TurnProgressEvent(label: "説明を組み立てます", progressID: nil, allowDuplicate: false))
            text = Self.chat(plan)
            let tailDelay = Self.tailDelay(forReply: tails, setting: Self.tailDelaySetting)
            if tailDelay > 0 {
                tails += 1
                if try await streamWithSlowTail(plan, text: text, tailDelay: tailDelay, replyIndex: tails - 1, progress: progress) {
                    return TurnOutcome(
                        planID: plan.id, round: plan.round, status: .interrupted, codexThreadID: plan.thread.codexThreadID, codexTurnID: nil,
                        finalText: "", executions: [], rateLimits: nil, files: [], error: nil, elapsedMs: tailDelay
                    )
                }
            }
        case .lunaLookup: text = Self.json(["findings": [], "missing_information": [], "uncertainties": [], "failure_reasons": []])
        case .threadFork: text = ""
        case .timelineBatch: text = Self.json(Self.timelineBatch(request, round: counter))
        case .timelineGrading:
            // 採点中の画面を確かめる時: 途中経過の文を 1 つ出し、しばらく返さない(`STRUIS_MOCK_GRADING_PROGRESS`、
            // `STRUIS_MOCK_GRADING_HOLD_MS`。採点中の進捗の文が「採点中」のボタンの上に出るかを撮る、2026-12-11)。
            let environment = ProcessInfo.processInfo.environment
            if let label = environment["STRUIS_MOCK_GRADING_PROGRESS"], !label.isEmpty {
                progress(TurnProgressEvent(label: label, progressID: nil, allowDuplicate: true))
                try? await Task.sleep(for: .milliseconds(Int(environment["STRUIS_MOCK_GRADING_HOLD_MS"] ?? "") ?? 20_000))
            }
            text = Self.json(Self.timelineGrading(request, redPen: (plan.turn?.text ?? "").contains("# 赤ペン")))
        // 答えの読み取り(#101): 依頼に正しい答えが無いので読めなかったことにし、いつもの採点(上のモック)に回す。
        case .timelineAnswer: text = Self.json(["readable": false, "learner_answer": ""])
        // ページの読み取り: 番号ごとに「読めなかった」を返し、どの問題もいつもの採点(上のモック)に回す。
        // `STRUIS_MOCK_PAGE_UNREADABLE=1` でページ全体を読めなかったことにする(撮り直しの画面を確かめる)。
        case .timelinePageRead:
            let numbers: [Int] = ((request["problems"] as? [JSONObject]) ?? []).compactMap { ($0["number"] as? NSNumber)?.intValue }
            let unreadable = ProcessInfo.processInfo.environment["STRUIS_MOCK_PAGE_UNREADABLE"] == "1"
            text = Self.json(["page_readable": !unreadable, "answers": unreadable ? [] : numbers.map { ["number": $0, "readable": false, "learner_answer": "", "transcript": "", "route": "unknown"] }])
        case .timelineGraph: text = Self.json(Self.timelineGraph(request))
        case .timelineReview: text = Self.json(["skill_results": [], "notes": ""])
        case .onboardingGrading: text = Self.json(Self.onboardingGrading(request))
        case .onboardingPlan:
            // 単元を作る時の範囲の読み取り(#132)も同じ種類のターン。
            switch request["task"] as? String {
            case "read_material": text = Self.json(Self.materialReading(request))
            case "attach_material": text = Self.json(Self.materialAttachment(request))
            case "make_trial": text = Self.json(Self.trialMaking(request))
            default: text = Self.json(Self.onboardingPlan(request))
            }
        }
        let threadID = plan.thread.codexThreadID ?? "thr_mock_\(UUID().uuidString.prefix(16).lowercased())"
        return TurnOutcome(
            planID: plan.id, round: plan.round, status: .completed, codexThreadID: threadID,
            codexTurnID: "turn_mock_\(counter)", finalText: text,
            executions: [.object(Self.execution(plan: plan, request: request))],
            rateLimits: nil, files: [], error: nil, elapsedMs: 250
        )
    }

    func interrupt(planID: String) async { interrupted.insert(planID) }

    /// 本文を流し、準備OK(あれば本文のすぐ後)と記録の書き出しを流してから、記録を書いている時間だけ待つ。止められたら true。
    private func streamWithSlowTail(
        _ plan: TurnPlan, text: String, tailDelay: Int, replyIndex: Int, progress: @escaping @Sendable (TurnProgressEvent) -> Void
    ) async throws -> Bool {
        let environment = ProcessInfo.processInfo.environment
        let indices = Set((environment["STRUIS_CI_TAIL_GATES"] ?? "").split(separator: ",").compactMap { Int($0) })
        let gate = environment["STRUIS_CI_TAIL_TOKEN"].flatMap { token in
            indices.contains(replyIndex) ? CIBenchmarkTailGate(name: "com.digiloglab.strius.ci-tail.\(token).\(replyIndex)") : nil
        }
        if let gate { benchmarkGates.append(gate) }
        func delta(_ value: String) {
            progress(TurnProgressEvent(kind: .replyDelta(itemID: "msg_mock_\(plan.id)", text: value), label: "返事を書いています", progressID: nil, allowDuplicate: true))
        }
        let split = text.range(of: "\n<struis_")?.lowerBound ?? text.endIndex
        delta(String(text[..<split]))
        let ready = "\n<struis_workbook_example_ready/>"
        if text.contains(ready) { delta(ready) }
        delta("\n<struis_progress_update>\n{\"goals\": [{\"title\": \"頂点の座標を求める\", \"status\": ")
        let deadline = Date().addingTimeInterval(gate == nil ? Double(tailDelay) / 1000 : 180)
        while gate.map({ !$0.isReleased }) ?? (Date() < deadline) {
            if interrupted.remove(plan.id) != nil { return true }
            if gate != nil, Date() >= deadline {
                throw NSError(domain: "StruisCIBenchmark", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "UI test did not release reply \(replyIndex)"])
            }
            try await Task.sleep(for: .milliseconds(gate == nil ? 100 : 10))
        }
        return interrupted.remove(plan.id) != nil
    }

    // MARK: - Canned answers

    /// 依頼の材料(テストからも読む)。
    nonisolated static func request(from text: String) -> JSONObject {
        // タイムラインの発話は「今回の仕事」の後ろに「# 今回の材料」と JSON を置く。
        let body = text.range(of: "# 今回の材料").map { String(text[$0.upperBound...]) } ?? text
        guard let data = body.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data) as? JSONObject else { return [:] }
        return value
    }

    nonisolated private static func json(_ object: JSONObject) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    nonisolated(unsafe) private static var photosBySet: [String: Int] = [:]
    nonisolated private static let photosLock = NSLock()

    nonisolated static func grading(_ request: JSONObject) -> JSONObject {
        let subunits = request["subunits"] as? [JSONObject] ?? []
        let problems = subunits.flatMap { $0["problems"] as? [JSONObject] ?? [] }
        if problems.isEmpty {
            return [
                "readable": true,
                "items": [["label": "問1", "prompt_text": "y = x^2 - 4x + 3 の頂点の座標を求めよ", "matched_problem_id": NSNull(), "verdict": "correct", "error_tag": "", "note": "平方完成が正しい"]],
                "candidates": [],
                "new_subunit": ["unit_title": "二次関数", "subunit_title": "頂点の座標が求められる", "outcome": "平方完成で頂点を求められる", "n": 5, "scoring_unit": "1問ごとに正誤"],
                "note": "",
            ]
        }
        let scope = request["scope"] as? JSONObject ?? [:]
        if scope["mode"] as? String == "all_active", problems.count > 1 {
            return [
                "readable": true,
                "items": [["label": "問1", "prompt_text": problems[0]["prompt"] ?? "", "matched_problem_id": NSNull(), "verdict": "correct", "error_tag": "", "note": "計算は合っている"]],
                "candidates": problems.prefix(3).map { ["problem_id": $0["id"] ?? "", "reason": "同じ形の式"] },
                "new_subunit": NSNull(),
                "note": "",
            ]
        }
        var items: [JSONObject] = []
        var shown = Array(problems.enumerated())
        let lastOnly = ProcessInfo.processInfo.environment["STRUIS_MOCK_GRADING_LAST_ONLY"] == "1"
        if lastOnly, let last = shown.last {
            // 問題の画面から 1 問だけを撮った時(いちばん後ろの 1 問だけが写っていて、正解)。
            shown = [last]
        }
        if scope["mode"] as? String == "set", let setID = scope["set_id"] as? String,
           let perPhoto = Int(ProcessInfo.processInfo.environment["STRUIS_MOCK_GRADING_PER_PHOTO"] ?? ""), perPhoto > 0 {
            // 一枚を何枚の写真に分けて撮った時(分割採点): 1 枚の写真には一枚の問題が perPhoto 問ずつ順に写っている。
            // まとめて撮った答案(一括採点)は、そのページ数ぶんの写真を 1 回で判定する。
            let pages = max(1, request["page_count"] as? Int ?? 1)
            let photo = photosLock.withLock { () -> Int in
                let index = photosBySet[setID, default: 0]
                photosBySet[setID] = index + pages
                return index
            }
            shown = Array(shown.dropFirst(photo * perPhoto).prefix(perPhoto * pages))
        }
        for (index, problem) in shown {
            let wrong = !lastOnly && problems.count >= 3 && index == problems.count - 1
            items.append([
                "label": "問\(index + 1)", "prompt_text": problem["prompt"] ?? "", "matched_problem_id": problem["id"] ?? "",
                "verdict": wrong ? "wrong" : "correct", "error_tag": wrong ? "符号ミス" : "", "note": wrong ? "符号を確認" : "手順が正しい",
            ])
        }
        return ["readable": true, "items": items, "candidates": [], "new_subunit": NSNull(), "note": ""]
    }

    nonisolated static func set(_ request: JSONObject) -> JSONObject {
        let count = request["count"] as? Int ?? 1
        let title = (request["subunit"] as? JSONObject)?["title"] as? String ?? "問題"
        let existing = (request["existing_prompts"] as? [Any])?.count ?? 0
        var problems: [JSONObject] = []
        for index in 0..<count {
            let k = existing + index + 1
            problems.append([
                "prompt": "\(title): y = x^2 - \(2 * k)x + \(k * k - 1) の頂点の座標を求めよ",
                "answer_key": "(\(k), -1)",
                "checkpoints": ["平方完成", "頂点の読み取り"],
            ])
        }
        return ["problems": problems]
    }

    nonisolated static func unit(_ request: JSONObject) -> JSONObject {
        let text = request["request"] as? String ?? ""
        let unitTitle = text.contains("二次") ? "二次関数" : (text.isEmpty ? "学習単元" : String(text.prefix(20)))
        return [
            "unit_title": unitTitle,
            "outcome": "\(unitTitle)の基本問題が自力で解ける",
            "subunits": [
                ["title": "頂点の座標が求められる", "outcome": "平方完成で頂点を求める", "n": 5, "scoring_unit": "1問ごとに正誤"],
                ["title": "グラフの平行移動がわかる", "outcome": "移動後の式を書ける", "n": 5, "scoring_unit": "1問ごとに正誤"],
                ["title": "最大値・最小値が求められる", "outcome": "定義域つきで最大最小を求める", "n": 6, "scoring_unit": "1問ごとに正誤"],
            ],
        ]
    }

    /// A learner-facing reply with valid private blocks: memory `NO_UPDATE` and a
    /// `not_learning` progress update whose quotes appear in the reply.
    nonisolated static func chat(_ plan: TurnPlan) -> String {
        let text = plan.turn?.text ?? ""
        let revision = Self.baseRevision(in: text)
        let learner = Self.learnerMessage(in: text)
        var reply = "いいですね。まず、今書いた式の中で自信がある行と、少し怪しい行を分けてみましょう。"
        var extra = ""
        if learner.contains("[Struis からの単元づくりの依頼") {
            // 単元づくりの最初の問いへの答えがそろった(§3.3): 問いを重ねず、全体像の提案を出す。
            reply = "全体像のカードを出すね。よければ「はじめる」を押してね。"
            let answers = learner.components(separatedBy: "\n").filter { $0.hasPrefix("- ") && $0.contains("→") }.joined(separator: " ")
            extra = "\n<struis_workbook_proposal>{\"request\": \"\(answers.replacingOccurrences(of: "\"", with: ""))\"}</struis_workbook_proposal>"
        } else if learner.contains("[Struis からの起動メッセージ") {
            // 学習者が打つ前にモデルが話し始める(§13.12 / §13.13)。
            if learner.contains("「単元を作る」") {
                reply = "こんにちは。いま学校では何を勉強していますか？"
            } else if learner.contains("段階 2「例題」") {
                reply = "例題を一緒に解こう。まず式を平方完成の形に直すね。\n\n1 手目: $x^2 - 4x$ を $(x - 2)^2 - 4$ にする。\n\n次の 1 行をノートに書いて見せて。"
                extra = "\n<struis_workbook_example>{\"prompt\": \"y = x^2 - 4x + 3 の頂点の座標を求めよ\"}</struis_workbook_example>"
            } else {
                reply = "要点を話すね。この小単元では二次関数の頂点を求めます。\n\n- 全体像: 式を平方完成すると頂点が読める\n- 具体例: ボールを投げたときの一番高い点\n- できるようになること: 頂点の座標を自分で求める\n\n読み終えたら下の「先に進む」で例題へ進もう。"
            }
        } else if learner.contains("積分") {
            // 数式と強調の混じった返事(書いている途中・記録を書いている間の見え方を確かめる)。
            reply = "前の行までは合っています。残りの積分を計算する部分でつまずいているので、そこを見ていこう。\n\n**問題の箇所**\n\n$$\\int\\left(\\frac{1}{2}-\\sin^2 x\\right)dx=\\frac{1}{2}x-\\left(\\frac{1}{2}-\\frac{1}{2}\\cos 2x\\right)$$\n\nこの行では、$x$ をつけて $\\frac{1}{2}x$ にした最初の項だけが積分されています。$\\sin^2 x$ のほうは積分されず、$\\frac{1}{2}-\\frac{1}{2}\\cos 2x$ に書き換えただけになっています。\n\n**手がかり**\n\n$\\cos 2x$ は、このまま直接積分できます。"
        } else if learner.contains("できた") {
            // 段階 2 で学習者が例題を解けた(UI テスト用): 準備OKを出して「先に進む」を出させる(§13.13 の 5)。
            reply = "よくできました。類題へ進もう。下の「先に進む」を押してね。"
            extra = "\n<struis_workbook_example_ready/>"
        } else if learner.contains("予習") || learner.contains("一から") || learner.contains("学びたい") {
            extra = "\n<struis_workbook_proposal>{\"request\": \"\(learner.replacingOccurrences(of: "\"", with: ""))\"}</struis_workbook_proposal>"
        }
        let quote = reply.components(separatedBy: "。").first.map { $0 + "。" } ?? reply
        let update = json([
            "schema_version": 1, "base_revision": revision, "goals": [], "problems": [], "attempts": [],
            "current_goal_id": NSNull(), "disposition": "not_learning", "next_action": "", "waiting_for": NSNull(),
            "wait_reason": "", "waiting_problem_id": NSNull(), "return_stack": [], "reply_quotes": [quote],
        ])
        return reply + "\n<struis_memory_update>\nNO_UPDATE\n</struis_memory_update>\n<struis_progress_update>\n" + update + "\n</struis_progress_update>" + extra
    }

    nonisolated private static func baseRevision(in text: String) -> Int {
        guard let range = text.range(of: "\"revision\":") ?? text.range(of: "\"revision\": ") else { return 0 }
        let tail = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
        let digits = tail.prefix { $0.isNumber }
        return Int(digits) ?? 0
    }

    nonisolated private static func learnerMessage(in text: String) -> String {
        guard let range = text.range(of: "The learner's current message:\n") else { return "" }
        let rest = text[range.upperBound...]
        // The message is followed by a blank line and the private desk context (memory etc.).
        let end = rest.range(of: "\n\n")?.lowerBound ?? rest.range(of: "\nStruis progress context")?.lowerBound ?? rest.endIndex
        var body = String(rest[..<end])
        if let viewEnd = body.range(of: "</struis_current_view>\n") { body = String(body[viewEnd.upperBound...]) }
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 学習タイムライン(Issue #46)

    /// 固定の知識グラフ(数学I・二次関数の最大と最小)。
    nonisolated static let timelineSkillIDs = ["quad.expand", "quad.vertex_form", "quad.axis_vs_range", "quad.case_split", "quad.min_moving_range"]

    nonisolated private static let latexNames: [String: String] = [
        "quad.expand": "$\\sin kx$・$\\cos kx$ の不定積分", "quad.vertex_form": "$\\frac{1}{i}=-i$ を使った整理",
        "quad.axis_vs_range": "e^(inx) の直交関係", "quad.case_split": "複素指数関数 e^(ax)（a は複素数）",
        "quad.min_moving_range": "周期 $2\\pi$ のフーリエ係数を求める",
        "quad.graph_axis": "$\\cos x$・$\\sin x$ を指数関数で表す",
    ]

    /// 名前に LaTeX が入った知識グラフ(`STRUIS_MOCK_TIMELINE_LATEX_NAMES=1`。実際の出題で `$\sin kx$` などの名前が来る時の画面を確かめる)。
    nonisolated private static func latexNamed(_ node: JSONObject) -> JSONObject {
        guard ProcessInfo.processInfo.environment["STRUIS_MOCK_TIMELINE_LATEX_NAMES"] == "1", let id: String = node["id"] as? String,
              let name: String = latexNames[id] else { return node }
        var renamed: JSONObject = node
        renamed["name"] = name
        return renamed
    }

    nonisolated static func timelineGraph(_ request: JSONObject) -> JSONObject {
        let task = request["task"] as? String ?? "build"
        if task == "decompose" { return timelineDecomposition(request) }
        if task == "misconceptions" {
            let nodes = (request["nodes"] as? [JSONObject] ?? []).compactMap { $0["id"] as? String }
            return ["items": nodes.prefix(1).map { ["node_id": $0, "misconceptions": ["範囲の端だけを比べて、頂点を見落とす"]] }, "notes": ""]
        }
        if task == "review" {
            return ["nodes": [], "edges": [], "ops": [], "start_node_id": NSNull(), "notes": "見直し: 変更なし"]
        }
        let existing = Set((request["existing_nodes"] as? [JSONObject] ?? []).compactMap { $0["id"] as? String })
        let unitID = (request["unit"] as? JSONObject)?["id"] as? String
        let fixedNodes: [JSONObject] = [
            ["id": "quad.expand", "name": "展開", "kind": "procedure", "unit_id": unitID ?? NSNull()],
            ["id": "quad.vertex_form", "name": "平方完成", "kind": "procedure", "unit_id": unitID ?? NSNull()],
            ["id": "quad.axis_vs_range", "name": "軸と範囲の位置", "kind": "concept", "unit_id": unitID ?? NSNull()],
            ["id": "quad.case_split", "name": "場合分け", "kind": "procedure", "unit_id": unitID ?? NSNull()],
            ["id": "quad.min_moving_range", "name": "範囲が動くときの最小値", "kind": "combination", "unit_id": unitID ?? NSNull()],
        ]
        let nodes: [JSONObject] = fixedNodes.map(latexNamed).filter { !existing.contains($0["id"] as! String) }
        let edges: [JSONObject] = [
            ["from": "quad.expand", "to": "quad.vertex_form", "relation": "prerequisite", "note": ""],
            ["from": "quad.vertex_form", "to": "quad.min_moving_range", "relation": "prerequisite", "note": ""],
            ["from": "quad.axis_vs_range", "to": "quad.min_moving_range", "relation": "prerequisite", "note": ""],
            ["from": "quad.case_split", "to": "quad.min_moving_range", "relation": "prerequisite", "note": ""],
            ["from": "quad.axis_vs_range", "to": "quad.axis_vs_range", "relation": "misconception", "note": "範囲の端だけを比べて頂点を見落とす"],
        ].filter { edge in nodes.contains { node in node["id"] as? String == (edge["to"] as? String) } }
        return ["nodes": nodes, "edges": edges, "ops": [], "start_node_id": nodes.isEmpty ? NSNull() : "quad.vertex_form", "notes": "固定のグラフ"]
    }

    /// 1段ずつ分解する(固定の答え)。一番上の点は二次関数の最大最小に、その下は前に習う内容として置くだけにする。
    nonisolated static func timelineDecomposition(_ request: JSONObject) -> JSONObject {
        let nodes = (request["nodes"] as? [JSONObject] ?? []).compactMap { $0["id"] as? String }
        let descend = request["mode"] as? String == "descend"
        let items: [JSONObject] = nodes.map { id in
            let uses: [JSONObject]
            if descend {
                uses = [["id": "\(id).basis", "name": "基礎の計算", "kind": "procedure", "in_unit": false]]
            } else if id.hasPrefix("goal.") {
                uses = [["id": "quad.vertex_form", "name": "平方完成", "kind": "procedure", "in_unit": true],
                        ["id": "quad.axis_vs_range", "name": "軸と範囲の位置", "kind": "concept", "in_unit": true]]
            } else if id == "quad.vertex_form" {
                uses = [["id": "quad.expand", "name": "展開", "kind": "procedure", "in_unit": false]]
            } else {
                uses = [["id": "quad.graph_axis", "name": "グラフの軸と頂点", "kind": "concept", "in_unit": false]]
            }
            return ["node_id": id, "problem": "y = 2x^2 - 8x + 3(0 ≤ x ≤ 3)の最小値", "steps": [["text": "平方完成して軸を出す", "uses": uses.map(latexNamed)]]]
        }
        return ["items": items, "notes": ""]
    }

    nonisolated static func timelineBatch(_ request: JSONObject, round: Int) -> JSONObject {
        let allowed = Set(request["allowed_skill_ids"] as? [String] ?? [])
        let ids = timelineSkillIDs.filter { allowed.isEmpty || allowed.contains($0) }
        if let fixture = timelineBatchFixture(skillIDs: ids) { return fixture }
        func skills(_ wanted: [String]) -> [String] { wanted.filter { ids.contains($0) } }
        let k = round % 4 + 2
        let steps = ["y = 2x^2 - 8x + 3", "= 2(x^2 - 4x) + 3", "= 2(x - 2)^2 - 5", "軸は x = 2", "最小値 -5(x = 2)"]
        let mistakes: [JSONObject] = [["step": 3, "wrong": "= 2(x - 2)^2 + 5"], ["step": 4, "wrong": "軸は x = -2"]]
        func card(_ kind: String, level: Int, skillIDs: [String], prompt: String, math: String, question: String, answer: String, answerExpr: String,
                  checks: [JSONObject], chain: Any, easier: Any, howto: Any = NSNull(), facts: JSONObject = ["answer_value": -5, "vertex": [2, -5], "axis": 2], seconds: Int = 60,
                  reason: Any = NSNull()) -> JSONObject {
            ["kind": kind, "level": level, "skills": skills(skillIDs), "type_name": "二次関数の最大最小", "prompt": prompt, "math": math, "question": question,
             // 答えの欄の書き方を画面で確かめる時は、`STRUIS_MOCK_TIMELINE_ANSWER_KEY` で正しい答えの文を差し替える。
             "answer_key": ProcessInfo.processInfo.environment["STRUIS_MOCK_TIMELINE_ANSWER_KEY"] ?? answer, "answer_expr": answerExpr, "checks": checks, "checkpoints": ["平方完成 y = 2(x - 2)^2 - 5", "軸 x = 2 は範囲の中", "最小値 -5(x = 2)"],
             "common_mistakes": ["範囲の端だけを比べて、頂点を見落とす"], "steps": steps, "mistake_steps": mistakes, "estimated_seconds": seconds,
             "chain": chain, "easier": easier, "subunit_id": NSNull(), "facts": facts, "compare": NSNull(), "reason": reason, "howto": howto, "diagnostic": NSNull(),
             "reveal": (chain as? JSONObject)?["position"] as? Int == 3 ? "入試でよく出る形です。" : ""]
        }
        let easier: JSONObject = ["level": 1, "prompt": "次の放物線の最小値を求めなさい。", "math": "y = 2(x - 2)^2 - 5", "question": "最小値は？", "answer_key": "-5(x = 2)", "answer_expr": "-5", "checkpoints": ["最小値 -5"]]
        let howto: JSONObject = ["skill": "場合分け", "note": "軸が範囲のどこにあるかで、最小になる点が変わる", "diagram": [
            "kind": "range_vs_axis", "cases": [
                ["label": "a + 1 < 2", "position": "left", "min_at": "right_end"],
                ["label": "a ≤ 2 ≤ a + 1", "position": "straddle", "min_at": "vertex"],
                ["label": "2 < a", "position": "right", "min_at": "left_end"],
            ]]]
        let reason: JSONObject = ["question": "なぜ x = 0 で最大？", "options": ["軸から遠い端だから", "範囲の左端だから", "y 切片だから"], "answer_index": 0]
        let cards: [JSONObject] = [
            card("solve", level: 2, skillIDs: ["quad.vertex_form", "quad.axis_vs_range"], prompt: "次の関数の最大値と最小値を求めなさい。", math: "y = 2x^2 - 8x + 3 \\quad (0 \\le x \\le \(k + 1))",
                 question: "最大値と最小値は？", answer: "最小値 -5(x = 2)", answerExpr: "-5", checks: [["left": "2*x^2-8*x+3", "right": "2*(x-2)^2-5"]],
                 chain: ["position": 1, "total": 3, "changed": NSNull(), "previous": NSNull()], easier: easier, seconds: 120, reason: reason),
            card("solve", level: 3, skillIDs: ["quad.vertex_form", "quad.axis_vs_range"], prompt: "", math: "y = 2x^2 - 8x + 3",
                 question: "0 ≤ x ≤ a（a > 0）のとき、最小値は？", answer: "0 < a < 2 のとき 2a^2 - 8a + 3、2 ≤ a のとき -5", answerExpr: "",
                 checks: [["left": "2*2^2-8*2+3", "right": "-5"]], chain: ["position": 2, "total": 3, "changed": "a", "previous": "0 ≤ x ≤ \(k + 1)"], easier: easier, seconds: 180),
            card("solve", level: 4, skillIDs: ["quad.vertex_form", "quad.axis_vs_range", "quad.case_split"], prompt: "", math: "y = 2x^2 - 8x + 3",
                 question: "a ≤ x ≤ a + 1 のとき、最小値は？（a の式で）", answer: "a < 1 のとき 2a^2 - 4a - 3、1 ≤ a ≤ 2 のとき -5、2 < a のとき 2a^2 - 8a + 3", answerExpr: "",
                 checks: [["left": "2*(1+1)^2-8*(1+1)+3", "right": "-5"]], chain: ["position": 3, "total": 3, "changed": "a ≤ x ≤ a + 1", "previous": "0 ≤ x ≤ a"],
                 easier: easier, howto: howto, seconds: 300),
        ]
        // 段の上限(全体の `level_cap` と、スキルごとの `skill_level_caps`)を守る。本物のモデルは指示で守る。守らないと、
        // 間が空いて上限が 1 になった人(`-persona-returning`)の5枚が全部断られ、タイムラインが行き止まりになる。
        let levelCap = (request["level_cap"] as? NSNumber)?.intValue
        let skillCaps = (request["skill_level_caps"] as? JSONObject ?? [:]).compactMapValues { ($0 as? NSNumber)?.intValue }
        let capped = cards.map { card -> JSONObject in
            var card = card
            let limits = (card["skills"] as? [String] ?? []).compactMap { skillCaps[$0] } + [levelCap].compactMap { $0 }
            if let limit = limits.min(), let level = card["level"] as? Int, level > limit { card["level"] = max(1, limit) }
            return card
        }
        return ["reason": "平方完成が定着しているので、範囲つきの最大最小を続きで上げる", "cards": capped, "rapid": [], "wanted_prerequisites": [], "graph_ops": []]
    }

    /// 画面の確かめ用: `STRUIS_MOCK_TIMELINE_BATCH_FILE`(`cards` を持つ JSON。`TimelineFigureLiveTests` の figure_live.json など)の
    /// カードを、`STRUIS_MOCK_TIMELINE_CARD_START` 番目(0 から)から 5 枚返す(起動直後に 5 枚の依頼が続けて来ることがあるので、
    /// 何度頼まれても同じ 5 枚)。どれも解いて撮る問題にし、スキルは付けない(実際の出題のカードを、そのままの画面で見るため)。

    nonisolated static func timelineBatchFixture(skillIDs: [String]) -> JSONObject? {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["STRUIS_MOCK_TIMELINE_BATCH_FILE"], !path.isEmpty,
              let data = FileManager.default.contents(atPath: path),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject,
              let rows = object["cards"] as? [JSONObject], !rows.isEmpty else { return nil }
        let start = Int(environment["STRUIS_MOCK_TIMELINE_CARD_START"] ?? "") ?? 0
        let picked = (0..<5).map { rows[(start + $0) % rows.count] }
        let cards: [JSONObject] = picked.map { row in
            ["kind": "solve", "level": row["level"] as? Int ?? 2, "skills": [String](), "type_name": "図",
             "prompt": row["prompt"] as? String ?? "", "math": row["math"] as? String ?? "", "question": row["question"] as? String ?? "",
             "answer_key": (row["answer_key"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "-", "answer_expr": "", "checks": [], "checkpoints": [],
             "common_mistakes": [], "steps": row["steps"] as? [String] ?? [], "mistake_steps": [], "estimated_seconds": 90, "chain": NSNull(),
             "easier": NSNull(), "variant": NSNull(), "subunit_id": NSNull(), "facts": ["answer_value": NSNull(), "vertex": NSNull(), "axis": NSNull()],
             "compare": NSNull(), "reason": NSNull(), "howto": NSNull(), "diagnostic": NSNull(), "figure": row["figure"] ?? NSNull(), "reveal": ""]
        }
        return ["reason": "画面の確かめ", "cards": cards, "rapid": [], "wanted_prerequisites": [], "graph_ops": []]
    }

    /// 実行記録。書く面の答案の採点は、答案を取り込んで確かめた記録(`capture_views`)も残す(赤ペンの場所を使うため)。
    nonisolated static func execution(plan: TurnPlan, request: JSONObject) -> [String: LedgerJSON] {
        var execution: [String: LedgerJSON] = ["execution_id": .string(UUID().uuidString), "task_type": .string(plan.kind.rawValue), "status": .string("completed"),
                                               "requested_model": .string(plan.thread.model), "billing_source": .string("byo_chatgpt")]
        if plan.kind == .timelineGrading, (plan.turn?.text ?? "").contains("# 赤ペン"), let attemptID = request["attempt_id"] as? String {
            execution["capture_views"] = .array([.object(["attempt_id": .string(attemptID)])])
        }
        return execution
    }

    /// 赤ペン: 依頼に付いた画像の左上寄りに 1 か所(アプリが実際の線の外枠に寄せる)。
    nonisolated static func timelineRedPen() -> [[String: Any]] { [["x": 0, "y": 0, "width": 400, "height": 200, "correction": "$-\\frac{1}{2}$($\\cos 2\\pi = 1$)"]] }

    /// 範囲の読み取り(#132): 大学生ならシラバス(線形代数Ⅱ・第1〜15回)、それ以外は範囲表(数学Ⅰ・二次関数・p.62〜p.96)。
    nonisolated static func materialReading(_ request: JSONObject) -> JSONObject {
        if (request["grade"] as? String) == OnboardingProfile.universityGrade {
            let titles = ["線形写像の定義と例", "表現行列(1)", "表現行列(2)", "核と像、次元定理", "固有値と固有ベクトル", "対角化(1)", "対角化(2)",
                          "中間のまとめ", "ジョルダン標準形(1)", "ジョルダン標準形(2)", "内積空間", "グラム・シュミットの直交化", "直交行列", "二次形式", "まとめ"]
            return ["readable": true, "kind": "syllabus", "subject": "線形代数Ⅱ", "unit": "", "course": "線形代数Ⅱ", "pages": "", "workbook_pages": "",
                    "test_date": "2027-01-26", "lectures": titles.enumerated().map { ["number": $0.offset + 1, "title": $0.element] },
                    "latest_lecture": 0, "words": ["線形写像", "表現行列", "固有値", "対角化"]]
        }
        return ["readable": true, "kind": "range_sheet", "subject": "数学Ⅰ", "unit": "二次関数", "course": "", "pages": "p.62〜p.96",
                "workbook_pages": "ニューアクションα p.40〜p.52", "test_date": "2026-12-03", "lectures": [], "latest_lecture": 0,
                "words": ["二次関数のグラフ", "最大・最小", "二次不等式"]]
    }

    /// 撮り足し(#132): ページや回の付いていない小単元に、順にページ(p.62〜65、p.66〜69…)か回(第8回…)を付ける。
    /// 大学の授業の単元なら、次の回の小単元「ジョルダン標準形」を1つ足す。
    nonisolated static func materialAttachment(_ request: JSONObject) -> JSONObject {
        let course = request["is_course"] as? Bool ?? false
        let subunits = (request["subunits"] as? [JSONObject]) ?? []
        let open = subunits.filter { (($0["ref"] as? String) ?? "").isEmpty }
        let assignments: [JSONObject] = open.enumerated().map { index, subunit in
            let start = 62 + index * 4
            return ["subunit_id": subunit["id"] as? String ?? "", "ref": course ? "第\(index + 8)回" : "p.\(start)〜\(start + 3)"]
        }
        let added: [JSONObject] = course ? [["title": "ジョルダン標準形", "outcome": "対角化できない行列のジョルダン標準形を求められる", "n": 5,
                                             "scoring_unit": "1問ごとに正誤", "ref": "第9回"]] : []
        return ["readable": true, "assignments": assignments, "new_subunits": added]
    }

    /// 大学生・それ以外のお試しの3問(撮った授業か書いた分野の名前を見出しにする)。`STRUIS_MOCK_TRIAL_UNMAKEABLE=1` で作れない。
    nonisolated static func trialMaking(_ request: JSONObject) -> JSONObject {
        if ProcessInfo.processInfo.environment["STRUIS_MOCK_TRIAL_UNMAKEABLE"] == "1" { return ["makeable": false, "problems": []] }
        let topic: String = request["topic"] as? String ?? "解析学I"
        let fromMaterial: Bool = (request["source"] as? String) == "material"
        func problem(_ label: String, _ unit: String, _ prompt: String, _ math: String, _ answer: String) -> JSONObject {
            ["label": label, "unit": unit, "prompt": prompt, "math": math, "answer": answer,
             "rubric": ["式を正しく立てている", "途中の計算が合っている", "答えが $\(answer)$"]]
        }
        let problems: [JSONObject] = fromMaterial ? [
            problem("\(topic)・第5回 固有値と固有ベクトル", "固有値と固有ベクトル", "次の行列 $A$ の固有値をすべて求めなさい。", "A = \\begin{pmatrix} 2 & 1 \\\\ 1 & 2 \\end{pmatrix}", "1, 3"),
            problem("\(topic)・第4回 核と像", "核と像", "次の行列 $A$ の階数を求めなさい。", "A = \\begin{pmatrix} 1 & 2 \\\\ 2 & 4 \\end{pmatrix}", "1"),
            problem("\(topic)・第6回 対角化", "対角化", "次の行列 $A$ の固有値 3 に対する固有ベクトルを1つ求めなさい。", "A = \\begin{pmatrix} 2 & 1 \\\\ 1 & 2 \\end{pmatrix}", "\\begin{pmatrix} 1 \\\\ 1 \\end{pmatrix}"),
        ] : [
            problem("\(topic)・数列の極限", "数列の極限", "次の極限値を求めなさい。", "\\lim_{n \\to \\infty} \\left(1 + \\frac{1}{n}\\right)^{n}", "e"),
            problem("\(topic)・関数の極限", "関数の極限", "次の極限値を求めなさい。", "\\lim_{x \\to 0} \\frac{\\sin x}{x}", "1"),
            problem("\(topic)・級数", "級数", "次の級数の和を求めなさい。", "\\sum_{n = 1}^{\\infty} \\frac{1}{2^{n}}", "1"),
        ]
        return ["makeable": true, "problems": problems]
    }

    /// お試しの採点: 正解(`STRUIS_MOCK_TIMELINE_WRONG=1` で誤答、`STRUIS_MOCK_TRIAL_UNREADABLE=1` で読めない)。
    nonisolated static func onboardingGrading(_ request: JSONObject) -> JSONObject {
        let environment = ProcessInfo.processInfo.environment
        let wrong = environment["STRUIS_MOCK_TIMELINE_WRONG"] == "1"
        let unreadable = environment["STRUIS_MOCK_TRIAL_UNREADABLE"] == "1"
        let answer = request["answer"] as? String ?? ""
        let quadratic = (request["problem_id"] as? String) == "j3-quadratic-equation"
        if (request["problem_id"] as? String)?.hasPrefix("check-") == true {
            // 計画の「確認の1問」(誤答は、因数分解の符号を取り違えた答え)。
            return [
                "readable": !unreadable, "grade": wrong ? "wrong" : "correct",
                "learner_answer": wrong ? "x = -3, 5" : answer,
                "comment": wrong ? "因数分解の符号が逆です。$(x + 3)(x - 5)$ を展開すると $x^2 - 2x - 15$ になり、元の式と合いません。" : "因数分解で正しく解けています。",
                "solution": wrong ? "積が $-15$、和が $2$ になる 2 数は $5$ と $-3$。なので $(x + 5)(x - 3) = 0$、$x = 3, -5$ です。" : "",
            ]
        }
        return [
            "readable": !unreadable, "grade": wrong ? "wrong" : "correct",
            "learner_answer": wrong ? (quadratic ? "x = -2, -3" : "?") : answer,
            "comment": wrong
                ? (quadratic ? "因数分解の符号が逆です。$(x + 2)(x + 3)$ を展開すると $x^2 + 5x + 6$ になり、元の式と合いません。" : "途中の計算が合っていません。")
                : (quadratic ? "因数分解で解けています。和が $-5$、積が $6$ になる 2 数を見つけられていました。" : "正しく解けています。"),
            "solution": wrong ? (quadratic ? "和が $-5$、積が $6$ になる 2 数を探すと $-2$ と $-3$。なので $(x - 2)(x - 3) = 0$、$x = 2, 3$ です。" : "正しい答えは $\(answer)$ です。") : "",
        ]
    }

    /// 最初の計画: 単元の名前に合わせた決まった小単元(二次方程式なら 6 つ、ほかは 3 つ)。
    nonisolated static func onboardingPlan(_ request: JSONObject) -> JSONObject {
        if let units = request["units"] as? [String], units.count == 2 {
            var single = request
            single.removeValue(forKey: "units")
            single["unit"] = units[0]
            let first = onboardingPlan(single)
            single["unit"] = units[1]
            return ["first": first, "second": onboardingPlan(single)]
        }
        func check(_ prompt: String, _ math: String, _ answer: String) -> JSONObject { ["prompt": prompt, "math": math, "answer_key": answer] }
        let unit = (request["unit"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (request["topic"] as? String) ?? "二次方程式"
        let trial = (request["trial"] as? [JSONObject]) ?? []
        let correct = trial.last?["correct"] as? Bool ?? false
        let subunits: [JSONObject]
        if unit.contains("二次方程式") {
            subunits = [
                ["title": "二次方程式とその解", "outcome": "解の意味が分かる", "n": 4, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("$-1, 0, 1, 2$ のうち、次の二次方程式の解をすべて選びなさい。", "x^2 - x - 2 = 0", "x = -1, 2")],
                ["title": "因数分解で解く", "outcome": "因数分解で解ける", "n": correct ? 3 : 6, "scoring_unit": "1問ごとに正誤",
                 "note": trial.isEmpty ? "" : (correct ? "お試しの1問でできていたので短めです" : "お試しの1問でつまずいていたので、ていねいに進めます"),
                 "check": check("次の二次方程式を、因数分解を使って解きなさい。", "x^2 + 2x - 15 = 0", "x = 3, -5")],
                ["title": "平方根の考えで解く", "outcome": "平方根を使って解ける", "n": 5, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("次の二次方程式を解きなさい。", "(x - 3)^2 = 7", "x = 3 \\pm \\sqrt{7}")],
                ["title": "解の公式", "outcome": "解の公式で解ける", "n": 6, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("次の二次方程式を、解の公式を使って解きなさい。", "2x^2 - 3x - 1 = 0", "x = \\frac{3 \\pm \\sqrt{17}}{4}")],
                ["title": "いろいろな二次方程式", "outcome": "形に合う解き方を選べる", "n": 5, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("次の二次方程式を解きなさい。", "3x^2 = 12x", "x = 0, 4")],
                ["title": "二次方程式の利用", "outcome": "文章題を式にして解ける", "n": 5, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("連続する 2 つの正の整数があり、それぞれを 2 乗した数の和は 85 です。2 つの整数を求めなさい。", "", "6 と 7")],
            ]
        } else if unit == "平方根" {
            subunits = [
                ["title": "平方根の基本", "outcome": "正負の平方根を求められる", "n": 4, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("49の平方根をすべて求めなさい。", "", "7 と -7")],
                ["title": "平方根の練習", "outcome": "根号の中を簡単にできる", "n": 5, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("次の式を簡単にしなさい。", "\\sqrt{12}", "2\\sqrt{3}")],
                ["title": "平方根の応用", "outcome": "根号のある足し算ができる", "n": 5, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("次の式を計算しなさい。", "\\sqrt{8}+\\sqrt{18}", "5\\sqrt{2}")],
            ]
        } else if unit == "確率" {
            subunits = [
                ["title": "確率の基本", "outcome": "同様に確からしい場合を数えられる", "n": 4, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("公平なさいころを1回投げて偶数が出る確率を求めなさい。", "", "1/2")],
                ["title": "場合の数", "outcome": "すべての場合を数えられる", "n": 5, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("硬貨を3回投げたとき、表と裏の出方は全部で何通りか求めなさい。", "", "8通り")],
                ["title": "確率の応用", "outcome": "余事象で確率を求められる", "n": 5, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("公平な硬貨を2回投げて少なくとも1回表が出る確率を求めなさい。", "", "3/4")],
            ]
        } else {
            subunits = [
                ["title": "\(unit)の基本", "outcome": "基本の問題が解ける", "n": 4, "scoring_unit": "1問ごとに正誤", "note": trial.isEmpty ? "" : "お試しの1問の結果から、ここから始めます",
                 "check": check("次の式を計算しなさい。", "2(x + 3) - x", "x + 6")],
                ["title": "\(unit)の練習", "outcome": "練習問題が解ける", "n": 5, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("次の方程式を解きなさい。", "3x - 7 = 2", "x = 3")],
                ["title": "\(unit)の応用", "outcome": "応用問題が解ける", "n": 5, "scoring_unit": "1問ごとに正誤", "note": "",
                 "check": check("次の連立方程式を解きなさい。", "x + y = 5,\\ x - y = 1", "x = 3, y = 2")],
            ]
        }
        // 撮った範囲から作る時(#132): 授業の回か、教科書のページを小単元に付ける。
        let material = request["material"] as? JSONObject
        let lectures = (material?["lectures"] as? [JSONObject]) ?? []
        let pages = (material?["pages"] as? String) ?? ""
        let subunitsWithRefs: [JSONObject] = subunits.enumerated().map { index, subunit in
            var subunit = subunit
            if !lectures.isEmpty {
                subunit["ref"] = index < lectures.count ? "第\(lectures[index]["number"] as? Int ?? index + 1)回" : ""
            } else if !pages.isEmpty {
                subunit["ref"] = "p.\(62 + index * 10)〜\(71 + index * 10)"
            } else {
                subunit["ref"] = ""
            }
            return subunit
        }
        let first: JSONObject
        switch unit {
        case "確率": first = check("公平なさいころを1回投げて1が出る確率を求めなさい。", "", "1/6")
        case "平方根": first = check("25の正の平方根を求めなさい。", "", "5")
        default: first = check("$x = 3$ は、この方程式の解ですか。", "x^2 - 9 = 0", "はい")
        }
        return [
            "unit_title": unit, "outcome": "\(unit)の基本問題が自力で解ける",
            "heading": "\(unit)を\(subunits.count)つに分けて進めます", "lead": "",
            "subunits": subunitsWithRefs,
            "first_problem": first,
        ]
    }

    nonisolated static func timelineGrading(_ request: JSONObject, redPen: Bool = false) -> JSONObject {
        // ページの番号ごとの判定(`STRUIS_MOCK_TIMELINE_PAGE_GRADES=correct,wrong,partial,...`。⑴ から順に。ページの結果の画面で、
        // ○・×・途中に誤りの行が並んだ形を確かめる)。番号の無い採点と、並びより後ろの番号は、いつもの判定。
        let pageGrade: String? = {
            guard let list = ProcessInfo.processInfo.environment["STRUIS_MOCK_TIMELINE_PAGE_GRADES"], !list.isEmpty,
                  let label = request["page_number"] as? String,
                  let number = (1...9).first(where: { TimelinePageRules.numeral($0) == label }) else { return nil }
            let grades = list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            return number <= grades.count ? grades[number - 1] : nil
        }()
        if let pageGrade, pageGrade != "correct" {
            let key = request["answer_key"] as? String ?? ""
            let partial = pageGrade == "partial"
            return [
                "readable": true, "grade": partial ? "partial" : "wrong",
                "learner_answer": partial ? key : "-3", "skill_ids": [String](),
                "transcript": partial ? key : "最小値 -3", "notes": partial ? "途中の平方完成で符号を間違えています。" : "a ≥ 2 の場合を書いていません。",
                "comment": partial ? "答えは合っていますが、途中の平方完成で符号を間違えています。" : "a ≥ 2 の場合が抜けています。",
                "key_suspect": false, "marks": [],
            ]
        }
        let wrong = ProcessInfo.processInfo.environment["STRUIS_MOCK_TIMELINE_WRONG"] == "1" && pageGrade == nil
        // 結果の列が画面に入りきらない長さの講評(`STRUIS_MOCK_TIMELINE_LONG_COMMENT=1`。結果の列のスクロールを確かめる)。
        let longComment = ProcessInfo.processInfo.environment["STRUIS_MOCK_TIMELINE_LONG_COMMENT"] == "1"
        let key = request["answer_key"] as? String ?? ""
        let comment: String = !wrong ? "" : longComment
            ? Array(repeating: "a ≥ 2 の場合が抜けています。軸 x = a が範囲の右にある時は、x = 2 で最小になります。", count: 12).joined(separator: "\n")
            : "a ≥ 2 の場合が抜けています。"
        return [
            "readable": true, "grade": wrong ? "wrong" : "correct",
            // 誤答の「あなたの答え」の文は、`STRUIS_MOCK_TIMELINE_LEARNER_ANSWER` で差し替えられる(答えの欄の書き方を画面で確かめる時)。
            "learner_answer": request["target_vertex"] != nil ? "2(x-2)^2-5"
                : (wrong ? (ProcessInfo.processInfo.environment["STRUIS_MOCK_TIMELINE_LEARNER_ANSWER"] ?? "-3") : key),
            // 採点がスキルを 1 つ挙げた時の画面を確かめる時は、`STRUIS_MOCK_TIMELINE_GRADED_SKILL` でその点の ID を渡す(無ければ挙げない)。
            "skill_ids": ProcessInfo.processInfo.environment["STRUIS_MOCK_TIMELINE_GRADED_SKILL"].map { [$0] } ?? [String](), "transcript": wrong ? "y = 2(x-2)^2 - 5\n最小値 -3" : key, "notes": wrong ? "a ≥ 2 の場合を書いていません。" : "",
            "comment": comment, "key_suspect": false,
            // 書く面の答案(採点の指示に赤ペンの節が付く)の誤答だけ、赤ペンを 1 か所返す。
            "marks": wrong && redPen ? timelineRedPen() : [],
        ]
    }

}

/// XCTest からアプリへ、画面を変えずに届く合図(Darwin 通知)。最初の本文を流す前に登録し、
/// MockTurnRunner がアプリの終了まで持つ。
nonisolated private final class CIBenchmarkTailGate: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false
    private let name: String

    init(name: String) {
        self.name = name
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(), { _, observer, _, _, _ in
                guard let observer else { return }
                let gate = Unmanaged<CIBenchmarkTailGate>.fromOpaque(observer).takeUnretainedValue()
                gate.lock.withLock { gate.released = true }
            }, name as CFString, nil, .deliverImmediately)
    }

    var isReleased: Bool { lock.withLock { released } }

    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(), CFNotificationName(rawValue: name as CFString), nil)
    }

}
#endif
