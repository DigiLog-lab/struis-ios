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

/// 主ボタンのガラス。無色のガラスに銅色の文字(2026-12-06 持ち主が選んだ)。
/// 銅色を `tint` でガラスに乗せると、縁の光が橙に転んで色合いが濁った。補助ボタンとの差は文字の色で付ける。
struct StruisPrimaryGlass: ViewModifier {
    func body(content: Content) -> some View {
        content.buttonStyle(.glass).tint(Theme.accentColor)
    }
}
