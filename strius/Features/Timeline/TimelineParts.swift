import Foundation
import os
import PencilKit
import SwiftUI

private let inkLog = Logger(subsystem: "com.digiloglab.strius", category: "timeline")

/// タイムラインの周りの情報は、文字より記号で出す。記号の意味は1つに固定する(Issue #46 の対応表)。
enum TimelineSymbol {
    /// さっきの続き
    static let chain = "link"
    /// 前に解いた(昨日・5日前など)
    static let past = "arrow.counterclockwise"
    /// 目安の時間
    static let clock = "timer"
    /// 余白に指で書ける
    static let pencil = "pencil"
    /// 新しい手順
    static let new = "sparkle"
    /// 入試の形
    static let exam = "graduationcap"
    /// 次の段まで
    static let stairs = "stairs"
    /// やり方の確認
    static let book = "book.closed"
    /// 速攻
    static let bolt = "bolt"
    /// 自己ベスト
    static let trophy = "trophy"
    /// さわるだけ
    static let hand = "hand.point.up"
    static let units = "book"
    static let ask = "bubble.left"
    static let skip = "arrow.down"
    static let camera = "camera"
    static let send = "arrow.up"
    /// 答えを見る(自分で丸付け)
    static let answer = "eye"
    static let next = "arrow.down"
    static let explain = "text.book.closed"
    /// 一段戻す(やさしくした問題)。↺(前に解いた)とは別の記号にする。
    static let back = "arrow.turn.left.down"
    /// 数値だけ変えた同じ形の問題
    static let variant = "arrow.left.arrow.right"
    /// 書いた線を1つ戻す・全部消す(iPad の右上の書く道具。ペンと消しゴムの持ち替えも)
    static let undo = "arrow.uturn.backward"
    static let clear = "trash"
    static let eraser = "eraser"
    static let pen = "pencil.tip"
}

/// iPad の並び(紙は画面全体、問題は紙の上に浮かぶパネル。書く道具は右上、質問は右に開く)。iPad で横幅が広い時だけ使う。
/// iPhone と、Split View で狭くした iPad は `.compact`(今の並び)のまま。
enum TimelineLayout: Equatable {
    case compact
    /// iPad 横向き: 問題は左に浮かぶパネル、下の帯はパネルの下だけ。
    case padLandscape
    /// iPad 縦向き: 問題は横向きと同じ幅のパネル、下の帯もパネルと同じ幅(#176。帯は 2026-12-05 に全幅をやめた)。
    case padPortrait

    /// 画面全体(右に開いた質問の欄も含む)の大きさから決める。欄を開いてタイムラインが細くなっても、横向きのまま。
    @MainActor
    static func resolve(sizeClass: UserInterfaceSizeClass?, size: CGSize) -> TimelineLayout {
        guard isPad(sizeClass) else { return .compact }
        return size.width > size.height ? .padLandscape : .padPortrait
    }

    @MainActor
    static func isPad(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
        sizeClass == .regular && UIDevice.current.userInterfaceIdiom == .pad
    }

    var isPad: Bool { self != .compact }

    /// 横向きの問題の列(左 40pt・幅 384pt)と、その下の帯(左 16pt・幅 432pt)。
    static let columnLeading: CGFloat = 40
    static let columnWidth: CGFloat = 384
    static let stripLeading: CGFloat = 16
    static let stripWidth: CGFloat = 432
    /// 問題のパネル(#176): 左 16pt・幅 432pt で、横向きの下の帯と左右の端を揃える。中は左右 24pt 空けるので、問題文の幅は
    /// 前の問題の列と同じ 384pt(条件ごとの改行が同じ幅で決まる)。高さだけが変わり、横幅は縦向きでも変えない。
    static let panelLeading: CGFloat = 16
    static let panelWidth: CGFloat = 432
    static let panelInset: CGFloat = 24
    /// 畳んだ時の帯の高さ(つまみと、太字の問いの 1 行)。
    static let panelCollapsedHeight: CGFloat = 68
    static let panelCorner: CGFloat = 28
    /// 右に開く質問の欄の幅。
    static let questionPanelWidth: CGFloat = 380
    /// iPad の「送る」の大きさ。
    static let sendDiameter: CGFloat = 64
    /// 小さい丸いボタン(質問・飛ばす・解説・撮る)の直径と、印の大きさ。
    static let buttonDiameter: CGFloat = 52
    static let buttonSymbolSize: CGFloat = 20
    /// iPhone の銅色の丸いボタン(答え・撮る・次へ・採点中)の直径。前は 72pt で、同じ列の 52pt のボタンと並ぶと大きすぎた。
    /// 検討中: `-timeline-prominent-diameter 60` のように渡すと、その大きさで出す(44〜80。渡さなければ今まで通り 72)。
    static var prominentDiameter: CGFloat {
        let value: Double = UserDefaults.standard.double(forKey: "timeline-prominent-diameter")
        return value >= 44 && value <= 80 ? CGFloat(value) : 72
    }
    /// 銅色の丸いボタンの印の大きさ(丸の大きさに合わせる。52pt の丸では、小さいボタンと同じ 20pt)。
    static func prominentSymbolSize(_ diameter: CGFloat) -> CGFloat {
        diameter >= 70 ? 26 : (diameter >= 58 ? 23 : buttonSymbolSize)
    }
}

/// ○ ×(正誤。色だけに頼らない)。
struct TimelineMark: View {
    let correct: Bool
    var size: CGFloat = 12

    var body: some View {
        Group {
            if correct {
                Circle().stroke(Theme.growthColor, lineWidth: max(1.5, size / 7)).frame(width: size, height: size)
            } else {
                Image(systemName: "xmark").font(.system(size: size, weight: .bold)).foregroundStyle(Theme.regressColor)
            }
        }
        .accessibilityLabel(correct ? "正解" : "誤答")
    }
}

/// 上の段のチップ(単元・時計・鎖・↺)。
struct TimelineChip: View {
    let text: String?
    var reviewAccent = false
    var symbol: String? = nil
    var tinted = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // 一度スクロールに移ったら、指が戻っても離すまでは拡大しない。
    private enum Press { case idle, down, cancelled }
    @GestureState private var press = Press.idle

    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)) }
            if let text { Text(text).font(Typography.sans(size: 13, weight: .bold)).lineLimit(1) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .foregroundStyle(Theme.primaryText.opacity(tinted ? 1 : 0.75))
        // ガラス自身の押下による拡大を文字に重ねず、指の追跡と倍率はチップ全体で管理する。
        .background {
            Color.clear
                .glassEffect(.regular.tint(reviewAccent ? Theme.accentColor.opacity(0.22) : nil).interactive(), in: Capsule())
                .allowsHitTesting(false)
        }
        .contentShape(Capsule())
        .timelineInkPassThrough()
        .scaleEffect(!reduceMotion && press == .down ? 1.10 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.58), value: press)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($press) { value, state, _ in
                    guard state != .cancelled else { return }
                    state = hypot(value.translation.width, value.translation.height) > 18 ? .cancelled : .down
                }
        )
    }
}

/// 系列のバー(2 / 3)。
struct TimelineChainBar: View {
    let position: Int
    let total: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...max(1, total), id: \.self) { index in
                Capsule().fill(index <= position ? Theme.accentColor : Theme.hairline).frame(width: 18, height: 4)
            }
            Text("\(position) / \(total)").font(Typography.sans(size: 13, weight: .bold)).foregroundStyle(Theme.secondaryText).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("続きの \(position) 問目、全 \(total) 問")
        .accessibilityIdentifier("timeline-chain-bar")
    }
}

/// 数式(SwiftMath)。読めなければ文字で出す。
struct TimelineMath: View {
    let latex: String
    var size: CGFloat = 34
    /// 前の問題から変えたところ(式の中にあれば銅色の地にする)。
    var changed: String? = nil

    var body: some View {
        // 長い式は小さくして、画面の幅に収める(横にはみ出させない)。
        KaTeXMathText(TimelineMath.highlighting(latex, changed: changed), display: true, foregroundColor: UIColor(Theme.primaryText), fontSize: fitted, fontWeight: 500, placeholderLatex: latex)
            .accessibilityIdentifier("timeline-math")
    }

    /// 変えたところを銅色の地にした式(見つからない・命令の途中を指している時はそのまま)。
    /// SwiftMath は色の命令の中身を捨てるので KaTeX で描く(`NativeMathRenderer.parse`)。KaTeX の `\colorbox` の中は本文の扱いで、
    /// 数式に戻す `$` が要る。`$` が入ると 1 本の式に見なされないので、全体を `$$` で包む。
    static func highlighting(_ latex: String, changed: String?) -> String {
        guard let changed: String = changed?.trimmingCharacters(in: .whitespaces), !changed.isEmpty,
              let range: Range<String.Index> = latex.range(of: changed),
              case .success = NativeMathRenderer.shared.parse(latex.replacingCharacters(in: range, with: "{" + changed + "}")) else { return latex }
        return "$$" + latex.replacingCharacters(in: range, with: "\\colorbox{#E9C8A6}{$\\color{#1F1A17}{" + changed + "}$}") + "$$"
    }

    private var fitted: CGFloat {
        let length = TimelineMath.plain(latex).count
        // 元の大きさより大きくはしない(15〜17 文字の式は、前は計算の上で元より大きくなり、iPad 横向きの問題の列で右が切れた)。
        return length > 14 ? min(size, max(18, size * 14 / CGFloat(length) * 1.25)) : size
    }

    /// 下の帯・選択肢に 1 行で出す、読める文字。
    static func plain(_ latex: String) -> String {
        latex.isEmpty ? "" : MathPlainText.preview("\\(" + latex + "\\)")
    }

    /// 式を `$…$` で囲む(もう囲んであればそのまま)。
    static func wrapped(_ latex: String) -> String {
        latex.isEmpty || latex.contains("$") ? latex : "$" + latex + "$"
    }

    /// 2 択の画面・速攻の結果に出す 1 問: 式があれば式、無ければ問題文。数式として組む(`TimelineRichText` に渡す)。
    static func richLine(_ card: TimelineCardRecord) -> String {
        card.math.isEmpty ? card.prompt : wrapped(card.math)
    }

    /// 「次の1問」: 式と問い。どちらも無ければ問題文。数式として組む(`TimelineRichText` に渡す)。
    static func richPreviewLine(_ card: TimelineCardRecord) -> String {
        let line: String = [wrapped(card.math), card.question].filter { !$0.isEmpty }.joined(separator: "  ")
        return line.isEmpty ? card.prompt : line
    }

    /// 「次の1問」の 1 行: 式と問い(問いの中の `$…$` も読める文字に)。どちらも無ければ問題文。
    static func previewLine(_ card: TimelineCardRecord) -> String {
        let line = [plain(card.math), MathPlainText.preview(card.question)].filter { !$0.isEmpty }.joined(separator: "  ")
        return line.isEmpty ? MathPlainText.preview(card.prompt) : line
    }
}

/// 本文と数式が混ざった文(結果の答え・「前は」・問題文など)。LaTeX を文字のまま出さずに数式として描く。
struct TimelineRichText: View {
    let text: String
    var size: CGFloat = 16
    var weight: Typography.SansFontName = .medium
    var color: Color = Theme.primaryText
    /// 答えの欄: 計算機向けに書かれた式(`pi^2/8+1`・`1/3`)も数式に直して組む。
    var plainMath = false
    var highlightCount = 0

    var body: some View {
        let source = plainMath ? TimelineRichText.answerSource(text) : TimelineRichText.source(text)
        if source.containsCatalogLaTeX {
            KaTeXMathText(source, foregroundColor: UIColor(color), fontSize: size, fontWeight: weight == .bold ? 700 : 500, highlightCount: highlightCount)
                .fixedSize(horizontal: false, vertical: true)
                .allowsHitTesting(false)
        } else {
            Text(source).font(Typography.sans(size: size, weight: weight)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 描く本文。`$…$` で囲んだ文(画面に出す文の書き方)は、そのまま組む。
    ///
    /// 区切りの無い LaTeX は、2026-11-23 より前に `answer_key`・`learner_answer` を区切り無しで書かせていた頃の記録に残っている。
    /// 日本語を含まない式だけの文(`\frac{\pi}{2}+1`)は全体を `$…$` で囲む。日本語の混じった文(`3.825\times10^{4}\,\mathrm{N/C}\ (+x\text{向き})`)は、
    /// どこまでが式かを推測して区切らず、読める文字(`3.825×10⁴ N/C (+x向き)`)にして出す。前は `\` から始まる英数字の塊を
    /// 正規表現で区切っていたが、`/` や `\text{…}` の途中で切れて閉じない `{` を囲み、LaTeX がそのまま出ていた(実機 2026-11-23)。
    static func source(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.containsCatalogLaTeX else { return trimmed }
        let japanese = trimmed.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) }
        let latexLike = trimmed.contains("\\") || trimmed.contains("^") || trimmed.contains("_{")
        if !japanese, latexLike { return "$" + trimmed + "$" }
        if japanese, trimmed.contains("\\") { return MathPlainText.preview("\\(" + trimmed + "\\)") }
        return WorkbookMathSource.withInlineMath(trimmed)
    }

    /// 答えの欄の本文。式だけの答え(日本語を含まない)は、文字で書かれていても数式に直す(`pi` を斜体の p・i にしない)。
    static func answerSource(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 簡単な式は UI の書体の文字のまま(`2a² − 8a + 3`)。分数などを含む時だけ数式に組む。
        // 日本語の混じった答えは、日本語の間の式ごとに(式が行の途中で割れないように)。
        let japanese = trimmed.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
        if japanese, let mixed = TimelinePlainMath.mixed(trimmed) { return mixed }
        if let plain = TimelinePlainMath.simplePlain(trimmed) { return plain }
        if let latex = TimelinePlainMath.latex(trimmed) { return "$" + latex + "$" }
        return source(trimmed)
    }
}

/// 問いの文の、行中の式とその前後の語の間と、日本語の文節の途中では行を折らない(#176)。
///
/// 「点 $B$ に $q_B=-3.0\times10^{-9}\,\mathrm{C}$」が「点 B に」で行を終え、式だけ次の行に送られて、どの値がどの点のものか
/// 読み取りにくかった(2026-11-23 の実機の iPad 横向き)。式の前後の空白を折らない空白(U+00A0)にし、空白を挟まずに続く文字との
/// 間には折らない印(U+2060 WORD JOINER)を入れる。読点・句点・括弧の後や改行の後は、これまでどおり折れる(条件ごとの区切り)。
/// 式そのものは、これまでも途中で折れない(1 つの画像として組む)。
enum TimelineLineGlue {
    private static let noBreakSpace: Character = "\u{00A0}"
    private static let wordJoiner: Character = "\u{2060}"
    /// この文字の前後では、もともと行を折ってよい(糊でつながない)。
    private static let breakable: Set<Character> = [
        " ", "\n", "\t", "\u{00A0}", "\u{2060}", "$",
        "、", "。", "，", "．", ",", ".", ";", ":", "；", "：", "!", "?", "！", "？",
        "(", ")", "（", "）", "「", "」", "『", "』", "[", "]", "【", "】",
    ]

    static func apply(_ text: String) -> String {
        joinMath(joinPhrases(text))
    }

    /// 日本語の文は、文節(自立語と、続く助詞・助動詞)の途中では折らない。前は「次の問い|に答えなさい」「x 軸上の原|点」と
    /// 語の途中で折れていた(2026-11-23 の実機・シミュレータの iPad)。語の切れ目は `CFStringTokenizer` で求め、ひらがなで
    /// 始まる語(助詞・助動詞・送り仮名)は前の語に付ける。続く漢字(「点電荷」)と、数字の後の漢字(「2点」)も付ける。式の中は触らない。
    static func joinPhrases(_ text: String) -> String {
        var out: String = ""
        for (segment, isMath) in segments(text) {
            out += isMath ? segment : joinPhrasesInText(segment)
        }
        return out
    }

    private static func joinPhrasesInText(_ text: String) -> String {
        let string: NSString = text as NSString
        guard string.length > 1 else { return text }
        let tokenizer: CFStringTokenizer = CFStringTokenizerCreate(nil, string as CFString, CFRange(location: 0, length: string.length),
                                                                   kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja") as CFLocale)
        var starts: Set<Int> = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != CFStringTokenizerTokenType(rawValue: 0) {
            starts.insert(CFStringTokenizerGetCurrentTokenRange(tokenizer).location)
        }
        var out: String = ""
        var offset: Int = 0
        var previous: Character?
        for character in text {
            if let previous, !allowsBreak(previous, character, atWordStart: starts.contains(offset)) {
                out.append(wordJoiner)
            }
            out.append(character)
            previous = character
            offset += character.utf16.count
        }
        return out
    }

    private static func allowsBreak(_ previous: Character, _ next: Character, atWordStart: Bool) -> Bool {
        if previous.isWhitespace || next.isWhitespace || previous == wordJoiner || next == wordJoiner { return true }
        guard isJapanese(previous) || isJapanese(next) else { return true }
        // 句読点・括弧の前後は、これまでどおり(行頭・行末の禁則は文字組みが守る)。
        if breakable.contains(previous) || breakable.contains(next) { return true }
        if !atWordStart { return false }
        if isHiragana(next) { return false }
        // 漢字が続く所(「点電荷」「運動方程式」)は、辞書が語を分けても 1 つの語として扱う。
        if isKanji(previous), isKanji(next) { return false }
        if let ascii = previous.asciiValue, (48...57).contains(ascii) || (65...90).contains(ascii) || (97...122).contains(ascii) { return false }
        return true
    }

    private static func isHiragana(_ character: Character) -> Bool {
        character.unicodeScalars.first.map { (0x3040...0x309F).contains($0.value) } ?? false
    }

    private static func isKanji(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return (0x3400...0x4DBF).contains(value) || (0x4E00...0x9FFF).contains(value) || value == 0x3005
    }

    private static func isJapanese(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(value) || (0x3400...0x4DBF).contains(value) || (0x4E00...0x9FFF).contains(value)
            || value == 0x3005 || (0xFF66...0xFF9F).contains(value)
    }

    /// 文を、式(`$…$`・`$$…$$`)とそれ以外に分ける。
    private static func segments(_ text: String) -> [(String, Bool)] {
        let chars: [Character] = Array(text)
        var parts: [(String, Bool)] = []
        var last: Int = 0
        for span in mathSpans(chars, includingDisplay: true) {
            if span.open > last { parts.append((String(chars[last..<span.open]), false)) }
            parts.append((String(chars[span.open...span.close]), true))
            last = span.close + 1
        }
        if last < chars.count { parts.append((String(chars[last...]), false)) }
        return parts
    }

    static func joinMath(_ text: String) -> String {
        var chars: [Character] = Array(text)
        let spans: [(open: Int, close: Int)] = mathSpans(chars, includingDisplay: false)
        guard !spans.isEmpty else { return text }
        // 後ろの式から順に直す(前の式の位置がずれないように)。1 つの式では、閉じる側を先に直す。
        for span in spans.reversed() {
            let after: Int = span.close + 1
            if after < chars.count {
                // 「式の変数 + の + 名詞」は、助詞の直後でも行を折らない。
                let particle = chars[after] == " " ? after + 1 : after
                if particle + 1 < chars.count, chars[particle] == "の", isKanji(chars[particle + 1]) {
                    chars.insert(wordJoiner, at: particle + 1)
                }
                if chars[after] == " ", after + 1 < chars.count, !breakable.contains(chars[after + 1]) {
                    chars[after] = noBreakSpace
                } else if !breakable.contains(chars[after]) {
                    chars.insert(wordJoiner, at: after)
                }
            }
            let before: Int = span.open - 1
            if before >= 0 {
                if chars[before] == " ", before - 1 >= 0, !breakable.contains(chars[before - 1]) {
                    chars[before] = noBreakSpace
                } else if !breakable.contains(chars[before]) {
                    chars.insert(wordJoiner, at: span.open)
                }
            }
        }
        return String(chars)
    }

    /// 式 `$…$` の開き・閉じの位置。`$$…$$`(独立した行の式)は `includingDisplay` の時だけ(閉じの位置は 2 つ目の `$`)。
    /// `\$` は数えない。
    private static func mathSpans(_ chars: [Character], includingDisplay: Bool) -> [(open: Int, close: Int)] {
        var spans: [(open: Int, close: Int)] = []
        var i: Int = 0
        func isDollar(_ index: Int) -> Bool { chars[index] == "$" && (index == 0 || chars[index - 1] != "\\") }
        while i < chars.count {
            guard isDollar(i) else { i += 1; continue }
            if i + 1 < chars.count, chars[i + 1] == "$" {
                var j: Int = i + 2
                while j + 1 < chars.count, !(isDollar(j) && chars[j + 1] == "$") { j += 1 }
                if includingDisplay { spans.append((i, min(j + 1, chars.count - 1))) }
                i = j + 2
                continue
            }
            var j: Int = i + 1
            while j < chars.count, !isDollar(j) { j += 1 }
            guard j < chars.count else { break }
            spans.append((i, j))
            i = j + 1
        }
        return spans
    }
}

/// 問いの文。前の問題から変えたところ(例: 範囲の a)は銅色の地にする。
struct TimelineQuestionText: View {
    let text: String
    var changed: String?
    var size: CGFloat = 20

    var body: some View {
        let condition = TimelinePlainMath.conditions(text, changed: changed)
        if condition.source.containsCatalogLaTeX {
            // 行中の数式は画像 1 枚。変更を含む先頭の条件式だけに既存の強調を付ける。
            TimelineRichText(text: TimelineLineGlue.apply(condition.source), size: size, weight: .bold,
                             highlightCount: condition.highlightFirst ? 1 : 0)
                .accessibilityIdentifier("timeline-question")
        } else {
            // 文節の途中で折らない(#176)。変えたところに色を付ける時は、元の文で探すので付けない。
            Text(Typography.punctuationKept((changed ?? "").isEmpty ? AttributedString(TimelineLineGlue.apply(text)) : attributed, size: size, weight: .bold))
                .font(Typography.sans(size: size, weight: .bold))
                .foregroundStyle(Theme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("timeline-question")
        }
    }

    private var attributed: AttributedString {
        var value = AttributedString(text)
        if let changed, !changed.isEmpty, let range = value.range(of: changed) {
            value[range].backgroundColor = Theme.accentColor.opacity(0.22)
        }
        return value
    }
}

/// 右下の縦並びのボタン(ラベルは残す)。
struct TimelineActionButton: View {
    let symbol: String
    let label: String
    var prominent = false
    /// 押せない間は、大きいボタンを薄い銅色の地に銅色の印にする(iPad の「送る」は書くまで押せない)。
    var isEnabled = true
    /// 大きいボタンの直径(iPad の「送る」は 64pt)。
    var diameter: CGFloat? = nil
    /// 液体の層のボタンの場所として知らせる(採点中のカプセルが戻って、この円になる)。
    var liquidSlot = false
    /// 円は液体の層が描いている(印と文字だけ出す)。
    var hidesDisc = false
    var identifier: String
    let action: () -> Void

    var body: some View {
        let size: CGFloat = diameter ?? (prominent ? TimelineLayout.prominentDiameter : TimelineLayout.buttonDiameter)
        // iPad の「送る」(直径を渡す)は、今まで通りの印の大きさ。
        let symbolSize: CGFloat = prominent ? (diameter == nil ? TimelineLayout.prominentSymbolSize(size) : 26) : TimelineLayout.buttonSymbolSize
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: symbolSize, weight: .semibold))
                    .foregroundStyle(prominent ? (isEnabled ? Theme.onAccent : Theme.accentColor) : Theme.primaryText)
                    .frame(width: size, height: size)
                    .background {
                        // Liquid Glass の円(大きいボタンは銅色に色を付ける。送るボタンから出る液体と同じガラス)。
                        Color.clear
                            .glassEffect(prominent ? .regular.tint(isEnabled ? Theme.accentColor : Theme.accentColor.opacity(0.16)).interactive()
                                                   : .regular.interactive(), in: Circle())
                            .opacity(hidesDisc ? 0 : 1)
                    }
                    // 押せる範囲は円の形で決める(液体の層が円を描いている間は、この円が見えず、押せなくなるため)。
                    .contentShape(Circle())
                    .background { if liquidSlot { Color.clear.timelineLiquidSlot() } }
                Text(label).font(Typography.sans(size: 12, weight: .bold)).foregroundStyle(Theme.secondaryText)
            }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

/// 余白に指で書く(枠を置かない: 答えの形が分かってしまうため)。上の帯と下の帯の間を、画面の端から端まで覆う。
/// 問題文の上にも書ける。下に置いたボタン(使う手順の「見る」など)の上だけは、指をボタンへ通す。
/// 2本指でつまむと、指の間を中心に縮小・拡大できる。紙は最初に見せる1画面の上と左にも続いているので、どこでつまんでもその場で縮む。
/// 右と下へは、書いた分だけ紙が伸びる。iPad は右上の「ペン/消しゴム」と Apple Pencil のダブルタップ・スクイーズで持ち替える。
struct TimelineInkCanvas: UIViewRepresentable {
    @Binding var hasInk: Bool
    @Binding var isDrawing: Bool
    @Binding var isZoomed: Bool
    let controller: TimelineInkController
    /// 指を通す区画(このビューの座標)。
    var passThrough: [CGRect] = []
    /// 指では書かず、問題の列のスクロールに回す区画(このビューの座標)。Apple Pencil はここでも書ける。
    var fingerPassThrough: [CGRect] = []
    /// 標準の道具パレットを出すか(iPad で書ける間だけ)。
    var showsToolPicker: Bool = false
    /// 見るだけ(結果の画面)。書き足しはできず、1本指でスクロール・2本指で拡大縮小だけできる
    /// (書いた線が解説の文に重なった時に、ずらして読めるように。2026-11-09)。
    var isReadOnly: Bool = false
    /// 作る時に書き戻す線(見直しから戻った時の書きかけの答え)。
    var restore: PKDrawing? = nil

    /// 書いた線の色と太さ。
    static let inkColor: UIColor = UIColor(red: 0.08, green: 0.07, blue: 0.06, alpha: 1)
    static let inkWidth: CGFloat = 3
    /// 指が触れただけの点は、書いたものに数えない(pt)。
    static let minimumStrokeExtent: CGFloat = 6
    /// 縮小の下限と拡大の上限。紙の余白は、下限まで縮めても画面より小さくならない長さにしている(`TimelinePassThroughCanvas`)。
    static let minimumZoom: CGFloat = 0.25
    static let maximumZoom: CGFloat = 3

    func makeUIView(context: Context) -> TimelinePassThroughCanvas {
        let canvas: TimelinePassThroughCanvas = TimelinePassThroughCanvas()
        canvas.drawingPolicy = Self.drawingPolicy(readOnly: false, toolPicker: showsToolPicker)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.tool = PKInkingTool(.monoline, color: Self.inkColor, width: Self.inkWidth)
        canvas.minimumZoomScale = Self.minimumZoom
        canvas.maximumZoomScale = Self.maximumZoom
        canvas.bouncesZoom = false
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.contentInsetAdjustmentBehavior = .never
        // iPad は書く面が状態バーの下まで乗る。スクロールの上端のぼかし(iOS 26)が状態バーの所に書いた線を
        // 消して見せていたので出さない(2026-12-11)。
        canvas.topEdgeEffect.isHidden = true
        canvas.delegate = context.coordinator
        if let restore { canvas.drawing = restore }
        canvas.accessibilityIdentifier = "timeline-ink"
        controller.canvas = canvas
        controller.viewport.update(canvas)
        canvas.installColumnPan { [weak controller] pan in controller?.onColumnPan?(pan) }
        // 道具パレットを出さないので、Apple Pencil のダブルタップ・スクイーズはアプリが受けて、ペンと消しゴムを持ち替える。
        canvas.addInteraction(UIPencilInteraction(delegate: context.coordinator))
        return canvas
    }

    func updateUIView(_ canvas: TimelinePassThroughCanvas, context: Context) {
        canvas.passThrough = passThrough
        canvas.fingerPassThrough = fingerPassThrough
        if context.coordinator.isReadOnly != isReadOnly {
            context.coordinator.isReadOnly = isReadOnly
            // 書く操作を止めると、指は PencilKit の既定どおりスクロールに回る(.pencilOnly では1本指でスクロールする)。
            canvas.isDrawingAllowed = !isReadOnly
        }
        let policy: PKCanvasViewDrawingPolicy = Self.drawingPolicy(readOnly: isReadOnly, toolPicker: showsToolPicker)
        if canvas.drawingPolicy != policy { canvas.drawingPolicy = policy }
        // 出す・隠すが変わった時だけ触る。毎回呼ぶと、質問の欄で文字を打っている間に書く面が入力を奪い返す。
        if context.coordinator.isToolPickerShown != showsToolPicker {
            context.coordinator.isToolPickerShown = showsToolPicker
            controller.setToolPickerVisible(showsToolPicker, for: canvas)
        }
    }

    /// 入力の受け方。
    /// - 見るだけ(結果の画面): 書かせず、指は1本でスクロールする。
    /// - 道具パレットを出す間(iPad で書く時): iPad の標準どおり、道具パレットの「指で描画」に従う(`.default`)。
    ///   Pencil で書く人は手のひらが線にならず、Pencil の無い iPad は指で書ける(Simulator の iPad で確かめた)。
    ///   前は常に指でも書ける(`.anyInput`)うえに「指で描画」の切り替えを隠していたので、手のひらを画面に置いて書くと
    ///   手のひらが先に線として受け付けられ、その間 Pencil の線が無視された(2026-11-10、実機)。
    /// - 道具パレットが無い時(iPhone): 指で書く(`.default` だと iPhone の Simulator で指の線が書けなかった)。
    /// - 道具パレットを出さなくなった後(2026-12-12)の iPad: `.default` は道具パレットが見えていないと Pencil だけになり、
    ///   Pencil の無い iPad(と Simulator)で指で書けなくなった。設定の「Apple Pencil でのみ描画」(`prefersPencilOnlyDrawing`)に
    ///   自分で従う。Pencil を使う人はこれが入っているので、手のひらは線にならない。
    static func drawingPolicy(readOnly: Bool, toolPicker: Bool) -> PKCanvasViewDrawingPolicy {
        if readOnly { return .pencilOnly }
        guard toolPicker else { return .anyInput }
        return UIPencilInteraction.prefersPencilOnlyDrawing ? .pencilOnly : .anyInput
    }

    static func dismantleUIView(_ canvas: TimelinePassThroughCanvas, coordinator: Coordinator) {
        coordinator.controller.detachToolPicker(from: canvas)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(hasInk: $hasInk, isDrawing: $isDrawing, isZoomed: $isZoomed, controller: controller)
    }

    /// 指が触れただけの点(ごく短い線)を除いて、書いた線があるか。
    static func hasMeaningfulInk(_ drawing: PKDrawing) -> Bool {
        drawing.strokes.contains { stroke in
            let points: [CGPoint] = stroke.path.map(\.location)
            guard let first = points.first else { return false }
            return points.contains { abs($0.x - first.x) >= minimumStrokeExtent || abs($0.y - first.y) >= minimumStrokeExtent }
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate, UIPencilInteractionDelegate {
        let hasInk: Binding<Bool>
        let isDrawing: Binding<Bool>
        let isZoomed: Binding<Bool>
        let controller: TimelineInkController
        /// 最後に道具パレットへ伝えた出す・隠す。
        var isToolPickerShown: Bool = false
        /// 最後に書く面へ伝えた「見るだけ」。
        var isReadOnly: Bool = false

        init(hasInk: Binding<Bool>, isDrawing: Binding<Bool>, isZoomed: Binding<Bool>, controller: TimelineInkController) {
            self.hasInk = hasInk
            self.isDrawing = isDrawing
            self.isZoomed = isZoomed
            self.controller = controller
        }
        /// Apple Pencil のダブルタップ(設定で「何もしない」なら何もしない)。
        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
            guard !isReadOnly, UIPencilInteraction.preferredTapAction != .ignore else { return }
            controller.setErasing(!controller.isErasing)
        }

        /// Apple Pencil Pro のスクイーズ(離した時に1回)。
        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
            guard !isReadOnly, squeeze.phase == .ended, UIPencilInteraction.preferredSqueezeAction != .ignore else { return }
            controller.setErasing(!controller.isErasing)
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            let value: Bool = TimelineInkCanvas.hasMeaningfulInk(canvasView.drawing)
            if hasInk.wrappedValue != value { hasInk.wrappedValue = value }
            // 右や下の端に近づいたら紙を伸ばす。
            (canvasView as? TimelinePassThroughCanvas)?.growPaperIfNeeded()
        }
        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            (canvasView as? TimelinePassThroughCanvas)?.isUsingTool = true
            if !isDrawing.wrappedValue { isDrawing.wrappedValue = true }
            // 質問の欄で文字を打った後などに道具パレットが隠れていたら、書き始めた時に戻す。
            (canvasView as? TimelinePassThroughCanvas)?.restoreToolPickerFocus()
        }
        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            (canvasView as? TimelinePassThroughCanvas)?.isUsingTool = false
            if isDrawing.wrappedValue { isDrawing.wrappedValue = false }
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            (scrollView as? TimelinePassThroughCanvas)?.updateAccessibilityCenter()
            controller.viewport.update(scrollView)
        }
        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? TimelinePassThroughCanvas)?.updateAccessibilityCenter()
            controller.viewport.update(scrollView)
            let value: Bool = abs(scrollView.zoomScale - 1) > 0.01
            if isZoomed.wrappedValue != value { isZoomed.wrappedValue = value }
        }
        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            // 自分でつまんだら、欄を閉じた時にも倍率を戻さない。
            (scrollView as? TimelinePassThroughCanvas)?.forgetAutoFit()
        }
        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            (scrollView as? TimelinePassThroughCanvas)?.fitPaper()
        }
    }
}

/// 書く面。紙の座標の `home` から1画面分を、等倍で最初に見せる。
///
/// 前は紙の左上をそのまま最初の1画面の左上にしていたので、紙は右と下にしか無かった。`UIScrollView` は表示位置を
/// 紙の外(マイナス)にできないため、縮める時につまんだ点を指の下に留められず、左上へ吸い寄せられていた。
/// 今は `home` の上と左にも、下限の倍率まで縮めても画面を埋める長さの紙を置く。送る画像は書いた線の範囲から作るので、紙の原点は関係ない。
/// 書く面が狭くなった時(iPad で右に質問の欄を開いた時など)は、書いた線の全体が見える倍率まで縮め、広がったら戻す。
final class TimelinePassThroughCanvas: PKCanvasView {
    var passThrough: [CGRect] = []
    /// 指では書かず、問題の列のスクロールに回す区画(このビューの枠の座標)。Apple Pencil はここでも書ける。
    /// 区画を書く面に通す(`hitTest` で nil を返す)形だと、触れ始めた時点では指か Pencil かが分からず、Pencil まで
    /// スクロールに回っていた(2026-11-10、`hitTest` の `event.allTouches` が空だった)。指か Pencil かは
    /// `gestureRecognizer(_:shouldReceive:)` の `UITouch.type` で分かるので、指だけを受ける操作で受けて列に渡す。
    var fingerPassThrough: [CGRect] = []
    /// 書き足してよいか(結果の画面は見るだけ)。
    var isDrawingAllowed: Bool = true {
        didSet { drawingGestureRecognizer.isEnabled = isDrawingAllowed }
    }
    /// 線を書いている途中(Apple Pencil や指)。この間に列の上に触れた指や手のひらは受けない
    /// (受けると書く操作を止めることになり、書いている途中の線が消える)。
    var isUsingTool: Bool = false
    private var columnPan: UIPanGestureRecognizer?
    private var columnPanDelegate: ColumnPanDelegate?
    private var onColumnPan: ((TimelineColumnPan) -> Void)?
    /// 標準の道具パレットを出している間は、書く面を入力の中心(first responder)にする。
    var wantsToolPicker: Bool = false {
        didSet { if wantsToolPicker { becomeFirstResponderWhenPossible() } }
    }
    /// 等倍で最初に見せる1画面の左上(紙の座標)。
    private(set) var home: CGPoint = .zero
    /// `home` の上と左の紙の長さ。最初の大きさから1度だけ決める(後で変えると、書いた線と画面の位置がずれる)。
    private var margin: CGFloat = 0
    /// 紙の大きさ(紙の座標)。書いた分だけ伸び、縮めない(縮めると表示位置が押し戻されて跳ぶ)。
    private var paper: CGSize = .zero
    /// 今の書く面の大きさ。変わった時だけ紙を決め直す。
    private var viewport: CGSize = .zero
    /// 狭くなって自動で縮めている(広がったら等倍に戻す)。
    private var isAutoFitted: Bool = false

    override func layoutSubviews() {
        super.layoutSubviews()
        // layoutSubviews はつまんでいる間も毎回呼ばれる。そこで大きさを入れ直すと指の間を中心に縮まないので、
        // 紙は書く面の大きさが変わった時だけ決め直す。
        guard bounds.width > 0, bounds.height > 0, bounds.size != viewport, !isZooming, !isZoomBouncing else { return }
        let previous: CGSize = viewport
        viewport = bounds.size
        if margin == 0 {
            // 下限(0.25倍)まで縮めても紙が画面より小さくならないよう、上と左に長い辺の2倍、右と下にも同じだけ取る(計4倍)。
            margin = max(bounds.width, bounds.height) * 2
            home = CGPoint(x: margin, y: margin)
            paper = CGSize(width: margin * 2, height: margin * 2)
            fitPaper()
            contentOffset = CGPoint(x: home.x * zoomScale, y: home.y * zoomScale)
        } else {
            fitPaper()
        }
        updateAccessibilityCenter()
        guard previous.width > 0 else { return }
        // 倍率を変えると delegate から SwiftUI の状態(isZoomed)が変わるので、レイアウトが終わってから変える。
        DispatchQueue.main.async { [weak self] in self?.keepInkVisible() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if wantsToolPicker { becomeFirstResponderWhenPossible() }
    }

    /// 書いた線の右端・下端の先に1画面分の紙が残るよう伸ばす。
    func growPaperIfNeeded() {
        guard margin > 0, !isZooming, !isZoomBouncing, !drawing.strokes.isEmpty else { return }
        let extra: CGFloat = max(viewport.width, viewport.height)
        let ink: CGRect = drawing.bounds
        let width: CGFloat = max(paper.width, ink.maxX + extra)
        let height: CGFloat = max(paper.height, ink.maxY + extra)
        guard width > paper.width || height > paper.height else { return }
        paper = CGSize(width: width, height: height)
        fitPaper()
    }

    /// 紙を、今の倍率の大きさにする。
    func fitPaper() {
        guard margin > 0 else { return }
        let scaled: CGSize = CGSize(width: paper.width * zoomScale, height: paper.height * zoomScale)
        if abs(contentSize.width - scaled.width) > 0.5 || abs(contentSize.height - scaled.height) > 0.5 {
            contentSize = scaled
        }
    }

    /// 倍率を変え、`home` の1画面の左上を書く面の左上に合わせる(「元の大きさ」と自動で縮める時)。
    func show(zoom: CGFloat) {
        setZoomScale(zoom, animated: false)
        fitPaper()
        contentOffset = CGPoint(x: home.x * zoomScale, y: home.y * zoomScale)
        updateAccessibilityCenter()
    }

    /// 書いた線が見える範囲からはみ出したら縮め、自動で縮めた後に広がったら等倍に戻す。自分でつまんだ倍率は変えない。
    private func keepInkVisible() {
        guard !isZooming, !isZoomBouncing, bounds.width > 0, bounds.height > 0 else { return }
        let ink: CGRect = drawing.strokes.isEmpty ? CGRect.null : drawing.bounds
        let edge: CGFloat = 32
        let needed: CGFloat = ink.isNull ? 1 : min(1,
                                                  bounds.width / max(1, ink.maxX - home.x + edge),
                                                  bounds.height / max(1, ink.maxY - home.y + edge))
        if isAutoFitted || abs(zoomScale - 1) <= 0.01 {
            let target: CGFloat = max(minimumZoomScale, needed)
            guard abs(target - zoomScale) > 0.01 else { return }
            isAutoFitted = target < 1
            show(zoom: target)
        }
    }

    func forgetAutoFit() { isAutoFitted = false }

    /// 道具パレットを出す間に入力の中心が他へ移っていたら(質問の欄で文字を打った等)、書き始めた時に戻す。
    func restoreToolPickerFocus() {
        if wantsToolPicker, !isFirstResponder { becomeFirstResponderWhenPossible() }
    }

    private func becomeFirstResponderWhenPossible() {
        guard window != nil, !isFirstResponder else { return }
        becomeFirstResponder()
    }

    /// 画面の真ん中に見えている紙の位置(紙の座標)。つまんだ所を中心に拡大・縮小するかを UI テストで確かめる。
    func updateAccessibilityCenter() {
        guard zoomScale > 0 else { return }
        let x: CGFloat = (contentOffset.x + bounds.width / 2) / zoomScale
        let y: CGFloat = (contentOffset.y + bounds.height / 2) / zoomScale
        accessibilityValue = "\(Int(x.rounded())),\(Int(y.rounded()))"
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // passThrough はこのビューの枠の座標。スクロールした分を引いて比べる。
        let local: CGPoint = CGPoint(x: point.x - contentOffset.x, y: point.y - contentOffset.y)
        if passThrough.contains(where: { $0.contains(local) }) { return nil }
        return super.hitTest(point, with: event)
    }

    /// 問題の列の上で指を動かした時に、列をスクロールさせる操作を付ける。
    func installColumnPan(_ handler: @escaping (TimelineColumnPan) -> Void) {
        onColumnPan = handler
        let delegate: ColumnPanDelegate = ColumnPanDelegate(canvas: self)
        let pan: UIPanGestureRecognizer = UIPanGestureRecognizer(target: self, action: #selector(columnPanned(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = delegate
        addGestureRecognizer(pan)
        columnPan = pan
        columnPanDelegate = delegate
    }

    /// 触れ始めた指が、問題の列(スクロールしている時だけ区画がある)の上か。
    fileprivate func isInColumn(_ touch: UITouch) -> Bool {
        let point: CGPoint = touch.location(in: self)
        let local: CGPoint = CGPoint(x: point.x - contentOffset.x, y: point.y - contentOffset.y)
        return fingerPassThrough.contains { $0.contains(local) }
    }

    /// 列の上の指は書かず、紙も動かさない(「指で描画」が切れている時は、指は紙を動かす)。触れ始めに書く操作と紙を
    /// 動かす操作を止め、指を離したら戻す(Pencil や列の外の指が来た時も戻す)。
    fileprivate func setFingerInColumn(_ value: Bool) {
        let enabled: Bool = isDrawingAllowed && !value
        if drawingGestureRecognizer.isEnabled != enabled { drawingGestureRecognizer.isEnabled = enabled }
        if panGestureRecognizer.isEnabled == value { panGestureRecognizer.isEnabled = !value }
    }

    @objc private func columnPanned(_ pan: UIPanGestureRecognizer) {
        let translation: CGFloat = pan.translation(in: self).y
        let velocity: CGFloat = pan.velocity(in: self).y
        switch pan.state {
        case .began: onColumnPan?(.began)
        case .changed: onColumnPan?(.changed(translation: translation))
        case .ended: onColumnPan?(.ended(translation: translation, velocity: velocity)); setFingerInColumn(false)
        case .cancelled, .failed: onColumnPan?(.ended(translation: translation, velocity: 0)); setFingerInColumn(false)
        default: break
        }
    }
}

/// 問題の列を指で動かした量(書く面の上の指。`LearningTimelineView` が列のスクロールに直す)。
enum TimelineColumnPan {
    case began
    case changed(translation: CGFloat)
    case ended(translation: CGFloat, velocity: CGFloat)
}

/// 列の上の指だけを受ける(Apple Pencil と列の外の指は受けない)。書く面そのものを delegate にすると、
/// `UIScrollView` が自分の操作に使っている delegate の答えまで変わるので、別のものにする。
private final class ColumnPanDelegate: NSObject, UIGestureRecognizerDelegate {
    weak var canvas: TimelinePassThroughCanvas?

    init(canvas: TimelinePassThroughCanvas) { self.canvas = canvas }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let canvas else { return false }
        // 線を書いている途中に列に触れた指や手のひらは、書く操作を止めずに見送る。
        if canvas.isUsingTool { return false }
        let inColumn: Bool = touch.type == .direct && canvas.isInColumn(touch)
        canvas.setFingerInColumn(inColumn)
        return inColumn
    }

    /// 2本指でつまむ(紙の拡大・縮小)と一緒に動いてよい。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// 指を通す区画(書く面の座標空間 `TimelineInkSpace.name` での枠)を集める。
struct TimelineInkPassThroughKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value.append(contentsOf: nextValue()) }
}

/// 指だけを通す区画(Apple Pencil は書ける)。
struct TimelineInkFingerPassThroughKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value.append(contentsOf: nextValue()) }
}

enum TimelineInkSpace {
    static let name = "timeline-ink-space"
}

extension View {
    /// 書く面の上にあっても、このビューには指だけを通す(Apple Pencil は書ける)。`isEnabled` が偽の間は通さない。
    func timelineInkFingerPassThrough(isEnabled: Bool) -> some View {
        background {
            GeometryReader { proxy in
                let frame: CGRect = proxy.frame(in: .named(TimelineInkSpace.name))
                Color.clear.preference(key: TimelineInkFingerPassThroughKey.self, value: isEnabled ? [frame] : [])
            }
        }
    }

    /// 書く面の上にあっても、このビューには指を通す(押せるボタン)。
    /// `toScreenBottom` は、ビューの下から画面の下端まで(下の帯の面が伸びるホームインジケータの所)にも指を通す。
    /// `isEnabled` が偽の間は通さない。
    func timelineInkPassThrough(toScreenBottom: Bool = false, isEnabled: Bool = true) -> some View {
        background {
            GeometryReader { proxy in
                let frame: CGRect = proxy.frame(in: .named(TimelineInkSpace.name))
                let area: CGRect = toScreenBottom
                    ? CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height + timelineInkScreenBottomAllowance)
                    : frame
                Color.clear.preference(key: TimelineInkPassThroughKey.self, value: isEnabled ? [area] : [])
            }
        }
    }
}

/// 画面の下端までを確実に含む長さ(安全域の高さより十分長ければよい)。
private let timelineInkScreenBottomAllowance: CGFloat = 200

/// 書いた線の「1つ戻す」「全部消す」「元の大きさ」、iPad の道具パレット、送る画像づくり。
@MainActor
final class TimelineInkController {
    weak var canvas: PKCanvasView?
    /// 問題の列の上で指を動かした(`LearningTimelineView` が列をスクロールする)。
    var onColumnPan: ((TimelineColumnPan) -> Void)?
    /// 道具パレットにつないでいる書く面(問題ごとに作り直すので、つなぎ替える)。
    private weak var observedCanvas: TimelinePassThroughCanvas?

    /// 消しゴムを持っているか(iPad の右上の「ペン/消しゴム」と、Apple Pencil のダブルタップ・スクイーズで切り替える)。
    private(set) var isErasing: Bool = false
    /// 消しゴムに持ち替えた・ペンに戻した(`LearningTimelineView` がボタンの見た目に使う)。
    var onErasingChange: ((Bool) -> Void)?

    /// ペンと消しゴムを持ち替える。
    func setErasing(_ erasing: Bool) {
        isErasing = erasing
        if let canvas = observedCanvas ?? (canvas as? TimelinePassThroughCanvas) { canvas.tool = Self.tool(erasing: erasing) }
        onErasingChange?(erasing)
    }

    static func tool(erasing: Bool) -> PKTool {
        erasing ? PKEraserTool(.vector) : PKInkingTool(.monoline, color: TimelineInkCanvas.inkColor, width: TimelineInkCanvas.inkWidth)
    }

    /// iPad で書ける間。前は標準の道具パレット(PKToolPicker)を出していたが、iPadOS 26 ではペンの近くに円弧の形で開き、
    /// 書いた答案の上に重なった(2026-12-12 の実機)。場所をアプリから決められないので出さず、右上の書く道具に
    /// 「ペン/消しゴム」を置く。書く面は1つ戻すのために first responder にしておく。
    func setToolPickerVisible(_ visible: Bool, for canvas: TimelinePassThroughCanvas) {
        if observedCanvas !== canvas {
            observedCanvas = canvas
            // 前の問題で選んだ道具(消しゴム)を、新しい書く面にも渡す。
            canvas.tool = Self.tool(erasing: isErasing)
        }
        canvas.wantsToolPicker = visible
        if !visible, canvas.isFirstResponder { canvas.resignFirstResponder() }
    }

    func detachToolPicker(from canvas: TimelinePassThroughCanvas) {
        guard observedCanvas === canvas else { return }
        canvas.wantsToolPicker = false
        if canvas.isFirstResponder { canvas.resignFirstResponder() }
        observedCanvas = nil
    }

    /// 1つ戻す。消しゴムで消した分も戻せるよう、書く面の取り消し(PencilKit が書く・消すを積んでいる)を使う。
    func undo() {
        guard let canvas else { return }
        if let manager = canvas.undoManager, manager.canUndo {
            manager.undo()
            return
        }
        var drawing: PKDrawing = canvas.drawing
        guard !drawing.strokes.isEmpty else { return }
        drawing.strokes.removeLast()
        canvas.drawing = drawing
    }

    func clear() { canvas?.drawing = PKDrawing() }

    func resetZoom() {
        guard let canvas = canvas as? TimelinePassThroughCanvas else { return }
        canvas.forgetAutoFit()
        UIView.animate(withDuration: 0.25) { canvas.show(zoom: 1) }
    }

    /// 書く面の今の倍率と表示位置(赤ペンの層を生徒の線に合わせて動かす)。
    let viewport: TimelineInkViewport = TimelineInkViewport()

    /// 白地に書いた線(JPEG)。何も書いていなければ nil。
    func image() -> Data? { answer()?.data }

    /// 線が載っているか(点や短い線は除く)。画像を作れなかった時に、線が無かった時と分ける。
    var hasMeaningfulInk: Bool {
        guard let canvas else { return false }
        return TimelineInkCanvas.hasMeaningfulInk(canvas.drawing)
    }

    /// 送る答案: 白地に書いた線(JPEG)と、その画像を作った紙の範囲・画像の大きさ・線(赤ペンを書く面に戻すため)。
    /// ダークモードでは PencilKit が線を明るい色に反転して描くため、白地に重ねる画像はライトモードの色で描く。
    func answer() -> TimelineInkAnswer? {
        guard hasMeaningfulInk, let canvas else { return nil }
        return Self.answer(for: canvas.drawing)
    }

    /// 線から送る答案を作る(書く面が無くても呼べる。テストで広い答案を描くため)。
    static func answer(for drawing: PKDrawing) -> TimelineInkAnswer? {
        let bounds: CGRect = drawing.bounds.insetBy(dx: -24, dy: -24)
        // 広く書いた答案は 2 倍で描くと画素が多すぎ、真っ黒な画像になって採点が「読めない」になった(2026-12-07、
        // iPad で 5,623×3,582pt → 11,246×7,164px)。画素の数に上限を付け、それでも真っ黒なら倍率を下げて描き直す。
        var scale: CGFloat = TimelineInkExport.scale(for: bounds)
        var composed: UIImage?
        for _ in 0..<3 {
            composed = compose(drawing, bounds: bounds, scale: scale)
            if let pixels = composed?.cgImage, TimelineInkExport.isUsable(pixels) { break }
            inkLog.error("timeline ink export came out blank or dark at scale \(Double(scale), privacy: .public); retrying smaller")
            composed = nil
            scale /= 2
        }
        guard let composed, let data = composed.jpegData(compressionQuality: 0.85), let pixels = composed.cgImage else { return nil }
        let strokes: [[CGPoint]] = drawing.strokes.map { stroke in stroke.path.map { $0.location.applying(stroke.transform) } }
        return TimelineInkAnswer(data: data, frame: TimelineRedPen.InkFrame(bounds: bounds, pixelWidth: pixels.width, pixelHeight: pixels.height), strokes: strokes,
                                 drawing: drawing.dataRepresentation())
    }

    /// 白地に、ライトモードの色(黒い線)で描く。
    private static func compose(_ drawing: PKDrawing, bounds: CGRect, scale: CGFloat) -> UIImage {
        var ink: UIImage = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: bounds, scale: scale)
        }
        // 画面の倍率・広い色域(iPad Pro は 1 画素 8 バイト)を引き継がず、描いた画像の画素どおりの 8 ビットで重ねる。
        let format: UIGraphicsImageRendererFormat = UIGraphicsImageRendererFormat()
        format.scale = ink.scale
        format.opaque = true
        format.preferredRange = .standard
        let renderer: UIGraphicsImageRenderer = UIGraphicsImageRenderer(size: ink.size, format: format)
        return renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: ink.size))
            ink.draw(at: .zero)
        }
    }
}

/// 書く面の答案を画像にする大きさ(2026-12-07: 広く書いた答案が真っ黒な画像で送られ、採点されなかった)。
nonisolated enum TimelineInkExport {
    /// ふつうの倍率(1pt = 2px)。
    static let preferredScale: CGFloat = 2
    /// 画素の数の上限。同じ iPad で 4,238×5,724(約 2,430 万)は描けて、11,246×7,164(約 8,060 万)は真っ黒だった。
    /// 採点の依頼に付くのは長い辺 1,092、道具で見るのも長い辺 2,576 までなので、1,600 万あれば字の細部まで足りる。
    static let maxPixels: CGFloat = 16_000_000
    /// 長い辺の上限(細長く書いた時)。
    static let maxSide: CGFloat = 8_192

    /// 紙の範囲 `bounds`(pt)を描く倍率。収まる時は 2 倍のまま、大きい時だけ下げる。
    static func scale(for bounds: CGRect) -> CGFloat {
        let width: CGFloat = max(1, bounds.width), height: CGFloat = max(1, bounds.height)
        return min(preferredScale, maxSide / max(width, height), (maxPixels / (width * height)).squareRoot())
    }

    /// 送ってよいか。真っ黒でも、インクの無い真っ白でもない。
    static func isUsable(_ image: CGImage) -> Bool {
        !isAllDark(image) && hasVisibleInk(image)
    }

    /// 描いた画像が全面ほぼ黒か(白地に描くので、正しく描けていれば明るい画素が必ずある)。見られない時は黒とは扱わない。
    static func isAllDark(_ image: CGImage) -> Bool {
        guard let pixels = sample(image) else { return false }
        var brightest: UInt8 = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            brightest = max(brightest, pixels[index], pixels[index + 1], pixels[index + 2])
        }
        return brightest < 16
    }

    /// インクが載っているか。真っ白(線が描かれず、下地だけ)なら false。見られない時は true(送れない方に倒さない)。
    static func hasVisibleInk(_ image: CGImage) -> Bool {
        guard let pixels = sample(image) else { return true }
        for index in stride(from: 0, to: pixels.count, by: 4) {
            if pixels[index] < 240 || pixels[index + 1] < 240 || pixels[index + 2] < 240 { return true }
        }
        return false
    }

    /// 32×32 に縮めた画素。失敗したら nil。
    private static func sample(_ image: CGImage) -> [UInt8]? {
        let side: Int = 32
        var pixels: [UInt8] = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }
}

/// 書く面の倍率と表示位置(`TimelinePassThroughCanvas` が動くたびに入れる)。
@Observable
@MainActor
final class TimelineInkViewport {
    var zoom: CGFloat = 1
    var offset: CGPoint = .zero

    func update(_ scrollView: UIScrollView) {
        if abs(zoom - scrollView.zoomScale) > 0.0001 { zoom = scrollView.zoomScale }
        if offset != scrollView.contentOffset { offset = scrollView.contentOffset }
    }

    /// 紙の座標 → 書く面のビューの座標。
    func viewRect(_ paper: CGRect) -> CGRect {
        CGRect(x: paper.minX * zoom - offset.x, y: paper.minY * zoom - offset.y, width: paper.width * zoom, height: paper.height * zoom)
    }
}

/// 書く面から送った答案(端末のメモリにだけ持つ。結果の画面で赤ペンを生徒の線に重ねるため)。
nonisolated struct TimelineInkAnswer: Sendable {
    var data: Data
    var frame: TimelineRedPen.InkFrame
    /// 線ごとの点(紙の座標)。
    var strokes: [[CGPoint]]
    /// 書いた線(`PKDrawing.dataRepresentation()`)。結果の画面で、いまの色の設定で描き直すため(送った画像は白地)。
    var drawing: Data = Data()
}

/// 赤ペンの位置の計算(2026-10-29)。モデルは依頼に付いた写真の上のピクセルで範囲を返す。アプリはそれを元の画像の
/// ピクセル(`TimelineCaptureImage.originalRect`)→ 書く面の紙の座標に戻し、範囲に重なる生徒の線の外枠に寄せてから囲む
/// (モデルの座標が多少ずれても、実際の字をきっちり囲むため)。
nonisolated enum TimelineRedPen {
    /// 送った画像を作った時の紙の範囲(`TimelineInkController.answer()` の `bounds`)と、画像のピクセルの大きさ。
    struct InkFrame: Equatable, Sendable {
        var bounds: CGRect
        var pixelWidth: Int
        var pixelHeight: Int
    }

    /// 書く面に置く 1 か所(紙の座標の範囲と訂正)。
    struct Placed: Equatable, Sendable {
        var rect: CGRect
        var correction: String
    }

    /// 依頼に付いた写真のピクセルの範囲 → 紙の座標の範囲。画像と重ならなければ nil。
    static func inkRect(region: CGRect, frame: InkFrame) -> CGRect? {
        guard frame.bounds.width > 0, frame.bounds.height > 0,
              let original = TimelineCaptureImage.originalRect(region: region, width: frame.pixelWidth, height: frame.pixelHeight) else { return nil }
        let sx = CGFloat(frame.pixelWidth) / frame.bounds.width, sy = CGFloat(frame.pixelHeight) / frame.bounds.height
        return CGRect(x: frame.bounds.minX + original.minX / sx, y: frame.bounds.minY + original.minY / sy,
                      width: original.width / sx, height: original.height / sy)
    }

    /// 範囲に重なる生徒の線の外枠に寄せる。外枠の真ん中が範囲に入る線はその線全体を、そうでない線は範囲の中の点だけを数える。
    /// 範囲に線が 1 本も無ければ nil(その印は出さない)。
    static func snap(_ rect: CGRect, strokes: [[CGPoint]], tolerance: CGFloat = 4) -> CGRect? {
        let area = rect.insetBy(dx: -tolerance, dy: -tolerance)
        var union = CGRect.null
        for points in strokes where !points.isEmpty {
            let box = bounding(points)
            if area.contains(CGPoint(x: box.midX, y: box.midY)) {
                union = union.union(box)
            } else {
                let inside = points.filter(area.contains)
                if !inside.isEmpty { union = union.union(bounding(inside)) }
            }
        }
        return union.isNull ? nil : union
    }

    /// 答案の赤ペンを、書く面の紙の座標に置く(線に重ならない印は落とす)。
    static func place(_ marks: [TimelineMachine.RedPenMark], answer: TimelineInkAnswer) -> [Placed] {
        marks.compactMap { mark in
            guard let rect = inkRect(region: mark.region, frame: answer.frame), let snapped = snap(rect, strokes: answer.strokes) else { return nil }
            return Placed(rect: snapped, correction: mark.correction)
        }
    }

    private static func bounding(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// 手書き風の楕円(少し傾け、半径を揺らし、描き終わりを描き始めに少し重ねる)。
    static func loop(around rect: CGRect, padding: CGFloat) -> Path {
        let box = rect.insetBy(dx: -padding, dy: -padding * 0.8)
        let cx = box.midX, cy = box.midY, rx = max(box.width / 2, 6), ry = max(box.height / 2, 6)
        let tilt: CGFloat = -0.06
        var path = Path()
        let steps = 64
        for step in 0...steps {
            let t = -0.5 + (2 * .pi + 0.55) * CGFloat(step) / CGFloat(steps)
            let wobble = 1 + 0.035 * sin(3 * t + 0.7) + 0.02 * CGFloat(step) / CGFloat(steps)
            let x = rx * wobble * cos(t), y = ry * wobble * sin(t)
            let point = CGPoint(x: cx + x * cos(tilt) - y * sin(tilt), y: cy + x * sin(tilt) + y * cos(tilt))
            step == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        return path
    }
}

/// やり方の確認の図: 範囲が軸の左・またぐ・右で、最小になる点(●)が右端・頂点・左端に動く。
struct TimelineRangeDiagram: View {
    let position: String
    let minAt: String

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            // 下に凸の放物線(頂点が下)。画面の y は下向きに増える。
            func y(_ x: CGFloat) -> CGFloat { h * 0.85 - (h * 0.7) * pow((x - 0.5) * 2, 2) }
            var parabola = Path()
            for step in 0...40 {
                let t = CGFloat(step) / 40
                let point = CGPoint(x: t * w, y: y(t))
                step == 0 ? parabola.move(to: point) : parabola.addLine(to: point)
            }
            context.stroke(parabola, with: .color(Theme.secondaryText), lineWidth: 1.5)
            var axis = Path()
            axis.move(to: CGPoint(x: w / 2, y: 0))
            axis.addLine(to: CGPoint(x: w / 2, y: h))
            context.stroke(axis, with: .color(Theme.hairline), lineWidth: 1)
            let range: ClosedRange<CGFloat> = switch position {
            case "left": 0.05...0.32
            case "right": 0.68...0.95
            default: 0.38...0.62
            }
            var band = Path()
            for step in 0...20 {
                let t = range.lowerBound + (range.upperBound - range.lowerBound) * CGFloat(step) / 20
                let point = CGPoint(x: t * w, y: y(t))
                step == 0 ? band.move(to: point) : band.addLine(to: point)
            }
            context.stroke(band, with: .color(Theme.accentColor), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            let x: CGFloat = switch minAt {
            case "right_end": range.upperBound
            case "left_end": range.lowerBound
            default: 0.5
            }
            let dot = CGRect(x: x * w - 6, y: y(x) - 6, width: 12, height: 12)
            context.fill(Path(ellipseIn: dot), with: .color(Theme.primaryText))
        }
        .frame(height: 96)
        .accessibilityHidden(true)
    }
}

/// 06 グラフと式を結ぶ: 式のグラフを小さく描く。
struct TimelineFunctionPlot: View {
    let expression: String
    var highlighted = false
    /// 組の3つのグラフで同じ範囲(無ければ前の版の −5〜5・−10〜10)。
    var window: TimelineCards.PlotWindow?

    var body: some View {
        Canvas { context, size in
            guard let f = try? TimelineExpression.parse(expression) else { return }
            let name = f.variables.first ?? "x"
            let window = self.window ?? TimelineCards.PlotWindow(x: -5...5, y: -10...10)
            let xRange = window.x, yRange = window.y
            let width = xRange.upperBound - xRange.lowerBound, height = yRange.upperBound - yRange.lowerBound
            let xs = stride(from: xRange.lowerBound, through: xRange.upperBound, by: width / 100).map { $0 }
            let points = xs.compactMap { x -> (Double, Double)? in f.evaluate([name: x]).map { (x, $0) } }
            guard !points.isEmpty else { return }
            func map(_ p: (Double, Double)) -> CGPoint {
                CGPoint(x: (p.0 - xRange.lowerBound) / width * size.width,
                        y: size.height - (min(max(p.1, yRange.lowerBound), yRange.upperBound) - yRange.lowerBound) / height * size.height)
            }
            var axes = Path()
            if yRange.contains(0) { let y = map((xRange.lowerBound, 0)).y; axes.move(to: CGPoint(x: 0, y: y)); axes.addLine(to: CGPoint(x: size.width, y: y)) }
            if xRange.contains(0) { let x = map((0, yRange.lowerBound)).x; axes.move(to: CGPoint(x: x, y: 0)); axes.addLine(to: CGPoint(x: x, y: size.height)) }
            context.stroke(axes, with: .color(Theme.hairline), lineWidth: 1)
            var path = Path()
            for (index, point) in points.enumerated() { index == 0 ? path.move(to: map(point)) : path.addLine(to: map(point)) }
            context.stroke(path, with: .color(highlighted ? Theme.accentColor : Theme.secondaryText), lineWidth: 2)
        }
        .frame(height: 80)
        .accessibilityHidden(true)
    }
}

/// 文字で書かれた式(`pi^2/8+1`・`-cos(5x)/5`・`(1/2){sin 8x + sin(-2x)}`)を LaTeX に直す。
///
/// 答え(`answer_key`)と生徒の答え(`learner_answer`)は、モデルが計算機向けの書き方で返すことがある。そのまま数式として
/// 組むと `pi` が斜体の p・i になり(実機 2026-10-26)、文字のまま出すと `1/3` が分数に見えない。日本語を含む文や、
/// 読めない記号を含む文は直さない(`nil`)。
nonisolated enum TimelinePlainMath {
    /// 区切りのない不等式と、その条件で使う変数を行中の数式にする。
    static func inlineConditions(_ text: String) -> String {
        conditions(text, changed: nil).source
    }

    static func conditions(_ text: String, changed: String?) -> (source: String, highlightFirst: Bool) {
        let relations = "≤≥≦≧≠<>"
        guard !text.contains("$"), !text.contains("\\"), text.contains(where: relations.contains) else { return (text, false) }
        let parts = text.split { isJapaneseText($0) || "（）？！：，".contains($0) || $0.isNewline }
        var variables = Set<Character>()
        var formulas: [Range<String.Index>: String] = [:]
        for part in parts {
            let core = part.trimmingCharacters(in: .whitespaces)
            guard core.contains(where: relations.contains),
                  core.range(of: "[A-Za-z]{2,}", options: .regularExpression) == nil,
                  let tokens = tokenize(core) else { continue }
            var parser = Parser(tokens: tokens)
            guard let piece = parser.parseList(), parser.atEnd, let range = part.range(of: core) else { continue }
            formulas[range] = piece.latex
            variables.formUnion(core.filter { $0.isASCII && $0.isLetter })
        }
        guard !formulas.isEmpty else { return (text, false) }
        for part in parts {
            let core = part.trimmingCharacters(in: .whitespaces)
            if core.count == 1, let letter = core.first, variables.contains(letter), let range = part.range(of: core) {
                formulas[range] = core
            }
        }
        // 元の文字列の添字を使い続けるため、書き換えは別の文字列に行う。
        var result = ""
        var cursor = text.startIndex
        var highlightFirst = false
        for (range, latex) in formulas.sorted(by: { $0.key.lowerBound < $1.key.lowerBound }) {
            if cursor == text.startIndex, let changed, !changed.isEmpty, let match = text.range(of: changed) {
                highlightFirst = range.lowerBound <= match.lowerBound && match.upperBound <= range.upperBound
            }
            result += text[cursor..<range.lowerBound]
            result += "$\(latex)$"
            cursor = range.upperBound
        }
        result += text[cursor...]
        return (result, highlightFirst)
    }

    /// 直した LaTeX(区切りなし)。直すところが無い(`0`・`x` だけ)か、読めなければ nil。
    static func latex(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\\"), !trimmed.contains("$") else { return nil }
        guard let tokens = tokenize(trimmed) else { return nil }
        var parser = Parser(tokens: tokens)
        guard let piece = parser.parseList(), parser.atEnd else { return nil }
        let latex = piece.latex
        // 数字・文字・符号だけ(`0`・`-1`・`x`)は文字のままでよい。
        guard latex.contains("\\") || latex.contains("^") || latex.contains("{") else { return nil }
        return latex
    }

    /// 上付きの数字だけで書ける簡単な式(`2a^2 - 8a + 3`・`0 < a < 2 のとき -5`)を、UI の書体のまま読める文字に直す
    /// (`2a² − 8a + 3`)。数式の書体(Latin Modern)で組むと数字だけ明朝のような字になり、周りの UI の字と合わなかった
    /// (2026-12-16)。分数・根号・添字・関数名(`/`・`sqrt`・`_`・`sin` など 2 文字以上の英字)を含む式は直さない(nil)。
    /// 直すところが無ければ nil。
    static func simplePlain(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: { "\\$/_{}|".contains($0) }) else { return nil }
        let chars = Array(trimmed)
        var out = ""
        var index = 0
        var letterRun = 0
        while index < chars.count {
            let char = chars[index]
            if char.isASCII, char.isLetter {
                letterRun += 1
                if letterRun >= 2 { return nil }
            } else {
                letterRun = 0
            }
            switch char {
            case "^":
                var end = index + 1
                var power = ""
                if end < chars.count, chars[end] == "-" { power.append("⁻"); end += 1 }
                while end < chars.count, let digit = superscriptDigits[chars[end]] { power.append(digit); end += 1 }
                guard power.contains(where: { $0 != "⁻" }) else { return nil }
                // 指数が整数で終わらない(`x^2.5`、`10^-3.5`)時は上付きにできないので、数式に任せる。
                if end + 1 < chars.count, chars[end] == ".", chars[end + 1].isNumber { return nil }
                out += power
                index = end
                letterRun = 0
                continue
            case "-": out.append("−")
            case "*": out.append("×")
            case "<" where index + 1 < chars.count && chars[index + 1] == "=": out.append("≤"); index += 2; continue
            case ">" where index + 1 < chars.count && chars[index + 1] == "=": out.append("≥"); index += 2; continue
            default: out.append(char)
            }
            index += 1
        }
        return out == trimmed ? nil : out
    }

    private static let superscriptDigits: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
    ]

    /// 日本語の混じった答え(`0 < a < 2 のとき 2a^2 - 8a + 3、2 ≤ a のとき -5`)の、日本語の間の式を数式に直す。
    /// 前は日本語が混じると全体を文字のまま出し、`a^2` がそのまま見えていた(2026-12-16)。日本語(かな・漢字・全角・句読点)で
    /// 区切った塊ごとに読み、読めた塊だけ `$…$` で囲む。読めない塊は文字のまま。1 つも直らなければ nil。
    static func mixed(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\\"), !trimmed.contains("$") else { return nil }
        var out = ""
        var run = ""
        var converted = false
        func flush() {
            defer { run = "" }
            let core = run.trimmingCharacters(in: .whitespaces)
            guard !core.isEmpty, core.contains(where: { $0.isASCII && ($0.isLetter || $0.isNumber) }) else { out += run; return }
            // 簡単な式は数式にせず、UI の書体の文字で(数字の書体を周りと揃える)。
            if !core.contains(where: { "/_".contains($0) }), !core.contains("sqrt") {
                // 式の中の空白は折らない空白にし、`2 ≤ a` のような式が行の途中で割れないようにする。
                let plain = (simplePlain(run) ?? core).replacingOccurrences(of: " ", with: "\u{00A0}")
                out += run.prefix(while: { $0 == " " }) + plain + String(run.reversed().prefix(while: { $0 == " " }))
                converted = true
                return
            }
            guard let tokens = tokenize(core) else { out += run; return }
            var parser = Parser(tokens: tokens)
            guard let piece = parser.parseList(), parser.atEnd else { out += run; return }
            let leading = run.prefix(while: { $0 == " " })
            let trailing = String(run.reversed().prefix(while: { $0 == " " }))
            out += leading + "$" + piece.latex + "$" + trailing
            converted = true
        }
        for character in trimmed {
            if isJapaneseText(character) {
                flush()
                out.append(character)
            } else {
                run.append(character)
            }
        }
        flush()
        return converted ? out : nil
    }

    private static func isJapaneseText(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(scalar) || (0x4E00...0x9FFF).contains(scalar)
    }

    // MARK: - 字句

    enum Token: Equatable {
        case number(String)
        case word(String)
        /// すでに LaTeX の命令になったもの(π → `\pi`)。
        case symbol(String)
        /// `+ - * / ^ = , < >` と `\le` などの関係。
        case op(String)
        case open(Character)
        case close(Character)
        /// 上付きの数字(`²`)。
        case superscript(String)
        case space
    }

    static let functions: [String] = [
        "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "sqrt", "sin", "cos", "tan", "cot", "sec", "csc", "log", "exp", "abs", "ln",
    ]

    private static let unicodeSymbols: [Character: Token] = [
        "π": .symbol("\\pi"), "∞": .symbol("\\infty"), "θ": .symbol("\\theta"), "α": .symbol("\\alpha"), "β": .symbol("\\beta"),
        "−": .op("-"), "–": .op("-"), "×": .op("*"), "·": .op("*"), "⋅": .op("*"), "÷": .op("/"),
        "≤": .op("\\le"), "≦": .op("\\le"), "≥": .op("\\ge"), "≧": .op("\\ge"), "≠": .op("\\ne"), "±": .op("\\pm"),
        "（": .open("("), "）": .close(")"), "，": .op(","), "、": .op(","), "　": .space,
    ]

    private static let superscripts: [Character: Character] = [
        "⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9", "⁻": "-",
    ]

    static func tokenize(_ text: String) -> [Token]? {
        let chars = Array(text)
        var tokens: [Token] = []
        var index = 0
        while index < chars.count {
            let char = chars[index]
            if char == " " || char == "\t" {
                if tokens.last != .space { tokens.append(.space) }
                index += 1
            } else if char.isASCII, char.isNumber || char == "." {
                var end = index
                while end < chars.count, chars[end].isASCII, chars[end].isNumber || chars[end] == "." { end += 1 }
                tokens.append(.number(String(chars[index..<end])))
                index = end
            } else if char.isASCII, char.isLetter {
                var end = index
                while end < chars.count, chars[end].isASCII, chars[end].isLetter { end += 1 }
                tokens.append(contentsOf: words(String(chars[index..<end])))
                index = end
            } else if superscripts[char] != nil {
                var end = index
                var value = ""
                while end < chars.count, let next = superscripts[chars[end]] { value.append(next); end += 1 }
                tokens.append(.superscript(value))
                index = end
            } else if let token = unicodeSymbols[char] {
                if token == .space { if tokens.last != .space { tokens.append(.space) } } else { tokens.append(token) }
                index += 1
            } else if "+-*/^=,<>".contains(char) {
                // `<=`・`>=`・`!=` は関係の記号。
                if index + 1 < chars.count, chars[index + 1] == "=", char == "<" || char == ">" {
                    tokens.append(.op(char == "<" ? "\\le" : "\\ge"))
                    index += 2
                } else {
                    tokens.append(.op(String(char)))
                    index += 1
                }
            } else if char == "!", index + 1 < chars.count, chars[index + 1] == "=" {
                tokens.append(.op("\\ne"))
                index += 2
            } else if "([{".contains(char) {
                tokens.append(.open(char))
                index += 1
            } else if ")]}".contains(char) {
                tokens.append(.close(char))
                index += 1
            } else {
                // 日本語・読めない記号: 直さない。
                return nil
            }
        }
        return tokens
    }

    /// 英字の並びを、関数名・`pi`・ただの文字に分ける(`sinx` → sin と x、`2pi` の pi → π)。
    private static func words(_ run: String) -> [Token] {
        var tokens: [Token] = []
        var rest = Substring(run)
        while !rest.isEmpty {
            if let name = functions.first(where: { rest.hasPrefix($0) }) {
                tokens.append(.word(name))
                rest = rest.dropFirst(name.count)
            } else if rest.hasPrefix("pi") {
                tokens.append(.symbol("\\pi"))
                rest = rest.dropFirst(2)
            } else if rest.hasPrefix("theta") {
                tokens.append(.symbol("\\theta"))
                rest = rest.dropFirst(5)
            } else if rest.hasPrefix("inf") && rest.count == 3 {
                tokens.append(.symbol("\\infty"))
                rest = rest.dropFirst(3)
            } else {
                tokens.append(.word(String(rest.first!)))
                rest = rest.dropFirst()
            }
        }
        return tokens
    }

    // MARK: - 組み立て

    struct Piece {
        var latex: String
        /// `( … )` で囲んだ式なら中身(分数の分子・分母、べきの指数では括弧を外す)。
        var inner: String? = nil
        var containsFraction: Bool { latex.contains("\\frac") }
    }

    struct Parser {
        let tokens: [Token]
        var index = 0

        init(tokens: [Token]) { self.tokens = tokens }

        var atEnd: Bool {
            var probe = index
            while probe < tokens.count, tokens[probe] == .space { probe += 1 }
            return probe >= tokens.count
        }

        private mutating func skipSpaces() {
            while index < tokens.count, tokens[index] == .space { index += 1 }
        }

        private func peek() -> Token? {
            var probe = index
            while probe < tokens.count, tokens[probe] == .space { probe += 1 }
            return probe < tokens.count ? tokens[probe] : nil
        }

        /// `a, b` の並び。
        mutating func parseList() -> Piece? {
            guard var result = parseRelation() else { return nil }
            while peek() == .op(",") {
                skipSpaces()
                index += 1
                guard let next = parseRelation() else { return nil }
                result = Piece(latex: result.latex + ",\\ " + next.latex)
            }
            return result
        }

        private mutating func parseRelation() -> Piece? {
            guard var result = parseSum() else { return nil }
            while case .op(let op)? = peek(), ["=", "<", ">", "\\le", "\\ge", "\\ne"].contains(op) {
                skipSpaces()
                index += 1
                guard let next = parseSum() else { return nil }
                result = Piece(latex: result.latex + " " + op + " " + next.latex)
            }
            return result
        }

        private mutating func parseSum() -> Piece? {
            var latex = ""
            if case .op(let sign)? = peek(), sign == "-" || sign == "+" || sign == "\\pm" {
                skipSpaces()
                index += 1
                latex = sign == "\\pm" ? "\\pm " : sign
            }
            guard let first = parseTerm() else { return nil }
            // 単項の符号が付かない 1 つだけの項は、括弧の中身を保つ(分数の分子などで外せるように)。
            if latex.isEmpty, !isSumOperator(peek()) { return first }
            latex += first.latex
            while case .op(let op)? = peek(), op == "+" || op == "-" || op == "\\pm" {
                skipSpaces()
                index += 1
                guard let next = parseTerm() else { return nil }
                latex += (op == "\\pm" ? " \\pm " : op) + next.latex
            }
            return Piece(latex: latex)
        }

        private func isSumOperator(_ token: Token?) -> Bool {
            guard case .op(let op)? = token else { return false }
            return op == "+" || op == "-" || op == "\\pm"
        }

        /// 掛け算・割り算(書かれていない掛け算を含む)。`a/b` は分数にする。
        private mutating func parseTerm() -> Piece? {
            guard var result = parsePower() else { return nil }
            while true {
                let token = peek()
                if token == .op("/") {
                    skipSpaces()
                    index += 1
                    guard let denominator = parsePower() else { return nil }
                    result = Piece(latex: "\\frac{" + (result.inner ?? result.latex) + "}{" + (denominator.inner ?? denominator.latex) + "}")
                } else if token == .op("*") {
                    skipSpaces()
                    index += 1
                    guard let next = parsePower() else { return nil }
                    result = Piece(latex: Self.multiply(result.latex, next.latex))
                } else if startsFactor(token) {
                    guard let next = parsePower() else { return nil }
                    // `(1/2)π` の括弧は分数だけなら外す。
                    let left = result.inner.flatMap { Self.isSingleFraction($0) ? $0 : nil } ?? result.latex
                    result = Piece(latex: Self.multiply(left, next.latex))
                } else {
                    return result
                }
            }
        }

        private func startsFactor(_ token: Token?) -> Bool {
            switch token {
            case .number?, .word?, .symbol?, .open?: true
            default: false
            }
        }

        static func multiply(_ left: String, _ right: String) -> String {
            let leftDigit = left.last?.isNumber ?? false
            let rightDigit = right.first?.isNumber ?? false
            if leftDigit && rightDigit { return left + " \\cdot " + right }
            return left + " " + right
        }

        static func isSingleFraction(_ latex: String) -> Bool {
            guard latex.hasPrefix("\\frac{") else { return false }
            // `\frac{…}{…}` だけで終わっているか(後ろに続きが無い)。
            var depth = 0
            var groups = 0
            var index = latex.index(latex.startIndex, offsetBy: 5)
            while index < latex.endIndex {
                let char = latex[index]
                if char == "{" { depth += 1 }
                if char == "}" {
                    depth -= 1
                    if depth == 0 {
                        groups += 1
                        if groups == 2 { return latex.index(after: index) == latex.endIndex }
                    }
                }
                index = latex.index(after: index)
            }
            return false
        }

        /// べき(`x^2`・`π²`・`e^(2x)`)と単項の符号。
        private mutating func parsePower() -> Piece? {
            if case .op(let sign)? = peek(), sign == "-" {
                skipSpaces()
                index += 1
                guard let next = parsePower() else { return nil }
                return Piece(latex: "-" + next.latex)
            }
            guard var base = parsePrimary() else { return nil }
            while true {
                // 指数は空白を挟まずに続く時だけ(`x ^2` も読むが、空白の後の数字は掛け算)。
                if index < tokens.count, case .superscript(let value) = tokens[index] {
                    index += 1
                    base = Piece(latex: base.latex + "^{" + value + "}")
                } else if peek() == .op("^") {
                    skipSpaces()
                    index += 1
                    skipSpaces()
                    var sign = ""
                    if peek() == .op("-") { index += 1; sign = "-" }
                    guard let exponent = parsePrimary() else { return nil }
                    base = Piece(latex: base.latex + "^{" + sign + (exponent.inner ?? exponent.latex) + "}")
                } else {
                    return base
                }
            }
        }

        private mutating func parsePrimary() -> Piece? {
            skipSpaces()
            guard index < tokens.count else { return nil }
            let token = tokens[index]
            index += 1
            switch token {
            case .number(let value): return Piece(latex: value)
            case .symbol(let value): return Piece(latex: value)
            case .word(let name) where TimelinePlainMath.functions.contains(name): return parseFunction(name)
            case .word(let name): return Piece(latex: name)
            case .open(let char): return parseGroup(opening: char)
            default: return nil
            }
        }

        private mutating func parseGroup(opening: Character) -> Piece? {
            let closing: Character = opening == "(" ? ")" : opening == "[" ? "]" : "}"
            guard let inner = parseList() else { return nil }
            skipSpaces()
            guard index < tokens.count, tokens[index] == .close(closing) else { return nil }
            index += 1
            switch opening {
            case "(":
                let sized = inner.containsFraction
                return Piece(latex: (sized ? "\\left(" : "(") + inner.latex + (sized ? "\\right)" : ")"), inner: inner.latex)
            case "[":
                return Piece(latex: (inner.containsFraction ? "\\left[" : "[") + inner.latex + (inner.containsFraction ? "\\right]" : "]"))
            default:
                return Piece(latex: (inner.containsFraction ? "\\left\\{" : "\\{") + inner.latex + (inner.containsFraction ? "\\right\\}" : "\\}"))
            }
        }

        /// 関数(`sin 4x`・`cos(5x)`・`sin^2 x`・`sqrt(2)`・`abs(x)`)。括弧の無い引数は、次の演算子までの数字・文字・べき。
        private mutating func parseFunction(_ name: String) -> Piece? {
            var head = "\\" + name
            if peek() == .op("^"), name != "sqrt", name != "abs" {
                skipSpaces()
                index += 1
                guard let exponent = parsePrimary() else { return nil }
                head += "^{" + (exponent.inner ?? exponent.latex) + "}"
            }
            if case .open("(")? = peek() {
                skipSpaces()
                index += 1
                guard let group = parseGroup(opening: "("), let inner = group.inner else { return nil }
                switch name {
                case "sqrt": return Piece(latex: "\\sqrt{" + inner + "}")
                case "abs": return Piece(latex: "\\left|" + inner + "\\right|")
                default: return Piece(latex: head + group.latex)
                }
            }
            // 括弧の無い引数: `4x`・`x`・`2π`(掛け算でつながる数字・文字・べき)。
            guard var argument = parseArgumentFactor() else { return nil }
            while index < tokens.count, startsArgument(tokens[index]) {
                guard let next = parseArgumentFactor() else { return nil }
                argument = Piece(latex: Self.multiply(argument.latex, next.latex))
            }
            switch name {
            case "sqrt": return Piece(latex: "\\sqrt{" + argument.latex + "}")
            case "abs": return Piece(latex: "\\left|" + argument.latex + "\\right|")
            default: return Piece(latex: head + " " + argument.latex)
            }
        }

        /// 引数の続き: 空白を挟まない数字・文字・π(`4x`)。
        private func startsArgument(_ token: Token) -> Bool {
            switch token {
            case .number, .symbol: true
            case .word(let name): !TimelinePlainMath.functions.contains(name)
            default: false
            }
        }

        private mutating func parseArgumentFactor() -> Piece? {
            skipSpaces()
            guard index < tokens.count else { return nil }
            switch tokens[index] {
            case .number(let value):
                index += 1
                return withScripts(Piece(latex: value))
            case .symbol(let value):
                index += 1
                return withScripts(Piece(latex: value))
            case .word(let name) where !TimelinePlainMath.functions.contains(name):
                index += 1
                return withScripts(Piece(latex: name))
            case .op("-"):
                index += 1
                return parseArgumentFactor().map { Piece(latex: "-" + $0.latex) }
            default:
                return nil
            }
        }

        private mutating func withScripts(_ base: Piece) -> Piece? {
            var base = base
            while index < tokens.count {
                if case .superscript(let value) = tokens[index] {
                    index += 1
                    base = Piece(latex: base.latex + "^{" + value + "}")
                } else if tokens[index] == .op("^") {
                    index += 1
                    guard let exponent = parsePrimary() else { return nil }
                    base = Piece(latex: base.latex + "^{" + (exponent.inner ?? exponent.latex) + "}")
                } else {
                    break
                }
            }
            return base
        }
    }
}

/// 書く面の上の赤ペンの層。紙の座標の印を、書く面の今の倍率と表示位置で描く(拡大・スクロールしても生徒の線と一緒に動く)。
/// 生徒の線・取り消し・消しゴムには混ぜない別の層で、押せない。
struct TimelineRedPenLayer: View {
    let marks: [TimelineRedPen.Placed]
    let viewport: TimelineInkViewport

    var body: some View {
        let zoom = viewport.zoom
        ZStack(alignment: .topLeading) {
            ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                let rect = viewport.viewRect(mark.rect)
                TimelineRedPenMark(rect: rect, correction: mark.correction, scale: zoom, color: Theme.redPen)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-red-pen")
    }
}

/// 赤ペンの 1 か所: 手書き風の楕円と、その下の短い訂正(式は数式として組む)。`rect` は描く面の座標。
struct TimelineRedPenMark: View {
    let rect: CGRect
    let correction: String
    var scale: CGFloat = 1
    let color: Color

    var body: some View {
        ZStack(alignment: .topLeading) {
            TimelineRedPen.loop(around: rect, padding: 6 * scale)
                .stroke(color, style: StrokeStyle(lineWidth: max(1.5, 2.4 * scale), lineCap: .round, lineJoin: .round))
            if !correction.isEmpty {
                TimelineRichText(text: correction, size: min(28, max(11, 15 * scale)), weight: .bold, color: color)
                    .frame(maxWidth: max(140, 260 * scale), alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .offset(x: max(0, rect.minX - 4 * scale), y: rect.maxY + 8 * scale)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("赤ペン: " + correction)
    }
}

/// iPhone と iPad の縦向きの結果の画面: 送った手書きに赤ペンを重ねて出す(結果の画面では書く面を出さないため)。
/// AI に送った画像は白地にライトモードの色で描いてあるので、画面にはそれを使わず、書いた線をいまの色の設定で描き直す
/// (前は送った画像をそのまま出していて、ダークモードでも白い紙が出ていた。2026-11-14)。線が無い時だけ送った画像を出す。
struct TimelineRedPenPaper: View {
    let answer: TimelineInkAnswer
    let marks: [TimelineRedPen.Placed]

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    /// いまの色の設定で描いた線(透明な地)。色の設定が変わったら描き直す。
    @State private var ink: UIImage?

    private var image: UIImage? { ink ?? UIImage(data: answer.data) }
    /// 描き直した線を出しているか(送った白地の画像のままなら、赤ペンも白地の赤にする)。
    private var isRedrawn: Bool { ink != nil }

    var body: some View {
        Group {
            if let image {
                let bounds = answer.frame.bounds
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .background(isRedrawn ? Theme.hairline.opacity(0.35) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.hairline, lineWidth: 1))
                    .overlay(alignment: .topLeading) {
                        GeometryReader { proxy in
                            let scale = bounds.width > 0 ? proxy.size.width / bounds.width : 1
                            ZStack(alignment: .topLeading) {
                                ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                                    let rect = CGRect(x: (mark.rect.minX - bounds.minX) * scale, y: (mark.rect.minY - bounds.minY) * scale,
                                                      width: mark.rect.width * scale, height: mark.rect.height * scale)
                                    TimelineRedPenMark(rect: rect, correction: mark.correction, scale: max(0.6, scale),
                                                       color: isRedrawn ? Theme.redPen : Theme.redPenOnPaper)
                                }
                            }
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                        }
                        .allowsHitTesting(false)
                    }
                    // 下の端の印の訂正が、次の行に重ならないように空ける。
                    .padding(.bottom, 32)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("timeline-red-pen")
            }
        }
        .onChange(of: colorScheme, initial: true) { _, scheme in ink = Self.render(answer, dark: scheme == .dark, scale: displayScale) }
    }

    /// 書いた線を、送った画像と同じ紙の範囲で、透明な地に描く。ダークモードでは PencilKit が黒い線を明るい色にして描く。
    static func render(_ answer: TimelineInkAnswer, dark: Bool, scale: CGFloat) -> UIImage? {
        guard !answer.drawing.isEmpty, let drawing = try? PKDrawing(data: answer.drawing), !drawing.strokes.isEmpty else { return nil }
        var image: UIImage?
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
            // 送った画像と同じく、広い答案は画素の数を抑えて描く(結果の画面で真っ黒にしない)。
            image = drawing.image(from: answer.frame.bounds, scale: min(max(1, scale), TimelineInkExport.scale(for: answer.frame.bounds)))
        }
        return image
    }
}

// MARK: - 解く範囲

/// 固定中に上の帯の下に出す1行: 次に進める小単元と、単元の小単元の合格のマス。
struct TimelineScopeFocus: View {
    let title: String
    let marks: [Bool]

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(Typography.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                .layoutPriority(1)
            TimelineScopeMarks(marks: marks, size: 8)
            Text("\(marks.filter { $0 }.count) / \(marks.count)")
                .font(Typography.caption.monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline-scope-focus")
    }
}

/// 小単元の合格のマス(合格=合格の色、まだ=沈む面)。
struct TimelineScopeMarks: View {
    let marks: [Bool]
    var size: CGFloat = 10

    /// これより多い時は、マスを並べずに短い横棒にする(13 個並べると 170pt ほどになり、行の名前と数字を押し出していた)。
    static let maxSquares = 8

    var body: some View {
        Group {
            if marks.count > Self.maxSquares {
                let passed = marks.filter { $0 }.count
                Capsule().fill(Theme.primaryText.opacity(0.09))
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule().fill(Theme.growthColor)
                                .frame(width: proxy.size.width * CGFloat(passed) / CGFloat(max(1, marks.count)))
                        }
                    }
                    .clipShape(Capsule())
                    .frame(width: size * 6, height: max(4, size * 0.5))
            } else {
                HStack(spacing: 3) {
                    ForEach(Array(marks.enumerated()), id: \.offset) { _, passed in
                        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                            .fill(passed ? Theme.growthColor : Theme.primaryText.opacity(0.09))
                            .frame(width: size, height: size)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// 解く範囲のシート: 先頭に「おまかせ」、その下に科目ごとの単元(単元ホームと同じ順)。選ぶとその単元に固定する。
struct TimelineScopeSheet: View {
    let store: TimelineStore
    /// チップから下へ伸びるプルダウンの中身として出す(見出しで閉じられるようにし、余白を詰める)。
    var asDropdown = false
    /// 中身の高さを知らせる(プルダウンの形を中身の高さで止めるため)。
    var onContentHeight: ((CGFloat) -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: asDropdown ? 16 : 24) {
                if asDropdown {
                    // チップと同じ場所・大きさの見出し(チップがそのまま伸びて一覧になったように見せる)。
                    Button { store.isScopeSheetPresented = false } label: {
                        HStack(spacing: 4) {
                            Text(store.pinnedUnit?.displayTitle ?? "おまかせ").lineLimit(1)
                            Image(systemName: "chevron.up").font(.system(size: 11, weight: .bold))
                        }
                        .font(Typography.sans(size: 15, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(height: 40)
                        .padding(.leading, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("解く範囲を閉じる")
                } else {
                    Text("解く範囲").font(Typography.heading2).foregroundStyle(Theme.primaryText)
                }
                Button { Task { await store.setScope(nil) } } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("おまかせ").font(Typography.sans(size: 16, weight: .bold)).foregroundStyle(Theme.primaryText)
                            Text("単元をまたいで出します").font(Typography.caption).foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        if store.pinnedUnit == nil {
                            Image(systemName: "checkmark").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.accentColor)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    .glassEffect(.regular.tint(store.pinnedUnit == nil ? Theme.accentColor.opacity(0.10) : nil).interactive(),
                                 in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(store.pinnedUnit == nil ? .isSelected : [])
                .accessibilityIdentifier("timeline-scope-auto")
                let duplicated = duplicatedTitles
                ForEach(store.scopeSections) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.subject).font(Typography.caption).foregroundStyle(Theme.secondaryText)
                        VStack(spacing: 0) {
                            ForEach(Array(section.units.enumerated()), id: \.element.id) { index, unit in
                                if index > 0 { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 16) }
                                row(unit, showsDate: duplicated.contains(unit.displayTitle))
                            }
                        }
                        .background(Theme.cardLow.opacity(asDropdown ? 0.44 : 1), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
                    }
                }
            }
            .padding(.horizontal, asDropdown ? 12 : 20)
            .padding(.top, asDropdown ? 0 : 24)
            .padding(.bottom, asDropdown ? 16 : 32)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onContentHeight?($0) }
        }
        .accessibilityIdentifier("timeline-scope-sheet")
    }

    /// 同じ名前の単元(同じ教材を2回撮った時など)。見分けられるように、作った日を添える。
    private var duplicatedTitles: Set<String> {
        var seen: [String: Int] = [:]
        for section in store.scopeSections { for unit in section.units { seen[unit.displayTitle, default: 0] += 1 } }
        return Set(seen.filter { $0.value > 1 }.keys)
    }

    private static func createdLabel(_ iso: String) -> String? {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = parser.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "ja_JP")
        format.dateFormat = "M月d日 H:mm"
        return format.string(from: date) + " に作成"
    }

    private func row(_ unit: WorkbookUnitRecord, showsDate: Bool) -> some View {
        let marks = store.subunitMarks(unit.id)
        let selected = store.pinnedUnit?.id == unit.id
        let untitled = unit.displayTitle == WorkbookUnitTitle.untitled
        let name = VStack(alignment: .leading, spacing: 2) {
            Text(unit.displayTitle)
                .font(Typography.sans(size: 15, weight: selected ? .bold : .medium))
                .foregroundStyle(untitled ? Theme.secondaryText : Theme.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if showsDate, let created = Self.createdLabel(unit.createdAt) {
                Text(created).font(Typography.caption).foregroundStyle(Theme.tertiaryText).lineLimit(1)
            }
        }
        let progress = HStack(spacing: 8) {
            TimelineScopeMarks(marks: marks)
            Text("\(marks.filter { $0 }.count) / \(marks.count)")
                .font(Typography.caption.monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
                .fixedSize()
        }
        let check = Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.accentColor)
        return Button { Task { await store.setScope(unit.id) } } label: {
            // 名前と進みが1行に入らない時(長い名前・大きな文字)は、名前の下に進みを置く。
            // 前は1行に詰めていて、名前が消えて「マスだけの行」になったり、数字が右で切れたりしていた(2026-12-07)。
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    name.fixedSize()
                    Spacer(minLength: 8)
                    progress
                    if selected { check }
                }
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        name
                        progress
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if selected { check }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("timeline-scope-unit-\(unit.id)")
    }
}


// MARK: - 自分で丸付け(iPhone)

/// 「答え」を押した後、問題の下に出す正しい答え。
struct TimelineAnswerCard: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("答え").font(Typography.caption).foregroundStyle(Theme.secondaryText)
            TimelineRichText(text: text, size: 22, plainMath: true)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .struisSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline-answer-card")
    }
}

/// 答えを見た後の「× 違った」「○ 合ってた」。押す回数の多い ○ を、親指の届きやすい右に置く。
struct TimelineSelfGradeBar: View {
    let onGrade: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button { onGrade(false) } label: {
                HStack(spacing: 8) {
                    TimelineMark(correct: false, size: 16)
                    Text("違った")
                }
                .font(Typography.sans(size: 19, weight: .bold))
                .foregroundStyle(Theme.primaryText)
                .frame(maxWidth: .infinity, minHeight: 60)
                .glassEffect(.regular.interactive(), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline-self-wrong")
            Button { onGrade(true) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "circle").font(.system(size: 17, weight: .bold))
                    Text("合ってた")
                }
                .font(Typography.sans(size: 19, weight: .bold))
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 60)
                .glassEffect(.regular.tint(Theme.accentColor).interactive(), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline-self-correct")
        }
    }
}

/// 見直し待ちの数(押すと、5 問の区切りを待たずに見直しへ)。
struct TimelineReviewChip: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                TimelineMark(correct: false, size: 10)
                Text("見直し \(count)").monospacedDigit()
            }
            .font(Typography.sans(size: 12, weight: .bold))
            .foregroundStyle(Theme.primaryText)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Theme.regressColor.opacity(0.16), in: Capsule())
            .overlay(Capsule().stroke(Theme.regressColor.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("見直し待ち \(count)問")
        .accessibilityIdentifier("timeline-review-chip")
    }
}

/// 5 問の区切りに挟む見直しのカード: 違った問題を 1 問ずつ撮ってもらう。
struct TimelineReviewCard: View {
    let cards: [TimelineCardRecord]
    let onShoot: () -> Void
    let onLater: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("見直し").font(Typography.caption).foregroundStyle(Theme.secondaryText)
                    Text("さっき違った \(cards.count) 問を撮ってください")
                        .font(Typography.heading2).foregroundStyle(Theme.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("ノートのその問題のところを、1 問ずつ撮ります。")
                        .font(Typography.body).foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 10) {
                        ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                            row(index + 1, card)
                        }
                    }
                    .padding(.top, 14)
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 8) {
                Button(action: onShoot) {
                    Label("撮る", systemImage: TimelineSymbol.camera)
                        .font(Typography.sans(size: 19, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .glassEffect(.regular.tint(Theme.accentColor).interactive(), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline-review-shoot")
                Button("あとで", action: onLater)
                    .font(Typography.body)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("timeline-review-later")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-review-card")
    }

    private func row(_ number: Int, _ card: TimelineCardRecord) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(Typography.sans(size: 15, weight: .bold)).monospacedDigit()
                .foregroundStyle(Theme.primaryText)
                .frame(width: 28, height: 28)
                .background(Theme.regressColor.opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(card.prompt).font(Typography.body).foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if !card.math.isEmpty { TimelineRichText(text: TimelineMath.wrapped(card.math), size: 18) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .struisSurface()
    }
}

/// 見直しの間だけ預かる、書きかけの答え(カードと線)。
struct TimelineInkStash {
    let cardID: String
    let drawing: PKDrawing
}
