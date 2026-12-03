import SwiftUI

// 区切りの結果の画面(検討中の見せ方。2026-12-03。`-timeline-goal-screen YES`)。
// - 上の帯の点が 5 つ埋まった(今解いた問題のスキルが「先へ進んでよい」になった)結果の画面で「次へ」を押すと、全画面で開く。
//   上の帯の点の列から広がって開き、この画面の「次へ」で次の問題へ進む。
// - 素材の使い分けは HIG(Materials)の通りにする: Liquid Glass は操作の層だけ(この画面では「次へ」の 1 つ。主な操作なので
//   色を付ける)。中身の層は平らに描く(ガラス・影・グラデーション・飾りの光は使わない)。
// - 中身は上から順に出す。出すのは答案の記録から出る事実だけで、点数・バッジ・褒める言葉・こちらで作った段階の名前は出さない。
//   1. 単元の名前と、区切りに届いたスキルの名前。
//   2. 単元の進み(通ったスキルの数 / スキルの数 と、スキル 1 つが 1 本の棒)。区切りの判定に使った答案の点が 1 つずつ
//      ○ か × に変わり、○ の点が 1 本にまとまって、棒のそのスキルの場所に入る。数が 1 つ増える。
//   3. 数字 3 つ: 解いた問題の数・かかった時間・解いた日の数。
//   4. 次の問題。
// - 「次へ」は最初から押せる(動きが終わるのを待たせない)。画面を押すと、動きを飛ばして全部出す。

struct TimelineGoalResultScreen: View {
    let goal: TimelineGoalReached
    let unitTitle: String?
    /// 次の問題で新しく使うスキルの名前(区切りの直後の 1 枚がある時)。
    let nextLabel: String?
    /// 次の問題の 1 行(下の帯と同じ。無ければ空)。
    let nextLine: String
    let onNext: () -> Void

    /// ○× を出した点の数。
    @State private var tallied: Int = 0
    /// ○ の点が 1 か所に集まったか・棒に入ったか。
    @State private var isGathered: Bool = false
    @State private var isPlaced: Bool = false
    /// 出した所。1〜3: 数字 / 4: 次の問題。
    @State private var step: Int = 0
    @State private var isSkipped: Bool = false
    @State private var didTapNext: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion: Bool

    private static let dotSize: CGFloat = 16
    private static let dotPitch: CGFloat = 26
    private static let barHeight: CGFloat = 10
    /// 点の列と棒を置く欄の高さ(点の列が上、棒が下)。
    private static let trackHeight: CGFloat = 58
    private static let lastStep: Int = 4

    /// 動きを遅くする倍率(画面の確かめ用。`STRUIS_GOAL_SCREEN_SLOW=3` で 3 倍の時間をかける)。
    private var slow: Double {
        #if DEBUG
        if let text: String = ProcessInfo.processInfo.environment["STRUIS_GOAL_SCREEN_SLOW"], let value: Double = Double(text), value > 0 { return value }
        #endif
        return 1
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                header
                progress
                numbers
                if !nextLine.isEmpty { next.reveal(step >= Self.lastStep) }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .background(Theme.ground.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { skip() }
        // 操作の層: 「次へ」だけを Liquid Glass で浮かせる(中身が長い時は、この下を流れる)。
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                guard !didTapNext else { return }
                didTapNext = true
                onNext()
            } label: {
                Text("次へ").font(Typography.sans(size: 17, weight: .bold)).foregroundStyle(Theme.onAccent).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .tint(Theme.accentColor)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            .accessibilityIdentifier("timeline-goal-next")
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: tallied)
        .sensoryFeedback(.impact(weight: .medium), trigger: isPlaced)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-goal-reached")
        .task { await run() }
    }

    // MARK: 運び

    private func run() async {
        guard step == 0, tallied == 0 else { return }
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
            withAnimation(.easeOut(duration: 0.14 * slow)) { tallied = index + 1 }
            guard await wait(0.18) else { return }
        }
        guard await wait(0.3) else { return }
        withAnimation(.easeInOut(duration: 0.32 * slow)) { isGathered = true }
        guard await wait(0.34) else { return }
        withAnimation(.spring(response: 0.5 * slow, dampingFraction: 0.8)) { isPlaced = true }
        guard await wait(0.6) else { return }
        for value in 1...Self.lastStep {
            withAnimation(.easeOut(duration: 0.35 * slow)) { step = value }
            guard await wait(value == Self.lastStep - 1 ? 0.4 : 0.22) else { return }
        }
    }

    /// 動きを飛ばして、全部出す。
    private func skip() {
        guard step < Self.lastStep else { return }
        isSkipped = true
        withAnimation(.easeOut(duration: 0.2)) {
            tallied = goal.dots.count
            isGathered = true
            isPlaced = true
            step = Self.lastStep
        }
    }

    // MARK: 1. 見出し

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(unitTitle ?? "スキル").font(Typography.caption).foregroundStyle(Theme.secondaryText)
            Text(MathPlainText.preview(goal.skillName))
                .font(Typography.sans(size: 30, weight: .bold))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: 2. 単元の進み

    private var progress: some View {
        VStack(alignment: .leading, spacing: 14) {
            (Text("\(isPlaced ? goal.passedCount : max(0, goal.passedCount - 1))").font(Typography.sans(size: 56, weight: .bold)).foregroundStyle(Theme.primaryText)
                + Text(" / \(goal.unit.count)").font(Typography.sans(size: 22, weight: .medium)).foregroundStyle(Theme.secondaryText))
                .monospacedDigit()
                .contentTransition(.numericText())
            track
            Text((unitTitle ?? "この単元") + "のスキル").font(Typography.caption).foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(unitTitle ?? "この単元")のスキル \(goal.unit.count) のうち \(goal.passedCount)")
    }

    /// 点の列(上)と、スキル 1 つが 1 本の棒(下)。○ の点は 1 か所に集まって 1 本になり、棒のそのスキルの場所に入る。
    private var track: some View {
        GeometryReader { proxy in
            let count: Int = max(1, goal.unit.count)
            let gap: CGFloat = count > 14 ? 2 : 4
            let width: CGFloat = max(2, (proxy.size.width - gap * CGFloat(count - 1)) / CGFloat(count))
            // 点が棒に入ったら、点の列の分の高さを畳む(空いた行を残さない)。棒が、点のあった行まで上がる。
            let barY: CGFloat = (isPlaced ? Self.barHeight : Self.trackHeight) - Self.barHeight / 2
            let dotY: CGFloat = Self.dotSize / 2
            let slot: Int = goal.unit.firstIndex { $0.id == goal.skillID } ?? 0
            let slotCenter: CGPoint = CGPoint(x: CGFloat(slot) * (width + gap) + width / 2, y: barY)
            let hub: CGPoint = CGPoint(x: Self.dotSize / 2 + CGFloat(goal.dots.count / 2) * Self.dotPitch, y: dotY)
            ZStack(alignment: .topLeading) {
                ForEach(Array(goal.unit.enumerated()), id: \.offset) { index, drop in
                    Capsule()
                        .fill(isPassed(drop) && drop.id != goal.skillID ? Theme.accentColor : Theme.primaryText.opacity(0.12))
                        .frame(width: width, height: Self.barHeight)
                        .position(x: CGFloat(index) * (width + gap) + width / 2, y: barY)
                }
                ForEach(Array(goal.dots.enumerated()), id: \.offset) { index, dot in
                    let home: CGPoint = CGPoint(x: Self.dotSize / 2 + CGFloat(index) * Self.dotPitch, y: dotY)
                    dotMark(dot, isShown: tallied > index)
                        .frame(width: Self.dotSize, height: Self.dotSize)
                        .position(isGathered && dot == .correct ? hub : home)
                        // × の点は、まとまらずに消える。○ の点は、1 本になったら消す(同じ場所に 1 本が出ている)。
                        .opacity(isGathered && dot != .correct ? 0 : (isPlaced ? 0 : 1))
                }
                Capsule()
                    .fill(Theme.accentColor)
                    .frame(width: isPlaced ? width : Self.dotSize, height: isPlaced ? Self.barHeight : Self.dotSize)
                    .position(isPlaced ? slotCenter : hub)
                    .opacity(isGathered ? 1 : 0)
            }
        }
        .frame(height: isPlaced ? Self.barHeight : Self.trackHeight)
    }

    private func isPassed(_ drop: TimelineSkillDrop) -> Bool { drop.state == .settled || drop.state == .waiting }

    /// 点 1 つ。○× を出す前は地の色の丸、○ は銅色の丸、× は銅色の輪。
    @ViewBuilder
    private func dotMark(_ dot: TimelineGoalDot, isShown: Bool) -> some View {
        if !isShown {
            Circle().fill(Theme.primaryText.opacity(0.12))
        } else if dot == .correct {
            Circle().fill(Theme.accentColor)
        } else {
            Circle().strokeBorder(Theme.accentColor, lineWidth: 2)
        }
    }

    // MARK: 3. 数字

    private var numbers: some View {
        HStack(alignment: .top, spacing: 0) {
            number(shown: step >= 1, label: "解いた問題") { value("\(step >= 1 ? goal.solvedCount : 0)", "問") }
            divider
            number(shown: step >= 2, label: "かかった時間") { time(step >= 2 ? Int(goal.seconds.rounded()) : 0) }
            divider
            number(shown: step >= 3, label: "解いた日") { value("\(step >= 3 ? goal.dayCount : 0)", "日") }
        }
    }

    private var divider: some View {
        Rectangle().fill(Theme.hairline).frame(width: 1, height: 44).padding(.horizontal, 14)
    }

    private func number<Content: View>(shown: Bool, label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            content()
                .foregroundStyle(Theme.primaryText)
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label).font(Typography.caption).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(shown ? 1 : 0.3)
        .accessibilityElement(children: .combine)
    }

    private static let figureFont: Font = Typography.sans(size: 26, weight: .bold)
    private static let unitFont: Font = Typography.sans(size: 13, weight: .medium)

    private func value(_ figure: String, _ unit: String) -> Text {
        Text(figure).font(Self.figureFont) + Text(unit).font(Self.unitFont)
    }

    private func time(_ seconds: Int) -> Text {
        seconds < 60 ? value("\(seconds)", "秒") : value("\(seconds / 60)", "分") + value("\(seconds % 60)", "秒")
    }

    // MARK: 4. 次の問題

    private var next: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
            Text("次の問題").font(Typography.caption).foregroundStyle(Theme.secondaryText).padding(.top, 8)
            if let nextLabel {
                Text(nextLabel).font(Typography.sans(size: 17, weight: .bold)).foregroundStyle(Theme.primaryText).lineLimit(1)
            }
            ProblemCatalogRichText(text: nextLine, font: Typography.sans(size: 16, weight: .medium), katexFontSize: 15,
                                   color: UIColor(Theme.primaryText), lineLimit: 1, maxKatexHeight: 44)
                .frame(height: 40, alignment: .leading)
                .clipped()
        }
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// 順に出す欄: 出るまでは、場所だけを取って見せない。
    func reveal(_ shown: Bool) -> some View {
        opacity(shown ? 1 : 0).offset(y: shown ? 0 : 10)
    }
}
