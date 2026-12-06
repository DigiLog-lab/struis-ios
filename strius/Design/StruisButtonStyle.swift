import SwiftUI

/// 画面の中に置くボタン(iOS の `.bordered`・`.borderedProminent` の置き換え。2026-12-05)。
/// 既製の形は、淡い銅色の地の小さなカプセルになり、どの画面でも「作りかけ」に見えていた。
/// 角丸の四角にして、補助はカードと同じ明るい面に細い縁、主は銅色の面に上縁の光を付ける。
/// 画面幅いっぱいの主ボタン(`OnboardingPrimaryButton`)はカプセルのまま。
struct StruisButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    let kind: Kind

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    private var minHeight: CGFloat {
        switch controlSize {
        case .mini, .small: 32
        case .large, .extraLarge: 50
        default: 42
        }
    }

    private var radius: CGFloat { controlSize == .large || controlSize == .extraLarge ? 14 : 12 }

    private var glass: Glass {
        switch kind {
        case .primary where isEnabled: .regular.tint(Theme.accentColor).interactive()
        case .primary: .regular
        case .secondary: .regular.interactive()
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .font(Typography.sans(size: controlSize == .small || controlSize == .mini ? 13 : 15, weight: .bold))
            .foregroundStyle(kind == .primary && isEnabled ? Theme.onAccent : (isEnabled ? Theme.primaryText : Theme.tertiaryText))
            .padding(.horizontal, controlSize == .small || controlSize == .mini ? 12 : 16)
            .frame(minHeight: minHeight)
            // 2026-12-06: 色の面ではなく Liquid Glass の質感にする(持ち主の希望)。主は銅色を透かしたガラス、補助は無色のガラス。
            .glassEffect(glass, in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : (kind == .primary ? 1 : 0.5))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: Theme.Duration.quick), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == StruisButtonStyle {
    /// 画面の中の主ボタン(銅色の面)。
    static var struisPrimary: StruisButtonStyle { StruisButtonStyle(kind: .primary) }
    /// 画面の中の補助ボタン(明るい面に細い縁)。
    static var struisSecondary: StruisButtonStyle { StruisButtonStyle(kind: .secondary) }
}
