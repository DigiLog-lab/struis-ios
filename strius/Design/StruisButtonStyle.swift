import SwiftUI

/// 画面の中に置くボタン(iOS の `.bordered`・`.borderedProminent` の置き換え)。
/// 2026-12-05: 既製の淡い銅色のカプセルが「作りかけ」に見えていたので置き換えた。
/// 2026-12-06: 持ち主の希望で、色の面ではなく Liquid Glass の質感にする。
/// `glassEffect` に銅色を自前で混ぜると縁だけ橙に転んで色合いが濁ったので、iOS 26 の既製の
/// `.glassProminent`(主)と `.glass`(補助)に任せ、色は `tint` で銅色を渡すだけにする。
extension View {
    /// 画面の中の主ボタン(銅色のガラス)。
    func struisPrimaryButton() -> some View {
        buttonStyle(.glassProminent)
            .tint(Theme.accentColor)
            .font(Typography.sans(size: 15, weight: .bold))
    }

    /// 画面の中の補助ボタン(無色のガラス)。
    func struisSecondaryButton() -> some View {
        buttonStyle(.glass)
            .tint(Theme.primaryText)
            .font(Typography.sans(size: 15, weight: .bold))
    }
}
