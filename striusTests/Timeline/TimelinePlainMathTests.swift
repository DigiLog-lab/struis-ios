import XCTest
@testable import strius

/// 答えの欄: 計算機向けに書かれた式を LaTeX に直す(実機 2026-10-26: `pi^2/8+1` の pi が斜体の p・i になった)。
final class TimelinePlainMathTests: XCTestCase {
    func testInlineRangesAndRepeatedVariables() {
        let second = TimelinePlainMath.conditions("0 ≤ x ≤ a（a > 0）のとき、最小値は？", changed: "a")
        XCTAssertEqual(second.source, #"$0 \le x \le a$（$a > 0$）のとき、最小値は？"#)
        XCTAssertTrue(second.highlightFirst)
        let third = TimelinePlainMath.conditions("a ≤ x ≤ a + 1 のとき、最小値は？（a の式で）", changed: "a ≤ x ≤ a + 1")
        XCTAssertEqual(third.source, #"$a \le x \le a+1$ のとき、最小値は？（$a$ の式で）"#)
        XCTAssertTrue(third.highlightFirst)
        XCTAssertEqual(TimelinePlainMath.inlineConditions(third.source), third.source)
        XCTAssertEqual(TimelinePlainMath.inlineConditions("0 ≤ x ≤ 3"), #"$0 \le x \le 3$"#)
        XCTAssertEqual(TimelinePlainMath.inlineConditions("b ≥ y のとき、b と c"), #"$b \ge y$ のとき、$b$ と c"#)
    }

    func testInlineConditionsLeaveProseAndExistingMathAlone() {
        for source in [#"$0 \le x$（a > 0）"#, #"x \le y"#, "勉強する", "Find x < y", "a ≤", "x < > y"] {
            XCTAssertEqual(TimelinePlainMath.inlineConditions(source), source)
        }
        XCTAssertFalse(TimelinePlainMath.conditions("0 ≤ x ≤ a（a > 0）", changed: "a > 0").highlightFirst)
    }

    func testSpokenFormulaLeavesDisplayAndUnsupportedMathAlone() {
        let phrase = "2 かける かっこ エックス ひく 2 かっことじ の二乗 ひく 5"
        XCTAssertEqual(MathPlainText.spokenFormula("2(x-2)^2-5"), phrase)
        XCTAssertEqual(MathPlainText.spoken("式 $2(x-2)^{2}-5$"), "式 " + phrase)
        XCTAssertEqual(MathPlainText.readable("式 $2(x-2)^2-5$"), "式 " + MathPlainText.convert("2(x-2)^2-5"))
        XCTAssertEqual(MathPlainText.spokenFormula("12x+3"), "12 かける エックス たす 3")
        for raw in ["sin(x)", #"\frac{x}{2}"#, "x^20", "x^2.5", "(x+2", "x++y", "x²²", "2 3"] {
            XCTAssertEqual(MathPlainText.spokenFormula(raw), MathPlainText.convert(raw))
        }
    }

    func testWrittenFormulasBecomeLaTeX() {
        XCTAssertEqual(TimelinePlainMath.latex("pi^2/8+1"), "\\frac{\\pi^{2}}{8}+1")
        XCTAssertEqual(TimelinePlainMath.latex("π²/8 + 1"), "\\frac{\\pi^{2}}{8}+1")
        XCTAssertEqual(TimelinePlainMath.latex("-1/6"), "-\\frac{1}{6}")
        XCTAssertEqual(TimelinePlainMath.latex("-cos(5x)/5"), "-\\frac{\\cos(5 x)}{5}")
        XCTAssertEqual(TimelinePlainMath.latex("(sin 4x + sin 2x)/2"), "\\frac{\\sin 4 x+\\sin 2 x}{2}")
        XCTAssertEqual(TimelinePlainMath.latex("(1/2){sin 8x + sin(-2x)}"), "\\frac{1}{2} \\{\\sin 8 x+\\sin(-2 x)\\}")
        XCTAssertEqual(TimelinePlainMath.latex("cos(5π/2) = 0, sin(7π/2) = -1"),
                       "\\cos\\left(\\frac{5 \\pi}{2}\\right) = 0,\\ \\sin\\left(\\frac{7 \\pi}{2}\\right) = -1")
        XCTAssertEqual(TimelinePlainMath.latex("sqrt(2)/2"), "\\frac{\\sqrt{2}}{2}")
        XCTAssertEqual(TimelinePlainMath.latex("2*3"), "2 \\cdot 3")
    }

    func testLeavesPlainOrUnreadableTextAlone() {
        // 数字・符号だけは文字のままでよい。
        XCTAssertNil(TimelinePlainMath.latex("0"))
        XCTAssertNil(TimelinePlainMath.latex("-1"))
        // すでに LaTeX・日本語を含む文・英単語は直さない。
        XCTAssertNil(TimelinePlainMath.latex("\\frac{\\pi}{2}+1"))
        XCTAssertNil(TimelinePlainMath.latex("(1/2)π² + sin π(最終値は未記入)"))
        XCTAssertNil(TimelinePlainMath.latex("Yes"))
        XCTAssertNil(TimelinePlainMath.latex("(1/2"))
    }

    /// 簡単な式は数式の書体にせず、UI の書体の文字に直す(2026-12-16、数字だけ書体が違って浮いていた)。
    func testDecimalExponentsFallBackToMath() {
        XCTAssertNil(TimelinePlainMath.simplePlain("x^2.5"))
        XCTAssertNil(TimelinePlainMath.simplePlain("10^-3.5"))
        XCTAssertNotEqual(TimelineRichText.answerSource("x^2.5"), "x².5")
    }

    func testSimpleFormulasStayInTheUIFont() {
        let mixed = TimelineRichText.answerSource("0 < a < 2 のとき 2a^2 - 8a + 3、2 ≤ a のとき -5")
        XCTAssertEqual(mixed.replacingOccurrences(of: "\u{00A0}", with: " "), "0 < a < 2 のとき 2a² − 8a + 3、2 ≤ a のとき −5")
        // 式の中の空白は折らない空白(`2 ≤ a` を行の途中で割らない)。
        XCTAssertTrue(mixed.contains("2\u{00A0}≤\u{00A0}a"), mixed)
        XCTAssertEqual(TimelineRichText.answerSource("2x^2-8x+3"), "2x²−8x+3")
        XCTAssertEqual(TimelinePlainMath.simplePlain("x^-1"), "x⁻¹")
        XCTAssertFalse(TimelineRichText.answerSource("2a^2 - 8a + 3").containsCatalogLaTeX)
        // 関数名・分数は数式のまま。
        XCTAssertNil(TimelinePlainMath.simplePlain("pi^2/8+1"))
        XCTAssertNil(TimelinePlainMath.simplePlain("sin^2 x"))
        XCTAssertEqual(TimelineRichText.answerSource("pi^2/8+1"), "$\\frac{\\pi^{2}}{8}+1$")
    }

    /// 日本語の間に分数のある答えは、その式だけを数式にする。
    func testMixedAnswerWrapsOnlyTheHardFormulas() throws {
        let mixed = try XCTUnwrap(TimelinePlainMath.mixed("x = 1/2 のとき 最小値 -3"))
        XCTAssertTrue(mixed.contains("\\frac{1}{2}"), mixed)
        XCTAssertTrue(mixed.contains("のとき"))
        XCTAssertTrue(mixed.hasSuffix("−3"), mixed)
        XCTAssertNil(TimelinePlainMath.mixed("わかりません"))
    }
}
