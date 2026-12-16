import Foundation

/// タイムラインのカード(Issue #46「タイムラインに混ぜるカード10種」)。AI は問題ごとに「解き方の手順」と「よくある間違い」を
/// 1 回作り、アプリがそれを各パターンに組み替える: 01・02・04・05・06・07・08 はこれだけで作れる。03・10 は AI が作った文を使う。
/// 保存する前に数式で検算し、合わないカードは受け取らない(間違った問題は、問題がないより悪い)。
nonisolated enum TimelineCards {
    /// カードの種類。種類を増やすのは開発の作業(種類ごとに画面が要る)。
    nonisolated enum Kind: String, CaseIterable, Sendable {
        case solve
        case order          // 01 手順の並び替え
        case findError = "find_error"     // 02 間違い探し
        case compare        // 03 2つの解き方を比べる
        case fillLine = "fill_line"       // 04 1行だけ穴埋め
        case nextStep = "next_step"       // 05 次の一手を選ぶ
        case graphMatch = "graph_match"   // 06 グラフと式を結ぶ
        case sort           // 07 左右に仕分け
        case predict        // 08 解く前に予想
        case inverse        // 09 逆に作る
        case reason         // 10 理由を選ぶ
        case guide          // 使い始め: 単元を作るへの案内
        case ask            // 見直しが生徒に選ばせる問い(正誤は無い)
        case notice         // 見直しが判定を直したことなどを伝える

        /// 撮る・指で書いて送る(読み取りと検算が要る)カードか。それ以外は端末の中で採点する。
        var needsReading: Bool { self == .solve || self == .fillLine || self == .inverse }
        /// 正答率に数える問題か(解いて撮る問題だけ)。
        var isProblem: Bool { self == .solve }
        /// もう練習には出さない種類か。2026-12-16 から、練習は紙に解いて撮る問題(solve)だけにした(持ち主の判断。画面で選ぶ・
        /// 並べる・仕分けるカードは、ページ単位の撮影の流れに割り込んで邪魔だった)。見直しの問い・お知らせ・単元づくりへの
        /// 案内は練習のカードではないので出す。外した種類も、前の記録を読んで画面に出すために定義と画面は残す。
        var isRetired: Bool {
            switch self {
            case .solve, .guide, .ask, .notice: false
            case .order, .findError, .compare, .fillLine, .nextStep, .graphMatch, .sort, .predict, .inverse, .reason: true
            }
        }

        /// その種類の名前(台帳の `kind`)が、もう練習に出さない種類か。知らない名前は外さない(受け取りの点検で断る)。
        static func isRetired(_ raw: String) -> Bool { Kind(rawValue: raw)?.isRetired ?? false }

        var number: String? {
            switch self {
            case .order: "01"
            case .findError: "02"
            case .compare: "03"
            case .fillLine: "04"
            case .nextStep: "05"
            case .graphMatch: "06"
            case .sort: "07"
            case .predict: "08"
            case .inverse: "09"
            case .reason: "10"
            case .solve, .guide, .ask, .notice: nil
            }
        }

        var title: String {
            switch self {
            case .solve: "解いて撮る"
            case .order: "手順の並び替え"
            case .findError: "間違い探し"
            case .compare: "2つの解き方を比べる"
            case .fillLine: "1行だけ穴埋め"
            case .nextStep: "次の一手を選ぶ"
            case .graphMatch: "グラフと式を結ぶ"
            case .sort: "左右に仕分け"
            case .predict: "解く前に予想"
            case .inverse: "逆に作る"
            case .reason: "理由を選ぶ"
            case .guide: "はじめに"
            case .ask: "確かめ"
            case .notice: "お知らせ"
            }
        }
    }

    // MARK: 5枚の呼び出しが返すもの

    nonisolated struct Draft: Codable, Sendable {
        nonisolated struct Check: Codable, Sendable { var left: String; var right: String }
        nonisolated struct MistakeStep: Codable, Sendable { var step: Int; var wrong: String }
        nonisolated struct Chain: Codable, Sendable {
            var position: Int
            var total: Int
            var changed: String?
            var previous: String?
        }
        nonisolated struct Easier: Codable, Sendable {
            var level: Int
            var prompt: String
            var math: String
            var question: String
            var answerKey: String
            var answerExpr: String
            var checkpoints: [String]
            /// 図形の問題の図(`TimelineFigure`)。元の問題と図が変わらない時も、やさしい版で図を指すなら入れる。
            var figure: LedgerJSON?
            enum CodingKeys: String, CodingKey {
                case level, prompt, math, question, checkpoints, figure
                case answerKey = "answer_key"
                case answerExpr = "answer_expr"
            }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                level = try c.decodeIfPresent(Int.self, forKey: .level) ?? 1
                prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
                math = try c.decodeIfPresent(String.self, forKey: .math) ?? ""
                question = try c.decodeIfPresent(String.self, forKey: .question) ?? ""
                answerKey = try c.decodeIfPresent(String.self, forKey: .answerKey) ?? ""
                answerExpr = try c.decodeIfPresent(String.self, forKey: .answerExpr) ?? ""
                checkpoints = try c.decodeIfPresent([String].self, forKey: .checkpoints) ?? []
                figure = try c.decodeIfPresent(LedgerJSON.self, forKey: .figure)
            }
        }
        nonisolated struct Facts: Codable, Sendable {
            var answerValue: Double?
            var vertex: [Double]?
            var axis: Double?
            enum CodingKeys: String, CodingKey {
                case vertex, axis
                case answerValue = "answer_value"
            }
        }

        var kind: String
        var level: Int
        var skills: [String]
        var typeName: String
        var prompt: String
        var math: String
        var question: String
        var answerKey: String
        var answerExpr: String
        var checks: [Check]
        var checkpoints: [String]
        var commonMistakes: [String]
        var steps: [String]
        var mistakeSteps: [MistakeStep]
        var estimatedSeconds: Int
        var chain: Chain?
        var easier: Easier?
        /// 初めて間違えた時に次に出す、同じ点を数値だけ変えた問題。
        var variant: Easier?
        var subunitId: String?
        var facts: Facts?
        var compare: LedgerJSON?
        var reason: LedgerJSON?
        var howto: LedgerJSON?
        var diagnostic: LedgerJSON?
        /// 図形の問題の図(`TimelineFigure`)。図の要らない問題は null。
        var figure: LedgerJSON?
        /// 解き終わった後に難しさを明かす言葉(モデルが生徒に合わせて書く)。空なら明かさない。
        var reveal: String
        /// 近道の解き方のステップ(`TimelineShortcut`。近道が本当にある問題だけ。無ければ null)。
        var shortcut: LedgerJSON?

        enum CodingKeys: String, CodingKey {
            case kind, level, skills, prompt, math, question, checks, checkpoints, steps, chain, easier, variant, facts, compare, reason, howto, diagnostic, figure, reveal, shortcut
            case typeName = "type_name"
            case answerKey = "answer_key"
            case answerExpr = "answer_expr"
            case commonMistakes = "common_mistakes"
            case mistakeSteps = "mistake_steps"
            case estimatedSeconds = "estimated_seconds"
            case subunitId = "subunit_id"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "solve"
            level = try c.decodeIfPresent(Int.self, forKey: .level) ?? 1
            skills = try c.decodeIfPresent([String].self, forKey: .skills) ?? []
            typeName = try c.decodeIfPresent(String.self, forKey: .typeName) ?? ""
            prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
            math = try c.decodeIfPresent(String.self, forKey: .math) ?? ""
            question = try c.decodeIfPresent(String.self, forKey: .question) ?? ""
            answerKey = try c.decodeIfPresent(String.self, forKey: .answerKey) ?? ""
            answerExpr = try c.decodeIfPresent(String.self, forKey: .answerExpr) ?? ""
            checks = try c.decodeIfPresent([Check].self, forKey: .checks) ?? []
            checkpoints = try c.decodeIfPresent([String].self, forKey: .checkpoints) ?? []
            commonMistakes = try c.decodeIfPresent([String].self, forKey: .commonMistakes) ?? []
            steps = try c.decodeIfPresent([String].self, forKey: .steps) ?? []
            mistakeSteps = try c.decodeIfPresent([MistakeStep].self, forKey: .mistakeSteps) ?? []
            estimatedSeconds = try c.decodeIfPresent(Int.self, forKey: .estimatedSeconds) ?? 60
            chain = try c.decodeIfPresent(Chain.self, forKey: .chain)
            easier = try c.decodeIfPresent(Easier.self, forKey: .easier)
            variant = try c.decodeIfPresent(Easier.self, forKey: .variant)
            subunitId = try c.decodeIfPresent(String.self, forKey: .subunitId)
            facts = try c.decodeIfPresent(Facts.self, forKey: .facts)
            compare = try c.decodeIfPresent(LedgerJSON.self, forKey: .compare)
            reason = try c.decodeIfPresent(LedgerJSON.self, forKey: .reason)
            howto = try c.decodeIfPresent(LedgerJSON.self, forKey: .howto)
            diagnostic = try c.decodeIfPresent(LedgerJSON.self, forKey: .diagnostic)
            figure = try c.decodeIfPresent(LedgerJSON.self, forKey: .figure)
            reveal = try c.decodeIfPresent(String.self, forKey: .reveal) ?? ""
            // 形が崩れた近道は捨てる(カードは受け取る)。
            shortcut = (try? c.decodeIfPresent(LedgerJSON.self, forKey: .shortcut)) ?? nil
        }
    }

    nonisolated struct Rapid: Codable, Sendable {
        var skill: String
        var prompt: String
        var math: String?
        var answerKey: String
        var answerExpr: String?
        enum CodingKeys: String, CodingKey {
            case skill, prompt, math
            case answerKey = "answer_key"
            case answerExpr = "answer_expr"
        }
    }

    nonisolated struct Wanted: Codable, Sendable {
        var name: String
        var kind: String
        var requiredBy: String
        enum CodingKeys: String, CodingKey {
            case name, kind
            case requiredBy = "required_by"
        }
    }

    nonisolated struct Batch: Codable, Sendable {
        var reason: String
        var cards: [Draft]
        var rapid: [Rapid]
        var wantedPrerequisites: [Wanted]
        var graphOps: [TimelineGraph.Operation]
        enum CodingKeys: String, CodingKey {
            case reason, cards, rapid
            case wantedPrerequisites = "wanted_prerequisites"
            case graphOps = "graph_ops"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
            cards = try c.decodeIfPresent([Draft].self, forKey: .cards) ?? []
            rapid = try c.decodeIfPresent([Rapid].self, forKey: .rapid) ?? []
            wantedPrerequisites = try c.decodeIfPresent([Wanted].self, forKey: .wantedPrerequisites) ?? []
            graphOps = try c.decodeIfPresent([TimelineGraph.Operation].self, forKey: .graphOps) ?? []
        }

        static func parse(_ text: String) throws -> Batch {
            try TimelineReply.decode(Batch.self, from: text)
        }
    }

    // MARK: 受け取る前の点検

    /// 1 枚の欠け(受け取りを断る理由)。空なら受け取ってよい。
    static func defects(_ draft: Draft, allowedSkills: Set<String>, levelCap: Int?) -> [String] {
        var defects: [String] = []
        // 組み替えるカード(仕分け・並べ替えなど)の問題文はアプリが作るので、空でもよい。
        if Kind(rawValue: draft.kind)?.needsReading ?? true, [draft.prompt, draft.math, draft.question].allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            defects.append("empty prompt")
        }
        if Kind(rawValue: draft.kind) == nil || [Kind.guide, .ask, .notice].map(\.rawValue).contains(draft.kind) { defects.append("unknown kind \(draft.kind)") }
        if !(1...4).contains(draft.level) { defects.append("level \(draft.level) out of 1...4") }
        if let levelCap, draft.level > levelCap { defects.append("level \(draft.level) exceeds cap \(levelCap)") }
        if !allowedSkills.isEmpty {
            let unknown = draft.skills.filter { !allowedSkills.contains($0) }
            if !unknown.isEmpty { defects.append("skills not in the learner's graph: " + unknown.joined(separator: ", ")) }
        }
        if draft.kind == Kind.solve.rawValue, draft.answerKey.trimmingCharacters(in: .whitespaces).isEmpty { defects.append("empty answer_key") }
        defects += verificationFailures(draft.checks.map { ($0.left, $0.right) })
        if let easier = draft.easier, easier.prompt.isEmpty && easier.math.isEmpty { defects.append("empty easier prompt") }
        defects += figureDefects(draft)
        switch Kind(rawValue: draft.kind) {
        case .order, .findError, .nextStep:
            if draft.steps.count < 3 { defects.append("\(draft.kind) needs 3+ steps") }
            if draft.kind != Kind.order.rawValue, draft.mistakeSteps.isEmpty { defects.append("\(draft.kind) needs mistake_steps") }
        case .compare:
            if draft.compare?["options"]?.arrayValue?.isEmpty ?? true { defects.append("compare needs options") }
        case .reason:
            if draft.reason?["options"]?.arrayValue?.isEmpty ?? true { defects.append("reason needs options") }
        case .sort:
            if draft.facts?.axis == nil { defects.append("sort needs facts.axis") }
        case .predict:
            if draft.facts?.answerValue == nil { defects.append("predict needs facts.answer_value") }
        case .inverse:
            if (draft.facts?.vertex?.count ?? 0) != 2 { defects.append("inverse needs facts.vertex") }
        case .graphMatch, .fillLine:
            if TimelineExpression.vertex(of: draft.answerExpr.isEmpty ? draft.math : draft.answerExpr) == nil && draft.kind == Kind.graphMatch.rawValue {
                defects.append("graph_match needs a quadratic answer_expr")
            }
            if draft.kind == Kind.fillLine.rawValue, draft.steps.count < 2 { defects.append("fill_line needs steps") }
        default: break
        }
        return defects
    }

    /// 図の欠け: 図を前提にした問題文なのに図が無い・図の点や角が合わない。やさしい版・数値を変えた版も同じに見る
    /// (やさしい版が図を持たない時は、元の問題の図を使うので、そちらで足りる)。
    static func figureDefects(_ draft: Draft) -> [String] {
        var defects: [String] = []
        let figure = TimelineFigure(draft.figure)
        if figure == nil, TimelineFigure.mentionsFigure([draft.prompt, draft.question].joined(separator: " ")) {
            defects.append("the problem refers to a figure (図) but figure is null")
        }
        defects += figure?.defects ?? []
        for (name, version) in [("easier", draft.easier), ("variant", draft.variant)] {
            guard let version else { continue }
            let own = TimelineFigure(version.figure)
            if own == nil, figure == nil, TimelineFigure.mentionsFigure([version.prompt, version.question].joined(separator: " ")) {
                defects.append("\(name) refers to a figure (図) but has no figure")
            }
            defects += (own?.defects ?? []).map { "\(name) \($0)" }
        }
        return defects
    }

    /// 検算: 等式の両辺を数値で比べて、合わないもの・読めないものを返す(読めない式は確かめられないので、通さない)。
    static func verificationFailures(_ checks: [(String, String)]) -> [String] {
        checks.compactMap { left, right in
            switch TimelineExpression.equivalent(left, right) {
            case .some(true): nil
            case .some(false): "check failed: \(left) = \(right)"
            case .none: "check could not be evaluated (write both sides as program expressions): \(left) = \(right)"
            }
        }
    }

    // MARK: 組み替え

    /// 決まった並べ方(同じカードからは同じ並びになる)。
    nonisolated struct Shuffle {
        var state: UInt64
        init(seed: String) {
            var hash: UInt64 = 1469598103934665603
            for byte in seed.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
            state = hash == 0 ? 1 : hash
        }
        mutating func next() -> UInt64 {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return state
        }
        mutating func shuffled<T>(_ items: [T]) -> [T] {
            var copy = items
            guard copy.count > 1 else { return copy }
            for i in stride(from: copy.count - 1, to: 0, by: -1) {
                let j = Int(next() % UInt64(i + 1))
                copy.swapAt(i, j)
            }
            return copy
        }
    }

    /// 元のカード(解いて撮る問題)の材料から、ほかの種類の中身(`payload` に足すもの)を作る。作れなければ nil。
    static func derive(_ kind: Kind, from base: TimelineCardRecord) -> (prompt: String, payload: [String: LedgerJSON])? {
        let steps = base.payload["steps"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let mistakes = (base.payload["mistake_steps"]?.arrayValue ?? []).compactMap { item -> (Int, String)? in
            guard let step = item["step"]?.intValue, let wrong = item["wrong"]?.stringValue, !wrong.isEmpty else { return nil }
            // AI は 1 始まりでも 0 始まりでも書く。範囲に入る方を使う。
            let index = step >= 1 && step <= steps.count ? step - 1 : step
            return steps.indices.contains(index) ? (index, wrong) : nil
        }
        var shuffle = Shuffle(seed: base.id + kind.rawValue)
        let problem = problemLine(prompt: base.payload["problem"]?.stringValue ?? base.prompt, math: base.math)
        switch kind {
        case .solve, .guide, .ask, .notice:
            return nil
        case .order:
            guard steps.count >= 3 else { return nil }
            var order = shuffle.shuffled(Array(steps.indices))
            if order == Array(steps.indices) { order.swapAt(0, order.count - 1) }
            return (orderPrompt(for: problem), ["steps": .array(steps.map(LedgerJSON.string)), "shuffled": .array(order.map { .number(Double($0)) })])
        case .findError:
            guard steps.count >= 3, let mistake = mistakes.first else { return nil }
            var lines = steps
            lines[mistake.0] = mistake.1
            return ("誰かの答案です。間違っている行を選びなさい。", ["lines": .array(lines.map(LedgerJSON.string)), "answer_index": .number(Double(mistake.0)), "problem": .string(problem), "correct_line": .string(steps[mistake.0])])
        case .nextStep:
            guard steps.count >= 2 else { return nil }
            let index = max(1, mistakes.first?.0 ?? steps.count - 1)
            let wrongs = mistakes.filter { $0.0 == index }.map(\.1) + mistakes.filter { $0.0 != index }.map(\.1)
            let distractors = Array(Set(wrongs).filter { $0 != steps[index] }).sorted().prefix(2)
            guard !distractors.isEmpty else { return nil }
            let options = shuffle.shuffled([steps[index]] + distractors)
            return ("次の一手を選びなさい。", ["shown": .array(steps.prefix(index).map(LedgerJSON.string)), "options": .array(options.map(LedgerJSON.string)),
                              "answer_index": .number(Double(options.firstIndex(of: steps[index]) ?? 0)), "problem": .string(problem)])
        case .fillLine:
            guard steps.count >= 2 else { return nil }
            let hidden = mistakes.first?.0 ?? steps.count / 2
            return ("途中の1行を書きなさい。", ["lines": .array(steps.map(LedgerJSON.string)), "hidden": .number(Double(hidden)), "problem": .string(problem)])
        case .graphMatch:
            let source = base.answerExpr.isEmpty ? base.math : base.answerExpr
            guard let f = try? TimelineExpression.parse(source), f.variables.count <= 1, TimelineExpression.vertex(of: source) != nil else { return nil }
            let variable = f.variables.first ?? "x"
            let core = TimelineExpression.normalize(source).components(separatedBy: "=").last ?? source
            let candidates = [core, "-(\(core))", "(\(core))+3"].map { $0.replacingOccurrences(of: " ", with: "") }
            var unique: [String] = []
            for candidate in candidates where !unique.contains(where: { TimelineExpression.equivalent($0, candidate) == true }) { unique.append(candidate) }
            guard unique.count == 3 else { return nil }
            // 3つのグラフが見分けられる表示範囲が無ければ作らない(`x^2+20` と `x^2+23` が同じ上の端の線に見えないように)。
            guard let window = plotWindow(unique) else { return nil }
            let graphs = shuffle.shuffled(Array(unique.indices))
            return ("グラフと式を組にしなさい。", ["exprs": .array(unique.map(LedgerJSON.string)), "graph_order": .array(graphs.map { .number(Double($0)) }), "variable": .string(variable),
                                       "plot": window.json])
        case .sort:
            guard let axis = base.payload["facts"]?["axis"]?.doubleValue else { return nil }
            var items: [LedgerJSON] = []
            let a = Int(axis.rounded())
            for (low, high) in [(a - 3, a - 1), (a - 1, a + 1), (a + 1, a + 4), (a - 2, a), (a + 2, a + 3)] {
                let contains = Double(low) <= axis && axis <= Double(high)
                items.append(.object(["text": .string("\(low) ≤ x ≤ \(high)"), "right": .bool(contains)]))
            }
            return ("軸 x = \(format(axis)) を含む範囲を右に、含まない範囲を左に分けなさい。", ["items": .array(shuffle.shuffled(items)), "left_label": .string("含まない"), "right_label": .string("含む")])
        case .predict:
            guard let value = base.payload["facts"]?["answer_value"]?.doubleValue, value != 0 else { return nil }
            return ("解く前に、答えが正か負かを予想しなさい。", ["options": .array([.string("＋"), .string("−")]), "answer_index": .number(value > 0 ? 0 : 1), "problem": .string(problem), "base_card_id": .string(base.id)])
        case .inverse:
            guard let vertex = base.payload["facts"]?["vertex"]?.arrayValue?.compactMap(\.doubleValue), vertex.count == 2 else { return nil }
            return ("頂点が (\(format(vertex[0])), \(format(vertex[1]))) になる二次関数の式を 1 つ書きなさい。", ["vertex": .array(vertex.map { .number($0) }), "note": .string("答えは 1 つではありません。")])
        case .compare:
            guard let compare = base.payload["compare"]?.objectValue, !(compare["options"]?.arrayValue?.isEmpty ?? true) else { return nil }
            return (compare["question"]?.stringValue ?? "2 つの解き方が、どちらも何を求めているかを選びなさい。", compare)
        case .reason:
            guard let reason = base.payload["reason"]?.objectValue, !(reason["options"]?.arrayValue?.isEmpty ?? true) else { return nil }
            return (reason["question"]?.stringValue ?? "理由を選びなさい。", reason)
        }
    }

    /// 並べ替えカードの問い(#171、#163)。元の問題文が「。」で終わっていても句点を重ねず、
    /// すでに並べる指示で終わっていれば「正しい順に並べなさい。」を足さない。
    static func orderPrompt(for problem: String) -> String {
        let instruction = "正しい順に並べなさい。"
        let trimmed = problem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return instruction }
        let (prose, math) = splitTrailingMath(trimmed)
        if asksToOrder(prose) {
            let spoken = singlePeriod(prose)
            return math.isEmpty ? spoken : spoken + " " + math
        }
        if endsWithSentence(trimmed) {
            // 「。。」や、文末の「。」の後ろにさらに「。」を足さない。
            if let last = trimmed.last, "！？!?」』".contains(last) { return trimmed + instruction }
            let core = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "。．."))
            return core + "。" + instruction
        }
        return trimmed + "。" + instruction
    }

    private static let sentencePunctuation = "。．.！？!?"

    /// `problemLine` が文の後ろに空白と `$式$` を足した形から、文と式を分ける。
    private static func splitTrailingMath(_ text: String) -> (prose: String, math: String) {
        guard text.hasSuffix("$") else { return (text, "") }
        let withoutClose = text.dropLast()
        guard let open = withoutClose.lastIndex(of: "$") else { return (text, "") }
        let prose = withoutClose[..<open].trimmingCharacters(in: .whitespaces)
        guard !prose.isEmpty else { return (text, "") }
        return (prose, String(text[open...]))
    }

    /// 最後の文が、すでに手順を並べるよう求めているか。
    private static func asksToOrder(_ prose: String) -> Bool {
        let core = prose.trimmingCharacters(in: CharacterSet(charactersIn: sentencePunctuation + " 　"))
        guard !core.isEmpty else { return false }
        let last = core.split(whereSeparator: { "。．.".contains($0) }).last
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? core
        if last.hasSuffix("並べなさい") || last.hasSuffix("並べてください") || last.hasSuffix("並べて下さい")
            || last.hasSuffix("並べ替えなさい") || last.hasSuffix("並べ替え") {
            return true
        }
        return last.contains("正しい順に並べ")
    }

    /// 末尾の句点を1つにする。疑問符・感嘆符はそのまま残す。
    private static func singlePeriod(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = trimmed.last, "！？!?".contains(last) { return trimmed }
        let core = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: sentencePunctuation))
        return core.isEmpty ? trimmed : core + "。"
    }

    private static func endsWithSentence(_ text: String) -> Bool {
        if let last = text.last, sentencePunctuation.contains(last) { return true }
        guard text.count >= 2, let last = text.last, "」』".contains(last) else { return false }
        let previous = text[text.index(text.endIndex, offsetBy: -2)]
        return sentencePunctuation.contains(previous)
    }

    /// 問題文と式を 1 行の読める文字にする(組み替えたカードの問題・下の帯)。
    /// 問題文と式を 1 行にする。式は `$…$` のまま残す(画面では数式として描く)。
    static func problemLine(prompt: String, math: String) -> String {
        [prompt, math.isEmpty ? "" : "$" + math + "$"].filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.2f", value).replacingOccurrences(of: "-", with: "−")
    }

    // MARK: 端末の中の採点

    /// タップ・ドラッグ・払うのカードの正誤。`answer` は種類ごとの答え(選んだ番号・並べた順・仕分け・組)。
    static func grade(_ card: TimelineCardRecord, answer: LedgerJSON) -> Bool {
        switch Kind(rawValue: card.kind) {
        case .order:
            let order = answer.arrayValue?.compactMap(\.intValue) ?? []
            let count = card.payload["steps"]?.arrayValue?.count ?? 0
            return order == Array(0..<count)
        case .findError, .nextStep, .compare, .reason, .predict:
            return answer.intValue == card.payload["answer_index"]?.intValue
        case .sort:
            let items = card.payload["items"]?.arrayValue ?? []
            let chosen = answer.arrayValue?.compactMap(\.boolValue) ?? []
            return chosen.count == items.count && zip(items, chosen).allSatisfy { $0["right"]?.boolValue == $1 }
        case .graphMatch:
            // 答え: グラフの並びの順に選んだ式の番号。
            let order = card.payload["graph_order"]?.arrayValue?.compactMap(\.intValue) ?? []
            return answer.arrayValue?.compactMap(\.intValue) == order
        default:
            return false
        }
    }

    /// 端末の中で採点するカードの、結果の画面に出す「あなたの答え」と「正しい答え」。`chosen` は答案に残した答え
    /// (選んだ番号など)。出せない種類(グラフと式を結ぶ・正誤の無いカード)は nil。
    static func shownAnswers(_ card: TimelineCardRecord, chosen: LedgerJSON?) -> (learner: String?, correct: String)? {
        func strings(_ key: String) -> [String] { card.payload[key]?.arrayValue?.compactMap(\.stringValue) ?? [] }
        func picked(_ lines: [String]) -> String? {
            guard let index: Int = chosen?.intValue, lines.indices.contains(index) else { return nil }
            return lines[index]
        }
        switch Kind(rawValue: card.kind) {
        case .findError:
            let lines: [String] = strings("lines")
            guard let index: Int = card.payload["answer_index"]?.intValue, lines.indices.contains(index) else { return nil }
            let fixed: String = card.payload["correct_line"]?.stringValue ?? ""
            let correct: String = fixed.isEmpty ? lines[index] : "間違っている行: " + lines[index] + "\n正しくは: " + fixed
            return (picked(lines), correct)
        case .nextStep, .compare, .reason, .predict:
            let options: [String] = strings("options")
            guard let index: Int = card.payload["answer_index"]?.intValue, options.indices.contains(index) else { return nil }
            return (picked(options), options[index])
        case .order:
            let steps: [String] = strings("steps")
            guard !steps.isEmpty else { return nil }
            return (nil, steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        case .graphMatch:
            // グラフは `graph_order` の順に左から並ぶ。答えは、グラフごとに選んだ式の番号。
            // (前は nil で、解説には元の問題の答えが「正しい答え」として渡っていた。)
            let exprs: [String] = strings("exprs")
            let order: [Int] = card.payload["graph_order"]?.arrayValue?.compactMap(\.intValue) ?? []
            guard !exprs.isEmpty, order.count == exprs.count, order.allSatisfy({ exprs.indices.contains($0) }) else { return nil }
            func pairs(_ chosenExprs: [Int]) -> String {
                chosenExprs.enumerated().map { "左から\($0.offset + 1)番目のグラフ: " + (exprs.indices.contains($0.element) ? "式 \($0.element + 1)" : "選んでいない") }
                    .joined(separator: "\n")
            }
            let chosenExprs: [Int]? = chosen?.arrayValue?.compactMap(\.intValue)
            return (chosenExprs.flatMap { $0.count == order.count ? pairs($0) : nil }, pairs(order))
        case .sort:
            let items: [LedgerJSON] = card.payload["items"]?.arrayValue ?? []
            guard !items.isEmpty else { return nil }
            let left: String = card.payload["left_label"]?.stringValue ?? "左"
            let right: String = card.payload["right_label"]?.stringValue ?? "右"
            return (nil, items.map { "\($0["text"]?.stringValue ?? ""): \($0["right"]?.boolValue == true ? right : left)" }.joined(separator: "\n"))
        default:
            return nil
        }
    }

    /// 質問・解説に添える問題文(1 行ずつ)。画面に出ている順に、問題・問いかけ・式・選ぶものを並べる。
    static func problemLines(_ card: TimelineCardRecord) -> [String] {
        // `problem` が空の文字で入っているカード(仕分けなど)は、問いかけの文を使う(空のまま渡すと、問題が入らない)。
        let problem: String = card.payload["problem"]?.stringValue ?? ""
        let math: String = card.math.isEmpty || card.math.contains("$") ? card.math : "$" + card.math + "$"
        let kind: Kind? = Kind(rawValue: card.kind)
        // 「理由を選ぶ」「比べる」は、問いの文が `prompt` に入っている(`question` は同じ問いの言い換え)。
        let asksInPrompt: Bool = kind == .reason || kind == .compare
        // 読み取って採点するカードは `problem` が問題文の全部なので、`prompt` を重ねない。
        // 選ぶ・並べる・仕分けるカードの `prompt` は「次の一手を選びなさい。」のような、何を答える問いかの文。
        // これを落とすと、元の問題と選択肢だけが渡り、何を聞かれているのかが伝わらない。
        let showsPrompt: Bool = problem.isEmpty || !(kind?.needsReading ?? true)
        // 選ぶカードの `problem` は「問いかけ + 式」を 1 行にしたものなので、同じ式を重ねない。
        let mathInProblem: Bool = !card.math.isEmpty && problem.contains(card.math)
        let lines: [String] = [problem, showsPrompt && card.prompt != problem ? card.prompt : "", mathInProblem ? "" : math, asksInPrompt ? "" : card.question].filter { !$0.isEmpty }
        // 図形の問題の図・グラフは、座標と印を文にして添える(質問・解説の先生には図を送れない。Codex のレビューの指摘)。
        let figure: [String] = TimelineFigure(card.payload["figure"])?.summaryLines ?? []
        return lines + figure + optionLines(card)
    }

    /// 質問・解説に添える、カードの選ぶもの(番号付き)。読み取って採点するカードには無い。
    /// グラフと式を組にするカードは図を送れないので、式の一覧と、グラフが左から並んでいることを文で書く。比べるカードは 2 つの解き方も添える。
    static func optionLines(_ card: TimelineCardRecord) -> [String] {
        guard let kind: Kind = Kind(rawValue: card.kind), !kind.needsReading else { return [] }
        func strings(_ key: String) -> [String] { card.payload[key]?.arrayValue?.compactMap(\.stringValue) ?? [] }
        if kind == .graphMatch {
            let exprs: [String] = strings("exprs")
            guard !exprs.isEmpty else { return [] }
            let lines: [String] = exprs.enumerated().map { item in
                "式 \(item.offset + 1): " + (TimelinePlainMath.latex(item.element).map { "$y = " + $0 + "$" } ?? "y = " + item.element)
            }
            return ["グラフが\(exprs.count)つ、左から並んでいます(図は送れません)。それぞれのグラフに合う式を選ぶ問題です。"] + lines
        }
        var lines: [String] = []
        if kind == .compare {
            // 比べるカードは、画面に 2 つの解き方が並ぶ。添えないと、何と何を比べる問いなのかが伝わらない。
            for side: String in ["a", "b"] {
                let method: [String] = strings(side + "_lines")
                guard !method.isEmpty else { continue }
                let title: String = card.payload[side + "_title"]?.stringValue ?? ""
                lines.append((title.isEmpty ? "解き方 " + side.uppercased() : title) + ":")
                lines += method
            }
        }
        if kind == .nextStep {
            // 次の一手のカードは、そこまでの手順を画面に出してから選ばせる。添えないと、どこまで進んだ後の一手なのかが伝わらない。
            let shown: [String] = strings("shown")
            if !shown.isEmpty { lines += ["ここまでの手順:"] + shown }
        }
        let options: [String] = (card.payload["options"] ?? card.payload["lines"])?.arrayValue?.compactMap(\.stringValue) ?? []
        if !options.isEmpty { lines += ["選択肢:"] + options.enumerated().map { "\($0.offset + 1). \($0.element)" } }
        return lines
    }

    /// 端末の中で採点するカード(選ぶ・仕分ける・組にする)を間違えた時に、結果の画面にそのまま出す解き方。
    /// モデルを呼ばない(前は「解説」を押すまで、なぜその答えになるのかが出なかった)。
    /// - 間違い探し・次の一手・予想・理由・比べる: 出題の時に作ってある `steps`(その問題の解き方)。
    /// - 仕分け・グラフと式: アプリが元の問題から作った別の問いなので、元の問題の `steps` では説明にならない。問いに合わせた説明をここで作る。
    /// - 並べ替え: `steps` そのものが「正しい答え」として出るので重ねない。読み取って採点するカードは、採点のコメントが説明になる。
    static func solutionSteps(_ card: TimelineCardRecord) -> [String] {
        guard let kind: Kind = Kind(rawValue: card.kind), !kind.needsReading else { return [] }
        switch kind {
        case .order, .guide, .ask, .notice:
            return []
        case .sort:
            guard let axis: Double = card.payload["facts"]?["axis"]?.doubleValue else { return [] }
            let left: String = card.payload["left_label"]?.stringValue ?? "含まない"
            let right: String = card.payload["right_label"]?.stringValue ?? "含む"
            return ["軸 x = \(format(axis)) が、範囲の左端と右端の間(端も入ります)にあれば「\(right)」、なければ「\(left)」です。"]
        case .graphMatch:
            let exprs: [String] = card.payload["exprs"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let lines: [String] = exprs.enumerated().compactMap { item -> String? in
                guard let vertex: (x: Double, y: Double) = TimelineExpression.vertex(of: item.element),
                      let f: TimelineExpression = try? TimelineExpression.parse(item.element),
                      let beside: Double = f.evaluate([f.variables.first ?? "x": vertex.x + 1]) else { return nil }
                // 頂点は数値で求めるので、小数第 2 位に丸めてから書く(2.0000001 を「2.00」と書かない)。
                func tidy(_ value: Double) -> String { format((value * 100).rounded() / 100 + 0) }
                return "式 \(item.offset + 1): 頂点は (\(tidy(vertex.x)), \(tidy(vertex.y)))、" + (beside > vertex.y ? "下に凸(上に開く)" : "上に凸(下に開く)")
            }
            guard !lines.isEmpty, lines.count == exprs.count else { return [] }
            return ["頂点の位置と、グラフが上と下のどちらに開くかで見分けます。"] + lines
        default:
            let steps: [String] = card.payload["steps"]?.arrayValue?.compactMap(\.stringValue) ?? []
            return steps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
    }

    /// 手書きを読み取った後の正誤(数式で判定する)。04 は隠した行、09 は頂点を計算して判定する(答えは何通りあってもよい)。
    static func gradeWritten(_ card: TimelineCardRecord, learnerExpr: String) -> Bool? {
        let written = learnerExpr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty else { return nil }
        switch Kind(rawValue: card.kind) {
        case .inverse:
            guard let target = card.payload["vertex"]?.arrayValue?.compactMap(\.doubleValue), target.count == 2,
                  let vertex = TimelineExpression.vertex(of: written) else { return false }
            return abs(vertex.x - target[0]) < 1e-6 && abs(vertex.y - target[1]) < 1e-6
        case .fillLine:
            guard let hidden = card.payload["hidden"]?.intValue, let line = card.payload["lines"]?[hidden]?.stringValue else { return nil }
            return equivalentLines(line, written)
        case .solve:
            guard !card.answerExpr.isEmpty else { return nil }
            return TimelineExpression.equivalent(card.answerExpr, written)
        default:
            return nil
        }
    }

    /// 1 行の比べ方: `= 2(x - 2)^2 - 5` のような行は、最後の `=` の右側を比べる。
    /// 画面に出す答えの文(`learner_answer`)から、式として比べるところ。`$…$` が 1 つだけならその中身、区切りが無ければ文全体
    /// (2026-11-23 より前の区切り無しの答え)。`$…$` が 2 つ以上あるか、区切りの外に字があって式が決められない時は nil
    /// (比べずにモデルの判定のままにする。「`$y=2(x-2)^2-5$` です。」の「です。」まで式として読むと × になるため)。
    static func comparableExpression(_ answer: String) -> String? {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("$") else { return trimmed.isEmpty ? nil : trimmed }
        let parts = trimmed.components(separatedBy: "$")
        // `$式$` 1 つ: ["前", "式", "後"]。前後に式でない字があっても、式が 1 つに決まるならその式で比べる。
        guard parts.count == 3 else { return nil }
        let expr = parts[1].trimmingCharacters(in: .whitespaces)
        return expr.isEmpty ? nil : expr
    }

    static func equivalentLines(_ expected: String, _ written: String) -> Bool? {
        func rhs(_ text: String) -> String {
            let parts = TimelineExpression.normalize(text).components(separatedBy: "=")
            return (parts.last ?? text).trimmingCharacters(in: .whitespaces)
        }
        return TimelineExpression.equivalent(rhs(expected), rhs(written))
    }
}

extension LedgerJSON {
    /// 配列の要素(範囲外は nil)。
    nonisolated subscript(index: Int) -> LedgerJSON? {
        guard let array = arrayValue, array.indices.contains(index) else { return nil }
        return array[index]
    }
}

/// 採点・見直し・出題の返事の読み方。モデルが JSON の前に説明の文を書くことがある(2026-10-27 の 55 回中 2 回)ので、
/// 返事全体が JSON として読めない時は、返事の最後にある JSON オブジェクトを取り出して読む。前の文は捨てる
/// (台帳の `final_text` には元の返事が残る)。取り出したものも読めない時だけ、頼み直しに回す。
nonisolated enum TimelineReply {
    static func decode<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: Data(text.utf8))
        } catch {
            guard let object = lastObject(in: text), object != text else { throw error }
            return try JSONDecoder().decode(type, from: Data(object.utf8))
        }
    }

    /// 返事の最後の `}` と、それに対応する `{` の間。文字列の中の括弧は数えない。JSON の外に `\` は出ないので、
    /// 後ろから読んで、直前の `\` が偶数個の `"` を文字列の境目とみなせる。
    static func lastObject(in text: String) -> String? {
        let chars = Array(text.unicodeScalars)
        guard let end = chars.lastIndex(of: "}") else { return nil }
        var depth = 0
        var inString = false
        var index = end
        while index >= 0 {
            let c = chars[index]
            if c == "\"" {
                var slashes = 0
                var back = index - 1
                while back >= 0, chars[back] == "\\" { slashes += 1; back -= 1 }
                if slashes % 2 == 0 { inString.toggle() }
            } else if !inString {
                if c == "}" { depth += 1 }
                if c == "{" {
                    depth -= 1
                    if depth == 0 {
                        var view = String.UnicodeScalarView()
                        view.append(contentsOf: chars[index...end])
                        return String(view)
                    }
                }
            }
            index -= 1
        }
        return nil
    }
}

// MARK: - 06 グラフと式を結ぶ: 表示範囲

extension TimelineCards {
    /// グラフを描く範囲。3つのグラフで同じ範囲を使う(違いが形と位置で見えるように)。
    nonisolated struct PlotWindow: Equatable, Sendable {
        var x: ClosedRange<Double>
        var y: ClosedRange<Double>

        var json: LedgerJSON {
            .object(["x": .array([.number(x.lowerBound), .number(x.upperBound)]), "y": .array([.number(y.lowerBound), .number(y.upperBound)])])
        }

        init(x: ClosedRange<Double>, y: ClosedRange<Double>) { self.x = x; self.y = y }

        init?(_ json: LedgerJSON?) {
            guard let x = json?["x"]?.arrayValue?.compactMap(\.doubleValue), let y = json?["y"]?.arrayValue?.compactMap(\.doubleValue),
                  x.count == 2, y.count == 2, x[0] < x[1], y[0] < y[1] else { return nil }
            self.x = x[0]...x[1]
            self.y = y[0]...y[1]
        }
    }

    /// 違いが見えるとみなす、2つのグラフの縦のずれ(表示する高さに対する割合)。
    static let plotSeparation = 0.08

    /// 式の組が見分けられる表示範囲。頂点(無ければ 0)を中心に横の幅を狭めながら探し、縦はどの線も切れない高さにする。
    /// どの2つのグラフも、どこかで高さの `plotSeparation` 以上ずれる範囲が無ければ nil。
    static func plotWindow(_ expressions: [String]) -> PlotWindow? {
        let parsed = expressions.compactMap { try? TimelineExpression.parse($0) }
        guard parsed.count == expressions.count, !parsed.isEmpty else { return nil }
        let center = expressions.lazy.compactMap { TimelineExpression.vertex(of: $0)?.x }.first ?? 0
        for half in [5.0, 3.0, 2.0, 1.5, 1.0] {
            let xs = stride(from: center - half, through: center + half, by: half / 30).map { $0 }
            let curves = parsed.map { f -> [Double]? in
                let name = f.variables.first ?? "x"
                let values = xs.compactMap { f.evaluate([name: $0]) }.filter(\.isFinite)
                return values.count == xs.count ? values : nil
            }
            guard curves.allSatisfy({ $0 != nil }) else { continue }
            let values = curves.compactMap { $0 }
            let all = values.flatMap { $0 }
            guard let low = all.min(), let high = all.max(), high > low else { continue }
            let span = high - low
            var separated = true
            for i in values.indices { for j in values.indices where j > i {
                let gap = zip(values[i], values[j]).map { abs($0 - $1) }.max() ?? 0
                if gap < span * plotSeparation { separated = false }
            } }
            guard separated else { continue }
            let pad = span * 0.08
            return PlotWindow(x: (center - half)...(center + half), y: (low - pad)...(high + pad))
        }
        return nil
    }
}
