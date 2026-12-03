import SwiftUI

// 区切りの結果の画面(検討中の見せ方。2026-12-03。`-timeline-goal-screen YES`)。
// - 上の帯の点が 5 つ埋まった(今解いた問題のスキルが「先へ進んでよい」になった)結果の画面で「次へ」を押すと、全画面で開く。
//   上の帯の点の列から広がって開き、この画面の「次へ」で次の問題へ進む。
// - ゲームの結果の画面と同じ運び(集計 → 数字 → 全体の進み → 次)で、上から順に出す。出すのは答案の記録から出る事実だけで、
//   点数・バッジ・褒める言葉は出さない。
//   1. 単元の名前と、区切りに届いたスキルの名前。
//   2. 大きい粒。区切りの判定に使った答案の点が 1 つずつ粒に落ちて、○ の分だけ液体が溜まる(× の点は溜まらない)。
//      満ちると、粒が「確かめ待ち」になる。
//   3. そのスキルの段階(練習中 → 確かめ待ち → 定着)のどこまで来たか。
//   4. 数字 3 つ: 解いた問題の数・かかった時間・解いた日の数。
//   5. 単元の進み: スキル 1 つが 1 本の棒。1 本増える。
//   6. この先のスキル。次の問題で新しく使うスキルは輪で囲む。
//   7. 次の問題と「次へ」。
// - 「次へ」は最初から押せる(動きが終わるのを待たせない)。画面を押すと、動きを飛ばして全部出す。

struct TimelineGoalResultScreen: View {
    let goal: TimelineGoalReached
    let unitTitle: String?
    /// 次の問題で新しく使うスキルの名前(区切りの直後の 1 枚がある時)。
    let nextLabel: String?
    /// 次の問題の 1 行(下の帯と同じ。無ければ空)。
    let nextLine: String
    let onNext: () -> Void

    /// 落ち始めた点の数・粒に着いた点の数。
    @State private var falling: Int = 0
    @State private var landed: Int = 0
    /// 粒の液体の量(0〜1)。
    @State private var level: Double = 0
    /// 出した所。1: 段階 / 2〜4: 数字 / 5: 単元の進み / 6: この先 / 7: 次の問題。
    @State private var step: Int = 0
    @State private var isSkipped: Bool = false
    @State private var didTapNext: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion: Bool

    private static let dropSize: CGFloat = 124
    private static let dotSize: CGFloat = 14
    private static let dotPitch: CGFloat = 26
    private static let heroHeight: CGFloat = 196
    private static let lastStep: Int = 7

    /// 動きを遅くする倍率(画面の確かめ用。`STRUIS_GOAL_SCREEN_SLOW=3` で 3 倍の時間をかける)。
    private var slow: Double {
        #if DEBUG
        if let text: String = ProcessInfo.processInfo.environment["STRUIS_GOAL_SCREEN_SLOW"], let value: Double = Double(text), value > 0 { return value }
        #endif
        return 1
    }

    /// 点が全部着いて、粒が満ちたか。
    private var isFull: Bool { landed >= goal.dots.count }

    /// 着いた点のうち ○ の数から決まる、液体の量。
    private func level(afterLanding count: Int) -> Double {
        let correct: Int = goal.dots.prefix(count).filter { $0 == .correct }.count
        return min(1, Double(correct) / Double(TimelineRules.clearNeeded))
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.card, Theme.ground], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    hero
                    stages.reveal(step >= 1)
                    numbers
                    unitProgress.reveal(step >= 5)
                    if !goal.ahead.isEmpty { ahead.reveal(step >= 6) }
                }
                .padding(.horizontal, 22)
                .padding(.top, 14)
                .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .contentShape(Rectangle())
        .onTapGesture { skip() }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: landed)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-goal-reached")
        .task { await run() }
    }

    // MARK: 運び

    private func run() async {
        guard step == 0, landed == 0 else { return }
        if reduceMotion {
            skip()
            return
        }
        func wait(_ seconds: Double) async -> Bool {
            try? await Task.sleep(for: .seconds(seconds * slow))
            return !Task.isCancelled && !isSkipped
        }
        guard await wait(0.55) else { return }
        for index in goal.dots.indices {
            withAnimation(.easeIn(duration: 0.26 * slow)) { falling = index + 1 }
            guard await wait(0.26) else { return }
            landed = index + 1
            withAnimation(.spring(response: 0.45 * slow, dampingFraction: 0.62)) { level = level(afterLanding: index + 1) }
            guard await wait(0.08) else { return }
        }
        let pauses: [Double] = [0.45, 0.4, 0.22, 0.22, 0.4, 0.45, 0.4]
        for (index, pause) in pauses.enumerated() {
            guard await wait(pause) else { return }
            withAnimation(.easeOut(duration: 0.35 * slow)) { step = index + 1 }
        }
    }

    /// 動きを飛ばして、全部出す。
    private func skip() {
        guard step < Self.lastStep else { return }
        isSkipped = true
        withAnimation(.easeOut(duration: 0.2)) {
            falling = goal.dots.count
            landed = goal.dots.count
            level = level(afterLanding: goal.dots.count)
            step = Self.lastStep
        }
    }

    // MARK: 1. 見出し

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(unitTitle ?? "スキル").font(Typography.eyebrow).foregroundStyle(Theme.tertiaryText)
            Text(MathPlainText.preview(goal.skillName))
                .font(Typography.sans(size: 28, weight: .bold))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: 2. 大きい粒

    private var hero: some View {
        GeometryReader { proxy in
            let middle: CGFloat = proxy.size.width / 2
            let center: CGPoint = CGPoint(x: middle, y: Self.heroHeight - Self.dropSize / 2 - 6)
            ZStack(alignment: .topLeading) {
                Circle()
                    .fill(Theme.accentColor.opacity(0.10))
                    .frame(width: Self.dropSize + 70, height: Self.dropSize + 70)
                    .blur(radius: 22)
                    .position(center)
                pulse.position(center)
                drop.position(center)
                ForEach(Array(goal.dots.enumerated()), id: \.offset) { index, dot in
                    let start: CGPoint = CGPoint(x: middle + (CGFloat(index) - CGFloat(goal.dots.count - 1) / 2) * Self.dotPitch, y: Self.dotSize / 2 + 2)
                    // 点が落ちた後も、解いた答案の数だけ跡を残す(上が空かないように。○ は薄い丸、× は薄い輪)。
                    Group {
                        if dot == .correct {
                            Circle().fill(Theme.accentColor.opacity(0.22))
                        } else {
                            Circle().strokeBorder(Theme.accentColor.opacity(0.35), lineWidth: 2)
                        }
                    }
                    .frame(width: Self.dotSize, height: Self.dotSize)
                    .position(start)
                    // 落ちる先は、粒の中の、その時の水面の少し下。
                    let target: CGPoint = CGPoint(x: middle, y: center.y + Self.dropSize / 2 - Self.dropSize * max(0.18, level) + 8)
                    Group {
                        if dot == .correct {
                            Circle().fill(Theme.accentColor)
                        } else {
                            Circle().strokeBorder(Theme.accentColor.opacity(0.7), lineWidth: 2)
                        }
                    }
                    .frame(width: Self.dotSize, height: Self.dotSize)
                    .position(falling > index ? target : start)
                    .opacity(landed > index ? 0 : 1)
                }
            }
        }
        .frame(height: Self.heroHeight)
        .accessibilityHidden(true)
    }

    /// 大きい粒。液体が溜まり、満ちると輪郭が点線(確かめ待ち)になる。
    private var drop: some View {
        ZStack {
            // 液体は、下ほど濃くする(平らな 1 色だと、ただの丸に見えた)。
            TimelineGoalLiquid(level: level, amplitude: 4)
                .fill(LinearGradient(colors: [Theme.accentColor.opacity(TimelineDropSwatch.liquidOpacity * 0.7),
                                              Theme.accentColor.opacity(TimelineDropSwatch.liquidOpacity * 1.25)],
                                     startPoint: .top, endPoint: .bottom))
                .clipShape(Circle())
            // ガラスの粒の、左上の照り返しと、縁の影。
            Ellipse()
                .fill(Color.white.opacity(0.45))
                .frame(width: Self.dropSize * 0.36, height: Self.dropSize * 0.16)
                .rotationEffect(.degrees(-32))
                .offset(x: -Self.dropSize * 0.2, y: -Self.dropSize * 0.27)
                .blur(radius: 5)
            Circle()
                .strokeBorder(Theme.accentColor.opacity(0.22), lineWidth: 7)
                .blur(radius: 4)
                .clipShape(Circle())
            Circle().strokeBorder(Theme.accentColor.opacity(0.55), lineWidth: 2).opacity(isFull ? 0 : 1)
            Circle().strokeBorder(Theme.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 6])).opacity(isFull ? 1 : 0)
        }
        .frame(width: Self.dropSize, height: Self.dropSize)
        .glassEffect(.regular, in: Circle())
        .animation(.easeOut(duration: 0.3 * slow), value: isFull)
    }

    private nonisolated struct PulseValue: Sendable {
        var scale: CGFloat = 1
        var opacity: Double = 0
    }

    /// 粒が満ちた時に、1 回広がる輪。
    private var pulse: some View {
        Circle()
            .strokeBorder(Theme.accentColor, lineWidth: 2)
            .frame(width: Self.dropSize + 8, height: Self.dropSize + 8)
            .keyframeAnimator(initialValue: PulseValue(), trigger: isFull && !isSkipped) { view, value in
                view.scaleEffect(value.scale).opacity(value.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0.75, duration: 0.02)
                    LinearKeyframe(0, duration: 0.7 * slow)
                }
                KeyframeTrack(\.scale) {
                    LinearKeyframe(1, duration: 0.02)
                    CubicKeyframe(1.5, duration: 0.7 * slow)
                }
            }
    }

    // MARK: 3. スキルの段階

    private var stages: some View {
        HStack(spacing: 0) {
            stage(.open(0.55), "練習中", isCurrent: false, isReached: true)
            Rectangle().fill(Theme.accentColor.opacity(0.55)).frame(height: 2).padding(.bottom, 22)
            stage(.waiting, "確かめ待ち", isCurrent: true, isReached: true)
            TimelineDropLine(from: CGPoint(x: 0, y: 1), to: CGPoint(x: 400, y: 1))
                .stroke(Theme.primaryText.opacity(0.18), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 5]))
                .frame(height: 2)
                .clipped()
                .padding(.bottom, 22)
            stage(.settled, "定着", isCurrent: false, isReached: false)
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("練習中から確かめ待ちへ。次は定着")
    }

    private func stage(_ state: TimelineSkillDropState, _ text: String, isCurrent: Bool, isReached: Bool) -> some View {
        VStack(spacing: 6) {
            ZStack {
                TimelineDropSwatch(state: state).frame(width: 18, height: 18).opacity(isReached ? 1 : 0.35)
                if isCurrent { Circle().strokeBorder(Theme.accentColor, lineWidth: 2).frame(width: 30, height: 30) }
            }
            .frame(width: 30, height: 30)
            Text(text)
                .font(Typography.sans(size: 11, weight: isCurrent ? .bold : .medium, relativeTo: .caption2))
                .foregroundStyle(isCurrent ? Theme.primaryText : Theme.tertiaryText)
                .fixedSize()
        }
        .frame(width: 72)
    }

    // MARK: 4. 数字

    private var numbers: some View {
        HStack(spacing: 10) {
            number(shown: step >= 2, label: "解いた問題") { value("\(step >= 2 ? goal.solvedCount : 0)", "問") }
            number(shown: step >= 3, label: "かかった時間") { time(step >= 3 ? Int(goal.seconds.rounded()) : 0) }
            number(shown: step >= 4, label: "解いた日") { value("\(step >= 4 ? goal.dayCount : 0)", "日") }
        }
    }

    private func number<Content: View>(shown: Bool, label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            content()
                .foregroundStyle(Theme.primaryText)
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label).font(Typography.micro).foregroundStyle(Theme.tertiaryText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .struisSurface(radius: Theme.Radius.stat)
        .opacity(shown ? 1 : 0.4)
        .accessibilityElement(children: .combine)
    }

    private static let figureFont: Font = Typography.sans(size: 24, weight: .bold)
    private static let unitFont: Font = Typography.sans(size: 12, weight: .medium)

    private func value(_ figure: String, _ unit: String) -> Text {
        Text(figure).font(Self.figureFont) + Text(unit).font(Self.unitFont)
    }

    private func time(_ seconds: Int) -> Text {
        seconds < 60 ? value("\(seconds)", "秒") : value("\(seconds / 60)", "分") + value("\(seconds % 60)", "秒")
    }

    // MARK: 5. 単元の進み

    private var unitProgress: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text((unitTitle ?? "この単元") + "のスキル").font(Typography.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                Spacer(minLength: 12)
                Text("\(step >= 5 ? goal.passedCount : max(0, goal.passedCount - 1)) / \(goal.unit.count)")
                    .font(Typography.ordinal)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            HStack(spacing: 4) {
                ForEach(goal.unit) { drop in
                    Capsule().fill(barColor(drop)).frame(height: 6)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// スキル 1 つの棒の色。定着は銅色、確かめ待ちは薄い銅色、まだ通っていないスキルは地の色。
    private func barColor(_ drop: TimelineSkillDrop) -> Color {
        if drop.id == goal.skillID, step < 5 { return Theme.primaryText.opacity(0.13) }
        switch drop.state {
        case .settled: return Theme.accentColor
        case .waiting: return Theme.accentColor.opacity(0.5)
        case .open, .closed: return Theme.primaryText.opacity(0.13)
        }
    }

    // MARK: 6. この先のスキル

    private var ahead: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("この先").font(Typography.caption).foregroundStyle(Theme.secondaryText)
            HStack(alignment: .top, spacing: 6) {
                ForEach(goal.ahead) { drop in
                    VStack(spacing: 6) {
                        ZStack {
                            TimelineDropSwatch(state: drop.state).frame(width: 28, height: 28)
                            if drop.isFocus { Circle().strokeBorder(Theme.accentColor, lineWidth: 2.5).frame(width: 38, height: 38) }
                        }
                        .frame(width: 38, height: 38)
                        Text(MathPlainText.preview(drop.name))
                            .font(Typography.sans(size: 11, weight: drop.isFocus ? .bold : .medium, relativeTo: .caption2))
                            .foregroundStyle(drop.isFocus ? Theme.primaryText : Theme.secondaryText)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 7. 次の問題と「次へ」

    private var footer: some View {
        VStack(spacing: 12) {
            if !nextLine.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        if let nextLabel {
                            HStack(spacing: 6) {
                                Circle().strokeBorder(Theme.accentColor, lineWidth: 1.5).frame(width: 12, height: 12)
                                Text(nextLabel).font(Typography.sans(size: 13, weight: .bold)).lineLimit(1)
                            }
                        } else {
                            Text("次").font(Typography.sans(size: 13, weight: .bold))
                        }
                        Spacer()
                        Text("Next").font(Typography.ordinal).foregroundStyle(Theme.tertiaryText)
                    }
                    .foregroundStyle(Theme.secondaryText)
                    ProblemCatalogRichText(text: nextLine, font: Typography.sans(size: 16, weight: .medium), katexFontSize: 15,
                                           color: UIColor(Theme.primaryText), lineLimit: 1, maxKatexHeight: 44)
                        .frame(height: 40, alignment: .leading)
                        .clipped()
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .struisSurface(radius: Theme.Radius.card)
                .reveal(step >= Self.lastStep)
                .accessibilityElement(children: .combine)
            }
            Button {
                guard !didTapNext else { return }
                didTapNext = true
                onNext()
            } label: {
                Text("次へ").font(Typography.sans(size: 16, weight: .bold))
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .foregroundStyle(Theme.onAccent).background(Theme.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline-goal-next")
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }
}

private extension View {
    /// 順に出す欄: 出るまでは、場所だけを取って見せない。
    func reveal(_ shown: Bool) -> some View {
        opacity(shown ? 1 : 0).offset(y: shown ? 0 : 10)
    }
}

/// 下から `level`(0〜1)まで満ちた液体(量を動かせる)。水面はゆるい波で、満ちる手前から平らになる。
struct TimelineGoalLiquid: Shape {
    var level: Double
    let amplitude: Double

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path: Path = Path()
        // バネで行き過ぎた分も描けるように、上は少しはみ出してよい(円で切り抜いて使う)。
        let top: CGFloat = rect.maxY - rect.height * level
        let wave: Double = amplitude * min(1, max(0, (1 - level) * 5))
        let steps: Int = 32
        path.move(to: CGPoint(x: rect.minX, y: top))
        for index in 0...steps {
            let t: Double = Double(index) / Double(steps)
            path.addLine(to: CGPoint(x: rect.minX + rect.width * t, y: top + sin(t * Double.pi * 2) * wave))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
