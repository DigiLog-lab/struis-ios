import SwiftUI

enum Typography {
    enum SansFontName: String {
        case regular = "ZenKakuGothicNew-Regular"
        case medium = "ZenKakuGothicNew-Medium"
        case bold = "ZenKakuGothicNew-Bold"

        var systemWeight: UIFont.Weight {
            switch self {
            case .regular: .regular
            case .medium: .medium
            case .bold: .bold
            }
        }
    }

    /// 和欧混植。欧文と数字は SF、和文は Zen Kaku Gothic New。
    /// Zen Kaku の数字は字幅が狭く線が細いので、数字が並ぶ場所(点数・時刻・進み)で素人っぽく見える。
    /// SF を主書体にして Zen Kaku を cascade の先頭に置くと、かな・漢字だけが Zen Kaku に落ちる。
    static func sans(
        size: CGFloat,
        weight: SansFontName = .regular,
        relativeTo textStyle: Font.TextStyle = .body
    ) -> Font {
        Font(sansUIFont(size: size, weight: weight, relativeTo: textStyle))
    }

    /// `sans` と同じ書体の `UIFont`(UIKit で本文を描く所: `NativeMathText`)。Dynamic Type の倍率込み。
    static func sansUIFont(
        size: CGFloat,
        weight: SansFontName = .regular,
        relativeTo textStyle: Font.TextStyle = .body,
        proportional: Bool = true
    ) -> UIFont {
        let latin = UIFont.systemFont(ofSize: size, weight: weight.systemWeight)
        let japanese = japaneseDescriptor(size: size, weight: weight, proportional: proportional)
        let descriptor = latin.fontDescriptor.addingAttributes([.cascadeList: [japanese]])
        let mixed = UIFont(descriptor: descriptor, size: size)
        return UIFontMetrics(forTextStyle: textStyle.uiTextStyle).scaledFont(for: mixed)
    }

    /// 見出しの組み(19pt 以上の太字、palt)で、全角の約物だけを palt なしの字幅に戻す。palt は約物の前後の空きも削るので、
    /// 「最小値は？（a の式で）」の「？」と「（」が、文字組みの約物の詰めと重なってくっついて見えた(2026-12-16 の Dev Box の画面)。
    /// 見出しの組みでない大きさ・太さでは、そのまま返す。
    static func punctuationKept(_ text: AttributedString, size: CGFloat, weight: SansFontName) -> AttributedString {
        guard weight == .bold, size >= headingMinimumSize else { return text }
        let plain = Font(sansUIFont(size: size, weight: weight, proportional: false))
        var out = text
        // 字の属性を変えるだけなので、先に集めた位置はそのまま使える。
        let marks = out.characters.indices.filter { fullWidthPunctuation.contains(out.characters[$0]) }
        for mark in marks { out[mark..<out.characters.index(after: mark)].font = plain }
        return out
    }

    /// 句読点(、。)は palt のまま詰める(見出しで「、」の後ろが浮くのを直すために palt にした)。戻すのは、隣どうしで
    /// くっつく疑問符・感嘆符と括弧だけ。
    private static let fullWidthPunctuation: Set<Character> = [
        "！", "？", "（", "）", "「", "」", "『", "』", "【", "】", "〔", "〕", "［", "］",
    ]

    /// 見出しの大きさ(この大きさ以上の太字は、かなを詰めて組む)。
    static let headingMinimumSize: CGFloat = 19

    /// 和文の書体。本文は Zen Kaku Gothic New。見出し(19pt 以上の太字)だけはヒラギノ角ゴの W6 に palt(かなの詰め)を効かせる。
    /// Zen Kaku Gothic New には palt が無く(フォントの GPOS は kern・mark・mkmk だけ。2026-12-05 に確かめた)、
    /// 太い見出しのかなが等幅で並んで、「ましょう」の小さい「ょ」や「、」の後ろが浮いて見えていた。
    private static func japaneseDescriptor(size: CGFloat, weight: SansFontName, proportional: Bool = true) -> UIFontDescriptor {
        guard weight == .bold, size >= headingMinimumSize else {
            return UIFontDescriptor(fontAttributes: [.name: weight.rawValue])
        }
        // 約物(？・（ など)だけは palt をかけない(`punctuationKept`)。
        guard proportional else { return UIFontDescriptor(fontAttributes: [.name: "HiraginoSans-W6"]) }
        // kTextSpacingType(22)・kAltProportionalTextSelector(5) = OpenType の palt。
        let palt: [UIFontDescriptor.FeatureKey: Int] = [.type: 22, .selector: 5]
        return UIFontDescriptor(fontAttributes: [.name: "HiraginoSans-W6", .featureSettings: [palt]])
    }

    // 斜体のセリフ体(Cormorant Garamond)は 2026-10-30 に全廃した。見出しの小さな欧文・数字もゴシックで組む。
    static let navBrand = sans(size: 17, weight: .bold, relativeTo: .headline)
    static let brand = sans(size: 22, weight: .bold, relativeTo: .title2)
    static let eyebrow = sans(size: 11, weight: .medium, relativeTo: .caption)
    static let counter = sans(size: 28, weight: .bold, relativeTo: .largeTitle)

    /// ロゴマークの横の「Struis」(2026-10-30 に斜体のセリフ体をやめた。オンボーディングとサインインの画面)。
    static let brandName = sans(size: 17, weight: .bold, relativeTo: .headline)
    static let heading1 = sans(size: 26, weight: .bold, relativeTo: .title)
    static let heading2 = sans(size: 22, weight: .bold, relativeTo: .title2)
    static let title = sans(size: 20, weight: .bold, relativeTo: .headline)
    static let body = sans(size: 15, weight: .medium)
    static let bodyEmphasized = sans(size: 15, weight: .medium)
    static let bodyCompact = sans(size: 14, weight: .medium)
    static let caption = sans(size: 12, weight: .medium, relativeTo: .caption)
    static let micro = sans(size: 11, weight: .medium, relativeTo: .caption2)
    static let ordinal = sans(size: 14, weight: .medium, relativeTo: .body)
}

private extension Font.TextStyle {
    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .caption: .caption1
        case .caption2: .caption2
        case .footnote: .footnote
        default: .body
        }
    }
}
