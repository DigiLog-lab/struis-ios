import SwiftUI

/// 1 枚の問題(画面 1・3・4・8)。単元・問題文・式の順に、画面の上に寄せて並べる。
struct TimelineProblemView: View {
    let card: TimelineCardRecord
    let store: TimelineStore
    var compact = false
    /// 幅の狭い画面(iPhone)では「紙に (4) と書いて解く」などの一行を出さない(2026-12-16、スマホでは邪魔との指摘)。
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// iPhone で自分で丸付けするカード(撮らずに、解いたら答えを見る)。
    var selfGrades = false
    /// 図の右の余白(右下のボタンの列と重ならないように空ける)。
    var figureTrailing: CGFloat = 0
    /// 問題の列の見えている高さ。図はこの中に収まるように縮める(問題文が長い時に、図が下の帯に隠れてスクロールしないと
    /// 見えなかった。2026-11-19 の画面の確かめ)。nil なら縮めない。
    var figureAvailableHeight: CGFloat? = nil
    /// iPhone のページの間: このページでの番号(1...5)。
    var pageNumber: Int? = nil
    /// 前のページで「あとで」にして、このページの (5) に戻ってきた問題: 前のページでの番号。
    var returnedFrom: Int? = nil
    @State private var measuredTotal: CGFloat = 0
    @State private var measuredFigure: CGFloat = 0

    /// 図の高さの上限: 列の高さから、図のほか(問題文・式・問い・下の左の通し番号)の高さを引いた残り。
    private var figureMaxHeight: CGFloat? {
        guard let available = figureAvailableHeight, measuredTotal > 0 else { return nil }
        let others = measuredTotal - measuredFigure
        // 小さくしすぎると点の名前や目盛りが重なって読めない(150 では放物線と直線の図の文字が重なった)。それより低くなる時は、
        // 列をスクロールして見てもらう。
        return max(compact ? 70 : 210, available - others - 64)
    }

    private var chain: (position: Int, total: Int)? { TimelineRules.chainPosition(card) }

    /// 組み替えたカード(間違い探し・次の一手・理由を選ぶ など)の元の問題。`prompt` には「次の一手を選びなさい。」のような
    /// どの問題でも同じ指示しか入らないので、具体的な中身はこちらにある。並べ替えのように `prompt` に問題文を含めたカードは nil。
    private var problem: (text: String, math: String)? {
        guard card.kind != "solve", card.kind != "predict", let problem = card.payload["problem"]?.stringValue, !problem.isEmpty,
              !card.prompt.contains(problem) else { return nil }
        return TimelineProblemView.split(problem)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 16) {
            if !compact { chips }
            // 元の問題と指示は、どちらも太字の本文の色で出す。前は元の問題を小さい灰色にしていて、大きい太字の指示
            // (「2つの点電荷の間に働く力は、引力と斥力のどちらですか。」)を先に読み、どの電荷の話か一瞬分からなかった(2026-11-14)。
            if let problem {
                VStack(alignment: .leading, spacing: compact ? 6 : 10) {
                    if !problem.text.isEmpty { TimelineQuestionText(text: problem.text, size: compact ? 15 : 20) }
                    if !problem.math.isEmpty { TimelineMath(latex: problem.math, size: compact ? 18 : 26) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("timeline-problem")
            }
            if !card.prompt.isEmpty {
                TimelineQuestionText(text: card.prompt, size: compact ? 15 : (problem == nil ? 22 : 20))
                    .accessibilityIdentifier("timeline-prompt")
            }
            if !card.math.isEmpty, card.kind == "solve" || card.kind == "predict" {
                TimelineMath(latex: card.math, size: compact ? 20 : 34)
            }
            // 「理由を選ぶ」「2つの解き方を比べる」は、問いの文(`reason.question`・`compare.question`)を問題文として上に出している。
            // カードの `question` も出すと、同じ問いが 2 回並ぶ(2026-11-12 の実使用テスト)。
            if !card.question.isEmpty, card.kind != TimelineCards.Kind.reason.rawValue, card.kind != TimelineCards.Kind.compare.rawValue {
                TimelineQuestionText(text: card.question, changed: card.chain?["changed"]?.stringValue, size: compact ? 15 : 20)
            }
            // 図形の問題の図・グラフ。問題文・式・問いの下に置く。上に置くと、その下の長い式が右下のボタンの列(質問・飛ばす・
            // 答え・撮る)の高さに入って切れた(2026-11-19 の画面の確かめ)。図は右にボタンの列の幅を空ける。
            if let figure = TimelineFigure(card.payload["figure"]) {
                TimelineFigureView(figure: figure, compact: compact, maxHeight: figureMaxHeight)
                    .padding(.trailing, figureTrailing)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measuredFigure = $0 }
            }
            if !compact, let previous = card.chain?["previous"]?.stringValue, !previous.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: TimelineSymbol.past).font(.system(size: 12, weight: .semibold))
                    Text("前は").font(Typography.sans(size: 13, weight: .medium))
                    TimelineRichText(text: TimelinePlainMath.inlineConditions(previous), size: 13, color: Theme.secondaryText)
                }
                .foregroundStyle(Theme.secondaryText)
                .accessibilityIdentifier("timeline-previous")
            }
            if !compact, card.kind == "solve" {
                if card.level >= 3, card.skills.count > 1 { TimelineProcedureList(card: card, store: store) }
                if sizeClass != .compact {
                Label(pageNumber.map { "紙に (\($0)) と書いて解く" } ?? (selfGrades ? "解いたら答えを見る" : (card.level <= 1 || card.origin == "rapid" ? "答えだけでOK" : (card.level >= 3 ? "途中まででOK" : "書いて撮る"))), systemImage: TimelineSymbol.pencil)
                    .font(Typography.sans(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measuredTotal = $0 }
        .opacity(compact ? 0.55 : 1)
    }

    @ViewBuilder
    private var chips: some View {
        HStack(spacing: 8) {
            if let pageNumber {
                TimelineChip(text: "(\(pageNumber))", tinted: true)
                    .monospacedDigit()
                    .layoutPriority(1)
                    .accessibilityLabel("このページの \(pageNumber) 問目")
                    .accessibilityIdentifier("timeline-page-number")
            }
            if store.isReviewProblem(card) {
                TimelineChip(text: "復習", reviewAccent: true, symbol: "arrow.counterclockwise", tinted: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("復習")
                    .accessibilityIdentifier("timeline-review-chip")
                    .layoutPriority(1)
            }
            if pageNumber != nil || store.isReviewProblem(card) {
                let unit = store.unitChip(for: card) ?? card.typeName
                TimelineChip(text: unit, tinted: true)
                    .accessibilityLabel(unit.replacingOccurrences(of: "・", with: "、"))
                    .accessibilityIdentifier("timeline-unit-chip")
            } else {
                additionalChips
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var additionalChips: some View {
            if let returnedFrom {
                TimelineChip(text: "前のページの (\(returnedFrom))", symbol: TimelineSymbol.past, tinted: true)
                    .monospacedDigit()
                    .accessibilityIdentifier("timeline-page-returned")
            } else if store.badge == .resume, store.currentID == card.id {
                TimelineChip(text: "昨日", symbol: TimelineSymbol.past, tinted: true)
            } else if let chain, chain.position > 1 {
                // 続きの何問目かは、このチップの中に入れる(前は右に 3 本線と「3 / 3」を別に出していて、同じことを 2 か所で言っていた)。
                TimelineChip(text: "続き \(chain.position) / \(chain.total)", symbol: TimelineSymbol.chain, tinted: true)
                    .monospacedDigit()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("続きの \(chain.position) 問目、全 \(chain.total) 問")
                    .accessibilityIdentifier("timeline-chain-bar")
            } else if card.origin == "easier" {
                TimelineChip(text: "一段戻す", symbol: TimelineSymbol.back, tinted: true)
            } else if card.origin == "variant" {
                TimelineChip(text: "数値を変えて", symbol: TimelineSymbol.variant, tinted: true)
            } else if let unit = store.unitChip(for: card) {
                TimelineChip(text: unit, tinted: true)
                    .accessibilityLabel(unit.replacingOccurrences(of: "・", with: "、"))
                    .accessibilityIdentifier("timeline-unit-chip")
            }
            if card.level <= 1 || card.origin == "rapid" || card.origin == "history" {
                TimelineChip(text: "\(card.estimatedSeconds)秒", symbol: TimelineSymbol.clock)
            }
            if let number = TimelineCards.Kind(rawValue: card.kind)?.number {
                TimelineChip(text: TimelineCards.Kind(rawValue: card.kind)?.title, symbol: nil).accessibilityLabel("カード \(number)")
            }
    }
}

extension TimelineProblemView {
    /// `TimelineCards.problemLine` が作った「問題文 + 半角空白 + `$式$`」を、問題文と式に分ける。式を文の末尾に埋め込んだままだと
    /// 小さく窮屈になるので、式は問題文の下に1行で出す。末尾が式でなければ、全部を問題文として返す。
    nonisolated static func split(_ line: String) -> (text: String, math: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("$"), !trimmed.hasSuffix("$$") else { return (trimmed, "") }
        let body = trimmed.dropLast()
        guard let open = body.lastIndex(of: "$") else { return (trimmed, "") }
        let math = String(body[body.index(after: open)...]).trimmingCharacters(in: .whitespaces)
        let text = String(body[..<open])
        // 文の途中の式(`$x$ の値を…`)ではなく、文の後ろに空白を挟んで足した式だけを分ける。
        guard !math.isEmpty, text.isEmpty || text.last == " " else { return (trimmed, "") }
        let rest = text.trimmingCharacters(in: .whitespaces)
        // 残りの文に開いたままの `$` があれば、分けると式が壊れる。
        guard rest.filter({ $0 == "$" }).count % 2 == 0 else { return (trimmed, "") }
        return (rest, math)
    }
}

/// 難しそうな問題に並べる、使う手順。今日もう解いた手順は ○ の数、新しい手順だけ縁取り。
struct TimelineProcedureList: View {
    let card: TimelineCardRecord
    let store: TimelineStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(card.skills, id: \.self) { skill in
                if store.isNewSkill(skill) {
                    Button { store.openHowto() } label: {
                        HStack {
                            Text(store.skillName(skill)).font(Typography.sans(size: 15, weight: .bold))
                            Spacer()
                            Label("見る", systemImage: TimelineSymbol.new).font(Typography.sans(size: 13, weight: .bold))
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(Theme.primaryText)
                        .padding(.horizontal, 16).padding(.vertical, 11)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.accentColor, lineWidth: 1.2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("timeline-howto-open")
                    // 書く面の上にあっても押せるようにする。
                    .timelineInkPassThrough()
                } else {
                    // 名前だけの札(前は右に、今日正解した回数の ○ を並べていた。上の帯の点と同じスキルの進みを、別の数え方で
                    // 出していたので外した)。押せないので、幅は名前に合わせる。
                    Text(store.skillName(skill)).font(Typography.sans(size: 15, weight: .medium))
                    .foregroundStyle(Theme.primaryText)
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(Theme.hairline, in: Capsule())
                }
            }
        }
        .frame(maxWidth: 300, alignment: .leading)
    }
}

/// 新しい手順のときだけの「やり方の確認」(画面 5)。できる手順は1行にたたみ、新しい手順は図で見せる。
struct TimelineHowtoView: View {
    let card: TimelineCardRecord
    let store: TimelineStore
    let onAsk: () -> Void

    private var cases: [LedgerJSON] { card.payload["howto"]?["diagram"]?["cases"]?.arrayValue ?? [] }
    private var steps: [String] { card.payload["steps"]?.arrayValue?.compactMap(\.stringValue) ?? [] }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                TimelineChip(text: "確認", symbol: TimelineSymbol.book, tinted: true)
                ZStack {
                    Image(systemName: TimelineSymbol.camera)
                    Rectangle().frame(width: 22, height: 2).rotationEffect(.degrees(-35))
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Theme.hairline, in: Capsule())
                .accessibilityLabel("撮らなくてよい")
            }
            if !card.math.isEmpty { TimelineMath(latex: card.math, size: 22) }
            if !card.question.isEmpty || card.math.isEmpty {
                let question = TimelinePlainMath.inlineConditions(card.question.isEmpty ? card.prompt : card.question)
                TimelineRichText(text: TimelineLineGlue.apply(question), size: 17, weight: .bold)
            }
            ForEach(Array(card.skills.enumerated()), id: \.offset) { index, skill in
                if store.isNewSkill(skill) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("\(index + 1)").font(Typography.ordinal).foregroundStyle(Theme.secondaryText)
                            Text(store.skillName(skill)).font(Typography.sans(size: 17, weight: .bold))
                            Spacer()
                            Label("新しい", systemImage: TimelineSymbol.new).font(Typography.sans(size: 13, weight: .bold))
                        }
                        if cases.isEmpty {
                            TimelineRichText(text: card.payload["howto"]?["note"]?.stringValue ?? steps.joined(separator: "\n"), size: 15, color: Theme.secondaryText)
                        } else {
                            HStack(alignment: .top, spacing: 8) {
                                ForEach(Array(cases.enumerated()), id: \.offset) { _, item in
                                    VStack(spacing: 6) {
                                        TimelineRangeDiagram(position: item["position"]?.stringValue ?? "straddle", minAt: item["min_at"]?.stringValue ?? "vertex")
                                        Text(item["label"]?.stringValue ?? "").font(Typography.sans(size: 13, weight: .medium)).multilineTextAlignment(.center)
                                    }
                                }
                            }
                            HStack(spacing: 6) {
                                Circle().fill(Theme.primaryText).frame(width: 9, height: 9)
                                Text("が最小").font(Typography.sans(size: 13, weight: .medium))
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(16)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Theme.accentColor, lineWidth: 1.2))
                } else {
                    HStack {
                        Text("\(index + 1)").font(Typography.ordinal).foregroundStyle(Theme.secondaryText)
                        Text(store.skillName(skill)).font(Typography.sans(size: 15, weight: .medium))
                        Spacer()
                        TimelineMark(correct: true)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Theme.hairline, in: Capsule())
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            // 小さい画面では手順だけをスクロールし、次に進む操作は常に押せる位置に置く。
            ScrollView {
                explanation.frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("timeline-howto-steps")
            HStack(spacing: 12) {
                Button { Task { await store.solveSameForm() } } label: {
                    Label("同じ形を 1 問解く", systemImage: TimelineSymbol.next)
                        .font(Typography.sans(size: 16, weight: .bold))
                        .frame(maxWidth: .infinity).padding(.vertical, 16)
                        .foregroundStyle(Theme.onAccent)
                        .background(Theme.accentColor, in: Capsule())
                }
                .accessibilityIdentifier("timeline-howto-solve")
                Button(action: onAsk) {
                    Label("質問", systemImage: TimelineSymbol.ask)
                        .font(Typography.sans(size: 16, weight: .bold))
                        .padding(.horizontal, 20).padding(.vertical, 16)
                        .foregroundStyle(Theme.primaryText)
                        .background { StruisSecondaryCapsule() }
                }
            }
            .buttonStyle(.plain)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-howto")
    }
}

/// 結果の画面(画面 2・6・9)。問題は薄く小さくして上に残し、区切り線の下に正誤と秒数、答え。
struct TimelineResultView: View {
    let card: TimelineCardRecord
    let attempt: TimelineAttemptRecord
    let store: TimelineStore

    @Environment(\.timelineHidesResultMark) private var hidesMark
    private var correct: Bool { attempt.verdict == "correct" }
    /// 答えは合うが途中に誤り。
    private var partial: Bool { attempt.grade == "partial" }
    private var checkpoints: [LedgerJSON] { attempt.checkpointResults.arrayValue?.filter { $0["text"] != nil } ?? [] }
    private var title: String { correct ? "正解" : partial ? "途中に誤り" : "誤答" }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            TimelineProblemView(card: card, store: store, compact: true)
            Divider()
            HStack(spacing: 10) {
                // 送った後は、採点中のカプセルから出たしずくがここへ流れて ○ になる(× はしずくが沈んでから描く)。着くまでは隠す。
                TimelineMark(correct: correct, size: 22)
                    .timelineLiquidMark()
                    .opacity(hidesMark ? 0 : 1)
                    .scaleEffect(hidesMark && !correct ? 0.5 : 1)
                    .animation(correct ? nil : .spring(duration: 0.3, bounce: 0.35), value: hidesMark)
                    // ○ の線は円の輪郭の上に描くので、太さの半分が枠の外に出る。結果の列(ScrollView)の左端に接していて、
                    // はみ出た分が切れていた(2026-11-14)。しずくが着く場所は印の枠で測るので、余白はその外に足す。
                    .padding(.leading, 2)
                Text(title).font(Typography.sans(size: 24, weight: .bold))
                Text("\(Int(attempt.seconds.rounded()))秒").font(Typography.sans(size: 15, weight: .medium)).foregroundStyle(Theme.secondaryText)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(correct ? "timeline-result-correct" : partial ? "timeline-result-partial" : "timeline-result-wrong")
            if partial {
                Text("答えは合っていますが、途中に誤りがあります。")
                    .font(Typography.sans(size: 14, weight: .medium)).foregroundStyle(Theme.secondaryText)
            }
            if attempt.keySuspect {
                Text("この問題の答えが間違っていました。正解にしました。")
                    .font(Typography.sans(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText)
            }
            if TimelineCards.Kind(rawValue: card.kind)?.needsReading ?? false {
                answers
            } else if !correct, let shown = TimelineCards.shownAnswers(card, chosen: attempt.checkpointResults.arrayValue?.first) {
                // 選ぶ・並べる・仕分けるカード(端末の中で採点する)も、間違えた時は選んだ答えと正しい答えを出す。
                VStack(alignment: .leading, spacing: 10) {
                    if let learner: String = shown.learner {
                        labeled("あなたの答え", learner, size: 16, plainMath: false).accessibilityIdentifier("timeline-learner-answer")
                    }
                    labeled("正しい答え", shown.correct, size: 16, plainMath: false).accessibilityIdentifier("timeline-answer-key")
                }
            }
            if !correct, !solution.isEmpty {
                // 端末の中で採点するカードは採点のコメントが無いので、出題の時に作ってある解き方をそのまま出す(「解説」を押さなくても理由が分かる)。
                VStack(alignment: .leading, spacing: 6) {
                    Text("解き方").font(Typography.sans(size: 12, weight: .bold)).foregroundStyle(Theme.secondaryText)
                    ForEach(Array(solution.enumerated()), id: \.offset) { _, line in
                        TimelineRichText(text: line, size: 15)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("timeline-solution")
            }
            if !correct, !checkpoints.isEmpty {
                // どの場合が抜けたか(前の版の採点。書けた場合に ○、抜けた場合に ×。地の色も変える)。
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(Array(checkpoints.enumerated()), id: \.offset) { _, item in
                        let ok = item["result"]?.stringValue == "correct"
                        HStack(alignment: .top, spacing: 8) {
                            TimelineMark(correct: ok)
                            TimelineRichText(text: item["text"]?.stringValue ?? "", size: 13)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(ok ? Theme.growthColor.opacity(0.10) : Theme.regressColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("timeline-checkpoints")
            }
            if !attempt.feedback.isEmpty {
                TimelineRichText(text: attempt.feedback, size: 15, color: Theme.secondaryText)
                    .accessibilityIdentifier("timeline-comment")
            }
            if let dispute = attempt.dispute, !dispute.isEmpty {
                Label(attempt.reviewedAt == nil ? "見直しを頼みました。" : "見直しました。", systemImage: TimelineSymbol.ask)
                    .font(Typography.sans(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText)
                    .accessibilityIdentifier("timeline-dispute-sent")
            }
            if let predicted = prediction {
                HStack(spacing: 6) {
                    Text("予想").font(Typography.sans(size: 13, weight: .bold))
                    TimelineMark(correct: predicted)
                }
            }
            if let text = store.revealText { reveal(text) }
        }
    }

    /// 選ぶ・仕分けるカードを間違えた時に出す解き方(無ければ空)。
    private var solution: [String] { TimelineCards.solutionSteps(card) }

    /// 「あなたの答え」と「正しい答え」をラベル付きで並べる(正解の時は答えだけ)。
    @ViewBuilder
    private var answers: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !correct, !attempt.learnerAnswer.isEmpty {
                labeled("あなたの答え", attempt.learnerAnswer).accessibilityIdentifier("timeline-learner-answer")
            }
            if !card.answerKey.isEmpty {
                labeled(correct ? "答え" : "正しい答え", card.answerKey).accessibilityIdentifier("timeline-answer-key")
            }
        }
    }

    private func labeled(_ label: String, _ value: String, size: CGFloat = 18, plainMath: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Typography.sans(size: 12, weight: .bold)).foregroundStyle(Theme.secondaryText)
            TimelineRichText(text: value, size: size, weight: .bold, plainMath: plainMath)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.hairline.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }

    /// 08 解く前に予想: 解いた後に、予想と答え合わせ。
    private var prediction: Bool? {
        guard card.kind == "solve" else { return nil }
        let predicts = store.machine.cards.values.filter { $0.kind == "predict" && $0.payload["base_card_id"]?.stringValue == card.id }
        guard let predict = predicts.first, let answer = store.machine.attempts(cardID: predict.id).last else { return nil }
        return answer.verdict == "correct"
    }

    /// 解き終わったら、難しさを明かす: 角帽と、モデルがこの生徒の目標に合わせて書いた言葉、単元の進み(ゴールが近いときだけ「あと 1」)。
    private func reveal(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: TimelineSymbol.exam).font(.system(size: 26, weight: .semibold)).foregroundStyle(Theme.accentColor)
                TimelineRichText(text: text, size: 18, weight: .bold)
            }
            if let progress = store.unitProgress(for: card) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(progress.title).font(Typography.sans(size: 13, weight: .medium))
                        Spacer()
                        Text("\(progress.passed) / \(progress.total)").font(Typography.sans(size: 13, weight: .bold)).monospacedDigit()
                    }
                    ProgressView(value: Double(progress.passed), total: Double(max(1, progress.total))).tint(Theme.accentColor)
                    if progress.total - progress.passed == 1 {
                        Label("あと 1", systemImage: TimelineSymbol.stairs).font(Typography.sans(size: 13, weight: .bold))
                    }
                }
            }
        }
        .padding(16)
        .background(Theme.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-reveal")
    }
}

/// 10 種のうち、端末の中で採点するカード(タップ・ドラッグ・払う)。
struct TimelineInteractiveCard: View {
    let card: TimelineCardRecord
    let store: TimelineStore
    /// 選んだもの・並べた順。カードが変わったら初めに戻す(前のカードの選択を次のカードに残さない)。
    @State private var state = TimelineChoiceState()
    /// 並び替えの一覧の中身の高さ(行の高さは文の長さと数式で変わるので、測った高さに合わせる)。
    @State private var orderListHeight: CGFloat?

    private var kind: TimelineCards.Kind? { TimelineCards.Kind(rawValue: card.kind) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch kind {
            case .order: orderCard
            case .findError: choices(lines: strings("lines"), header: nil)
            case .nextStep:
                ForEach(Array(strings("shown").enumerated()), id: \.offset) { _, line in
                    TimelineRichText(text: line, size: 16, color: Theme.secondaryText)
                }
                choices(lines: strings("options"), header: nil)
            case .compare: compareCard
            case .reason, .predict: choices(lines: strings("options"), header: nil)
            case .ask:
                // 見直しが生徒に選ばせる問い(正誤は無い)。
                choices(lines: strings("options"), header: nil) { index in await store.respond(choice: index) }
            case .notice:
                Button { Task { await store.respond(choice: nil) } } label: {
                    Label("次へ", systemImage: TimelineSymbol.next)
                        .font(Typography.sans(size: 16, weight: .bold))
                        .padding(.horizontal, 22).padding(.vertical, 13)
                        .foregroundStyle(Theme.onAccent)
                        .background(Theme.accentColor, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline-notice-next")
            case .sort: sortCard
            case .graphMatch: graphCard
            default: EmptyView()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-card-\(card.kind)")
        .onChange(of: card.id, initial: true) { state.follow(card) }
    }

    private func strings(_ key: String) -> [String] { card.payload[key]?.arrayValue?.compactMap(\.stringValue) ?? [] }

    private func choices(lines: [String], header: String?, onChoose: ((Int) async -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Button {
                    state.chosen = index
                    Task {
                        if let onChoose { await onChoose(index) } else { await store.answer(.number(Double(index))) }
                    }
                } label: {
                    TimelineRichText(text: line, size: 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 13)
                        .foregroundStyle(Theme.primaryText)
                        .background(state.chosen == index ? Theme.accentColor.opacity(0.18) : Theme.card, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(state.chosen == index ? Theme.accentColor : Theme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(state.chosen != nil)
                .accessibilityIdentifier("timeline-choice-\(index)")
            }
        }
    }

    /// 01 手順の並び替え(指でドラッグ)。
    private var orderCard: some View {
        let steps = strings("steps")
        return VStack(alignment: .leading, spacing: 10) {
            List {
                ForEach(state.order, id: \.self) { index in
                    TimelineRichText(text: steps.indices.contains(index) ? steps[index] : "", size: 15)
                        .listRowBackground(Theme.card)
                }
                .onMove { from, to in state.order.move(fromOffsets: from, toOffset: to) }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            // 行の高さを決め打ちすると、2〜3行の手順や分数の入った手順で一覧の上下が切れる。中身の高さを測って合わせる。
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
            } action: { _, height in
                if height > 0 { orderListHeight = height }
            }
            .frame(height: orderListHeight ?? CGFloat(max(1, steps.count)) * 52)
            .accessibilityIdentifier("timeline-order-list")
            Button("この順で決める") {
                Task { await store.answer(.array(state.order.map { .number(Double($0)) })) }
            }
            .struisPrimaryButton()
            .accessibilityIdentifier("timeline-order-submit")
        }
    }

    /// 03 2つの解き方を比べる。
    private var compareCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(["a", "b"], id: \.self) { side in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.payload["\(side)_title"]?.stringValue ?? "").font(Typography.sans(size: 12, weight: .bold))
                        ForEach(strings("\(side)_lines"), id: \.self) { TimelineRichText(text: $0, size: 14) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            choices(lines: strings("options"), header: nil)
        }
    }

    /// 07 左右に仕分け(左右に払う)。
    private var sortCard: some View {
        let items = card.payload["items"]?.arrayValue ?? []
        let index = state.sorted.count
        return VStack(spacing: 16) {
            if index < items.count {
                TimelineRichText(text: items[index]["text"]?.stringValue ?? "", size: 26)
                    .frame(width: 240, height: 140)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
                    .shadow(color: .black.opacity(0.08), radius: 10, y: 6)
                    .rotationEffect(.degrees(Double(state.sortOffset / 20)))
                    .offset(x: state.sortOffset)
                    .gesture(DragGesture().onChanged { state.sortOffset = $0.translation.width }.onEnded { value in
                        if abs(value.translation.width) > 80 { place(value.translation.width > 0, count: items.count) }
                        withAnimation { state.sortOffset = 0 }
                    })
                    .accessibilityIdentifier("timeline-sort-item")
                HStack {
                    Button { place(false, count: items.count) } label: { Label(card.payload["left_label"]?.stringValue ?? "左", systemImage: "arrow.left") }
                        .accessibilityIdentifier("timeline-sort-left")
                    Spacer()
                    Button { place(true, count: items.count) } label: { Label(card.payload["right_label"]?.stringValue ?? "右", systemImage: "arrow.right").labelStyle(TrailingIconLabelStyle()) }
                        .accessibilityIdentifier("timeline-sort-right")
                }
                .font(Typography.sans(size: 15, weight: .bold))
                .foregroundStyle(Theme.primaryText)
                Text("\(index + 1) / \(items.count)").font(Typography.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func place(_ right: Bool, count: Int) {
        state.sorted.append(right)
        if state.sorted.count == count { Task { await store.answer(.array(state.sorted.map(LedgerJSON.bool))) } }
    }

    /// 06 グラフと式を結ぶ(グラフを押してから式を押す)。
    private var graphCard: some View {
        let exprs = strings("exprs")
        let graphs = card.payload["graph_order"]?.arrayValue?.compactMap(\.intValue) ?? []
        let window = TimelineCards.PlotWindow(card.payload["plot"]) ?? TimelineCards.plotWindow(exprs)
        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                ForEach(Array(graphs.enumerated()), id: \.offset) { slot, expression in
                    Button { state.pickedGraph = slot } label: {
                        VStack {
                            TimelineFunctionPlot(expression: exprs.indices.contains(expression) ? exprs[expression] : "", highlighted: state.pickedGraph == slot, window: window)
                            Text(state.pairs[slot].map { "式 \($0 + 1)" } ?? "?").font(Typography.caption)
                        }
                        .padding(6)
                        .background(state.pickedGraph == slot ? Theme.accentColor.opacity(0.12) : Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("timeline-graph-\(slot)")
                }
            }
            ForEach(Array(exprs.enumerated()), id: \.offset) { index, expression in
                Button {
                    guard let slot = state.pickedGraph else { return }
                    state.pairs[slot] = index
                    state.pickedGraph = nil
                    if state.pairs.count == graphs.count { Task { await store.answer(.array((0..<graphs.count).map { .number(Double(state.pairs[$0] ?? -1)) })) } }
                } label: {
                    Text("式 \(index + 1):  y = \(expression)")
                        .font(Typography.sans(size: 15, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline-expr-\(index)")
            }
        }
    }
}

/// 端末の中で採点するカードの、選んだもの・並べた順。どのカードの分かを持ち、別のカードでは初めに戻す。
nonisolated struct TimelineChoiceState: Equatable {
    var cardID: String?
    var order: [Int] = []
    var sorted: [Bool] = []
    var sortOffset: CGFloat = 0
    var pairs: [Int: Int] = [:]
    var pickedGraph: Int?
    var chosen: Int?

    init() {}

    init(card: TimelineCardRecord) {
        cardID = card.id
        order = card.payload["shuffled"]?.arrayValue?.compactMap(\.intValue) ?? []
    }

    /// 出ているカードに合わせる。別のカードなら初めに戻す。
    mutating func follow(_ card: TimelineCardRecord) {
        if cardID != card.id { self = TimelineChoiceState(card: card) }
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
    }
}

/// 04 1行だけ穴埋め・09 逆に作る(指で書いて送る)。
struct TimelineWritingPrompt: View {
    let card: TimelineCardRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if card.kind == "fill_line" {
                let lines = card.payload["lines"]?.arrayValue?.compactMap(\.stringValue) ?? []
                let hidden = card.payload["hidden"]?.intValue ?? -1
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    if index == hidden {
                        RoundedRectangle(cornerRadius: 10).fill(Theme.accentColor.opacity(0.14)).frame(height: 40)
                            .overlay(Text("?").font(Typography.sans(size: 17, weight: .bold)))
                    } else {
                        TimelineRichText(text: line, size: 17)
                    }
                }
            } else if let note = card.payload["note"]?.stringValue {
                Text(note).font(Typography.sans(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText)
            }
        }
    }
}
