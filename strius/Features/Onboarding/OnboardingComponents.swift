import SwiftUI

/// オンボーディングの見た目の決まり(#40、Design キャンバス「Struis オンボーディング 2026-10-30」)。
enum OnboardingMetrics {
    static let horizontal: CGFloat = 20
    /// iPad の選ぶだけの画面の列の幅。
    static let padColumn: CGFloat = 520
    static let buttonHeight: CGFloat = 52
}

/// 見出しと補足。
struct OnboardingTitle: View {
    let title: String
    var detail: String? = nil
    var size: CGFloat = 26

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Typography.sans(size: size, weight: .bold, relativeTo: .title))
                .foregroundStyle(Theme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(Typography.sans(size: 15, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 主ボタン(銅色のガラス)。
struct OnboardingPrimaryButton: View {
    let title: String
    var symbol: String? = nil
    var isEnabled = true
    var identifier: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).font(.system(size: 16, weight: .semibold)) }
                Text(title).font(Typography.sans(size: 16, weight: .bold, relativeTo: .headline))
            }
            .frame(maxWidth: .infinity, minHeight: OnboardingMetrics.buttonHeight - 16)
        }
        // 既製の Liquid Glass に任せる(押せない間の色も iOS が決める)。
        .modifier(StruisPrimaryGlass())
        .controlSize(.large)
        .disabled(!isEnabled)
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// 主ボタンの面: 平らな塗りにせず、上をわずかに明るく、上縁に光、下に銅色の柔らかい影を落とす(カードの面と同じ作り)。
struct StruisPrimaryCapsule: View {
    var isEnabled = true

    var body: some View {
        // 2026-12-06: 色の面ではなく Liquid Glass。押せない間は無色のガラス。
        Color.clear.glassEffect(isEnabled ? .regular.tint(Theme.accentColor) : .regular, in: Capsule())
    }
}

/// 補助ボタンの面: 無色のガラス。主ボタンより一段弱く見せる。
struct StruisSecondaryCapsule: View {
    var body: some View {
        Color.clear.glassEffect(.regular, in: Capsule())
    }
}

/// 補助ボタン(カードと同じ面に細い縁)。
struct OnboardingSecondaryButton: View {
    let title: String
    var symbol: String? = nil
    var identifier: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .semibold)) }
                Text(title).font(Typography.sans(size: 15, weight: .medium))
            }
            .frame(maxWidth: .infinity, minHeight: OnboardingMetrics.buttonHeight - 16)
        }
        .buttonStyle(.glass)
        .tint(Theme.primaryText)
        .controlSize(.large)
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// 文字だけのボタン(「別の問題にする」「ないので進む」)。
struct OnboardingTextButton: View {
    let title: String
    var identifier: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typography.sans(size: 14, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// 丸い選択肢(学年・次のテストまで・知らせる時間)。選ぶと銅色。
struct OnboardingPill: View {
    let title: String
    let isSelected: Bool
    var height: CGFloat = OnboardingMetrics.buttonHeight
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typography.sans(size: 15, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? Theme.onAccent : Theme.primaryText)
                .frame(maxWidth: .infinity, minHeight: height)
                // 2026-12-06: 選択肢も Liquid Glass(選んだものは銅色のガラス、ほかは無色のガラス)。
                .glassEffect(isSelected ? .regular.tint(Theme.accentColor).interactive() : .regular.interactive(), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// 小さい丸い選択肢(やり直す単元・科目の例)。
struct OnboardingChip: View {
    let title: String
    var isSelected = false
    var tinted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typography.sans(size: 14, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? Theme.onAccent : Theme.primaryText)
                .padding(.horizontal, 15)
                .frame(minHeight: tinted ? 34 : 40)
                .background(isSelected ? AnyShapeStyle(Theme.accentColor) : (tinted ? AnyShapeStyle(Theme.accentColor.opacity(0.18)) : AnyShapeStyle(Theme.card)), in: Capsule())
                .overlay { Capsule().strokeBorder(isSelected || tinted ? Color.clear : Theme.hairline, lineWidth: 1) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// 情報のチップ(「テストまで 2週間くらい」)。
struct OnboardingInfoChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Typography.sans(size: 13, weight: .medium))
            .foregroundStyle(Theme.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Theme.accentColor.opacity(0.18), in: Capsule())
    }
}

/// 淡い銅色の地の注意書き(鍵・保護者)。
struct OnboardingNote: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.primaryText)
                .frame(width: 20)
            Text(text)
                .font(Typography.sans(size: 13, weight: .medium))
                .foregroundStyle(Theme.primaryText)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

/// 一覧のカード(項目の間に細い線)。
struct OnboardingListCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .struisSurface(radius: Theme.Radius.cardLarge)
    }
}

/// 太字の見出しと説明の 1 行(規約の要点・写真の扱い)。
struct OnboardingPointRow: View {
    var symbol: String? = nil
    let title: String
    let detail: String
    var showsDivider = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.accentColor)
                        .frame(width: 22)
                        .padding(.top, 1)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(Typography.sans(size: 15, weight: .bold)).foregroundStyle(Theme.primaryText)
                    Text(detail).font(Typography.sans(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 14)
            if showsDivider { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
        .padding(.horizontal, 18)
        .accessibilityElement(children: .combine)
    }
}

/// 戻る(左上)。
struct OnboardingBackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("戻る")
        .accessibilityIdentifier("onboarding-back")
    }
}

/// 1 画面の骨組み: 上に戻る(とお試しの数)、中に本文(長ければ動かせる)、下にボタン。iPad は幅 520pt の列を中央に置く。
struct OnboardingScaffold<Content: View, Footer: View>: View {
    var onBack: (() -> Void)? = nil
    var badge: String? = nil
    var showsBrand = false
    var isPad = false
    var columnWidth: CGFloat = OnboardingMetrics.padColumn
    var centersVertically = false
    @State private var viewportHeight: CGFloat = 0
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    /// ホームの「単元を作る」(#132)のシートでは、上の帯の右に閉じるボタンを出す。
    @Environment(\.onboardingClose) private var onClose

    /// 戻る・ロゴ・お試しの数・閉じるのどれも無い画面は、上の帯を詰めて見出しを上に置く。
    private var hasHeader: Bool { onBack != nil || showsBrand || badge != nil || onClose != nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let onBack {
                    OnboardingBackButton(action: onBack).padding(.leading, -12)
                } else if showsBrand {
                    StruisBrandHeader()
                }
                Spacer()
                if let badge {
                    Text(badge)
                        .font(Typography.sans(size: 12, weight: .medium))
                        .foregroundStyle(Theme.primaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Theme.accentColor.opacity(0.18), in: Capsule())
                        .accessibilityIdentifier("onboarding-trial-badge")
                }
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.secondaryText)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, -12)
                    .accessibilityLabel("閉じる")
                    .accessibilityIdentifier("unit-creation-close")
                }
            }
            .frame(height: hasHeader ? 44 : 0)
            .padding(.top, hasHeader ? 12 : 0)
            .padding(.horizontal, isPad ? 40 : OnboardingMetrics.horizontal)
            .opacity(hasHeader ? 1 : 0)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if centersVertically { Spacer(minLength: 0) }
                    content
                    if centersVertically { Spacer(minLength: 0) }
                }
                .frame(maxWidth: isPad ? columnWidth : .infinity, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, OnboardingMetrics.horizontal)
                .padding(.top, isPad ? 40 : 28)
                .padding(.bottom, 24)
                .frame(minHeight: centersVertically ? viewportHeight : nil)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onGeometryChange(for: CGFloat.self) { centersVertically ? $0.size.height : 0 } action: {
                viewportHeight = $0
            }

            VStack(spacing: 10) { footer }
                .frame(maxWidth: isPad ? min(columnWidth, 400) : .infinity)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, OnboardingMetrics.horizontal)
                .padding(.bottom, 12)
        }
        .background(Theme.ground.ignoresSafeArea())
    }
}

/// 教材の読み取り・お試しの出題・計画作成で、実際の進捗を見出しの下に置く。
struct OnboardingWait<Progress: View>: View {
    let title: String
    let mathematics: Bool
    @ViewBuilder let progress: Progress

    var body: some View {
        VStack(spacing: 14) {
            StudyLoupe(mathematics: mathematics, width: 280)
            Text(title)
                .font(Typography.sans(size: 26, weight: .bold, relativeTo: .title))
                .foregroundStyle(Theme.primaryText)
                .accessibilityAddTraits(.isHeader)
            progress
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

struct OnboardingWaitProgress: View {
    let text: String
    let startedAt: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 10) {
                Text(text).font(Typography.sans(size: 15, weight: .medium)).foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(max(0, Int(context.date.timeIntervalSince(startedAt))))秒")
                    .font(Typography.sans(size: 12, weight: .medium)).foregroundStyle(Theme.tertiaryText).monospacedDigit()
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 「中1」「中2」… を 3 つずつ並べる。
struct OnboardingPillGrid: View {
    let options: [String]
    let selection: String?
    var columns = 3
    let onSelect: (String) -> Void

    var body: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach(Array(stride(from: 0, to: options.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(options[start..<min(start + columns, options.count)], id: \.self) { option in
                        OnboardingPill(title: option, isSelected: selection == option) { onSelect(option) }
                    }
                }
            }
        }
    }
}

/// 折り返して並べる(やり直す単元・科目の例)。
struct OnboardingFlow<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        StruisFlowLayout(spacing: 8, lineSpacing: 8) { content }
    }
}

extension EnvironmentValues {
    /// ホームの「単元を作る」のシートを閉じる(オンボーディングでは nil)。
    @Entry var onboardingClose: (() -> Void)? = nil
}
