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

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .font(Typography.sans(size: controlSize == .small || controlSize == .mini ? 13 : 15, weight: .bold))
            .foregroundStyle(kind == .primary && isEnabled ? Theme.onAccent : (isEnabled ? Theme.primaryText : Theme.tertiaryText))
            .padding(.horizontal, controlSize == .small || controlSize == .mini ? 12 : 16)
            .frame(minHeight: minHeight)
            .background {
                switch kind {
                case .primary where !isEnabled:
                    // 押せない間は、薄い銅色にせず、色の無い面にする。
                    shape.fill(Theme.primaryText.opacity(0.07))
                case .primary:
                    shape.fill(LinearGradient(colors: [Theme.accentColor.mix(with: .white, by: 0.08), Theme.accentColor], startPoint: .top, endPoint: .bottom))
                        .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.25), .clear], startPoint: .top, endPoint: .center), lineWidth: 1) }
                        .shadow(color: Theme.accentColor.opacity(0.22), radius: 6, y: 3)
                case .secondary:
                    shape.fill(Theme.card)
                        .overlay { shape.strokeBorder(Theme.primaryText.opacity(0.14), lineWidth: 1) }
                        .shadow(color: .black.opacity(0.04), radius: 1, y: 1)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : (kind == .primary ? 1 : 0.5))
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
