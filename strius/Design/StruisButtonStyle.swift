import SwiftUI

/// 画面の中に置くボタン(iOS の `.bordered`・`.borderedProminent` の置き換え)。
/// 2026-12-05: 既製の淡い銅色のカプセルが「作りかけ」に見えていたので置き換えた。
/// 2026-12-06: 持ち主の希望で、色の面ではなく Liquid Glass の質感にする。iOS 26 の既製の
/// `.glassProminent`(主)と `.glass`(補助)に任せる。
extension View {
    /// 画面の中の主ボタン(銅色のガラス)。
    func struisPrimaryButton() -> some View {
        modifier(StruisPrimaryGlass()).font(Typography.sans(size: 15, weight: .bold))
    }

    /// 画面の中の補助ボタン(無色のガラス)。
    func struisSecondaryButton() -> some View {
        buttonStyle(.glass)
            .tint(Theme.primaryText)
            .font(Typography.sans(size: 15, weight: .bold))
    }
}

/// 主ボタンのガラス。銅色をどう乗せるかを1か所で決める。
struct StruisPrimaryGlass: ViewModifier {
    /// DEBUG: 色合いの比べ用(`STRUIS_GLASS_VARIANT=clear|deep`。持ち主に見比べてもらうため。決まったら外す)。
    static let variant = ProcessInfo.processInfo.environment["STRUIS_GLASS_VARIANT"] ?? "tint"

    func body(content: Content) -> some View {
        switch Self.variant {
        case "clear":
            // 無色のガラスに、銅色の文字。
            content.buttonStyle(.glass).tint(Theme.accentColor)
        case "deep":
            // 少し深い銅色を渡す(縁の光が橙に転びにくい)。
            content.buttonStyle(.glassProminent).tint(Theme.accentColor.mix(with: .black, by: 0.14))
        default:
            content.buttonStyle(.glassProminent).tint(Theme.accentColor)
        }
    }
}
