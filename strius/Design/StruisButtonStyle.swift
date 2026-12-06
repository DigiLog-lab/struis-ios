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

/// 主ボタンのガラス。少し深い銅色のガラス(2026-12-06 持ち主が選んだ)。
/// そのままの銅色を `tint` で乗せると、縁の光が橙に転んで色合いが濁った。14% だけ深くすると目立たない。
struct StruisPrimaryGlass: ViewModifier {
    func body(content: Content) -> some View {
        content.buttonStyle(.glassProminent).tint(Theme.accentColor.mix(with: .black, by: 0.14))
    }
}
