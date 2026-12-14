import CoreMotion
import SwiftUI
import UIKit

// 区切りの結果の画面(2026-12-03。既定で出す。`-timeline-goal-screen NO` で出さない)。iPhone は全画面、iPad はカードで出す。
// - 上の帯の点が 5 つ埋まった(今解いた問題のスキルが「先へ進んでよい」になった)結果の画面で「次へ」を押すと、全画面で開く。
//   上の帯の点の列から広がって開き、この画面の「次へ」で次の問題へ進む。
// - 主役は、液体が溜まるガラスの玉。玉は本物の Liquid Glass で、液体と、落ちてくる点は、ガラスの「後ろ」に置く
//   (ガラスが、後ろの液体の縁と点を屈折させる)。濃淡・照り返し・ぼかした光は手描きしない(前の版は、ガラスの後ろに何も無くて
//   ガラスらしく見えず、手描きで足していた)。液体は平らな 1 色。
// - ガラスは、この玉と「次へ」(主な操作なので色を付ける)の 2 つだけ。ほかの中身は平らに描く(影・カードを使わない)。
// - 最初に、単元の知識グラフ(今の答案の前の状態)を出す。区切りに届いたスキルの粒へ寄って、その粒が玉になる(2026-12-04。
//   いきなり大きな玉が出ると、小さい点 5 つで満ちる量と釣り合って見えなかった。玉 = そのスキルの粒、と分かるようにする)。
//   玉は、粒に溜まっていた量(今の答案の前)と、粒と同じ薄い銅色から始める。空から始めると、寄った直後に、粒に溜まっていた
//   液体が消えて見えた(2 通りを撮って見比べて、持ち主がこちらに決めた)。
// - 中身は上から順に出す。出すのは答案の記録から出る事実だけで、点数・バッジ・褒める言葉・こちらで作った段階の名前は出さない。
//   1. 単元の名前と、区切りに届いたスキルの名前。
//   2. ガラスの玉。今の答案の点が 1 つ玉に落ちて、最後の分だけ液体が溜まる。先へ進んでよいでは薄い銅色のまま半分まで、
//      定着(日を空けた不意打ちで ○)では半分から満ちて、濃い銅色に変わる(2026-12-14。`TimelineSkillFill`)。
//   3. 単元の進み(通ったスキルの数 / スキルの数 と、スキル 1 つが 1 本の棒)。玉が満ちたら 1 本増える。
//   4. 数字 3 つ: 解いた問題の数・かかった時間・解いた日の数。
//   5. 次の問題。
// - 「次へ」は最初から押せる(動きが終わるのを待たせない)。画面を押すと、動きを飛ばして全部出す。
// - 小ネタ: 端末を傾けると、玉の水面は地面に対して水平のまま残り、少し揺れる(`TimelineGoalTilt`)。満ちた玉は 82% までにして
//   上に空気を残すので、傾けると空気が水準器の泡のように動く。「視差効果を減らす」の設定の時は動かさない。

struct TimelineGoalResultScreen: View {
    let goal: TimelineGoalReached
    let unitTitle: String?
    /// 次の問題で新しく使うスキルの名前(区切りの直後の 1 枚がある時)。
    let nextLabel: String?
    /// 次の問題の 1 行(下の帯と同じ。無ければ空)。
    let nextLine: String
    let onNext: () -> Void

    /// 落ち始めた点の数・玉に着いた点の数。
    @State private var falling: Int = 0
    @State private var landed: Int = 0
    /// 玉の液体の量(0〜1)。
    @State private var level: Double = 0
    /// 出した所。1: 単元の進み / 2〜4: 数字 / 5: 次の問題。
    @State private var step: Int = 0
    @State private var isSkipped: Bool = false
    @State private var didTapNext: Bool = false
    /// 端末の傾き(玉の水面を傾ける)。
    @State private var tilt: TimelineGoalTilt = TimelineGoalTilt()
    /// 液体が溜まり終わって、水面が落ち着いたか(落ち着いたら、波を消して平らにする)。
    @State private var isCalm: Bool = false
    /// 知識グラフから粒へ寄る動きの進み。寄った / 玉を出した / 知識グラフを消し始めた / 消し終えた。
    @State private var isZoomed: Bool = false
    @State private var isBallShown: Bool = false
    @State private var isTreeFading: Bool = false
    @State private var isTreeGone: Bool = false
    /// 今の答案の点を、玉の真上に出したか。
    @State private var isDotShown: Bool = false
    /// 液体を濃い銅色にしたか(粒に溜まっていた量から始める時は、満ちるまで薄い銅色)。
    @State private var isDark: Bool = false
    @State private var didStart: Bool = false
    @State private var viewHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion: Bool

    private static let ballSize: CGFloat = 132
    private static let dotSize: CGFloat = 14
    private static let dotPitch: CGFloat = 26
    private static let heroHeight: CGFloat = 196
    private static let lastStep: Int = 5
    /// 満ちた時の液体の量。上に空気を少し残す(全部埋めると水面が消えて、傾けても何も変わらない)。
    private static var fullLevel: Double {
        #if DEBUG
        // 画面の確かめ用(`STRUIS_GOAL_FULL_LEVEL=0.8`): 空気の量を変えて見比べる。
        if let text: String = ProcessInfo.processInfo.environment["STRUIS_GOAL_FULL_LEVEL"], let value: Double = Double(text), (0.5...1).contains(value) { return value }
        #endif
        return 0.82
    }

    /// 最初から玉の中にある点の数(今の答案の前の分)。
    private var preLanded: Int { max(0, goal.dots.count - 1) }
    private var landedCount: Int { max(landed, preLanded) }
    private var fallingCount: Int { max(falling, preLanded) }
    private var shownLevel: Double { max(level, level(afterLanding: preLanded)) }

    /// 動きを遅くする倍率(画面の確かめ用。`STRUIS_GOAL_SCREEN_SLOW=3` で 3 倍の時間をかける)。
    private var slow: Double {
        #if DEBUG
        if let text: String = ProcessInfo.processInfo.environment["STRUIS_GOAL_SCREEN_SLOW"], let value: Double = Double(text), value > 0 { return value }
        #endif
        return 1
    }

    /// 点が全部着いて、玉が満ちたか。
    private var isFull: Bool { landed >= goal.dots.count }

    /// 着いた点から決まる、液体の量。先へ進んでよいは ○ の数で半分まで、定着は半分から満ちる(`TimelineSkillFill`)。
    private func level(afterLanding count: Int) -> Double {
        switch goal.kind {
        case .cleared:
            let correct: Int = goal.dots.prefix(count).filter { $0 == .correct }.count
            return min(1, Double(correct) / Double(TimelineRules.clearNeeded)) * TimelineSkillFill.clearedLevel * Self.fullLevel
        case .settled:
            return (count >= goal.dots.count ? 1 : TimelineSkillFill.clearedLevel) * Self.fullLevel
        }
    }

    /// 溜まり終えた時に濃くするか(定着だけ。先へ進んでよいは薄い銅色のまま半分で止める)。
    private var darkens: Bool { goal.kind == .settled }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                // 粒へ寄る間、知識グラフの上の方の粒と名前は、見出しの下をくぐって外へ出る(見出しの上を通ると、見出しが隠れた)。
                header
                    .background(Theme.ground.padding(.horizontal, -2000).padding(.top, -2000).padding(.bottom, -12))
                    .zIndex(2)
                hero.zIndex(1)
                unitProgress.opacity(isBallShown ? 1 : 0)
                numbers.opacity(isBallShown ? 1 : 0)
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
        // 操作の層: 「次へ」を Liquid Glass で浮かせる(中身が長い時は、この下を流れる)。
        .safeAreaInset(edge: .bottom, spacing: 0) {
            nextButton.padding(.horizontal, 24).padding(.bottom, 8)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.height } action: { height in viewHeight = height }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: landed)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-goal-reached")
        .task { await run() }
        .onAppear { if !reduceMotion { tilt.start() } }
        .onDisappear { tilt.stop() }
    }

    // MARK: 運び

    private func run() async {
        guard !didStart else { return }
        didStart = true
        if reduceMotion {
            skip()
            return
        }
        func wait(_ seconds: Double) async -> Bool {
            try? await Task.sleep(for: .seconds(seconds * slow))
            return !Task.isCancelled && !isSkipped
        }
        // 知識グラフを見せてから、区切りに届いたスキルの粒へ寄る。寄り切った所で、粒の下に玉を出し、知識グラフを消す。
        guard await wait(0.8) else { return }
        withAnimation(.spring(response: 0.55 * slow, dampingFraction: 0.8)) { isZoomed = true }
        guard await wait(0.6) else { return }
        isBallShown = true
        withAnimation(.easeOut(duration: 0.35 * slow)) { isTreeFading = true }
        guard await wait(0.4) else { return }
        isTreeGone = true
        // 寄り切って玉だけになってから、ひと呼吸おいて、今の答案の点を出して落とす。寄った直後に液体が溜まると、何が起きたのかを
        // 目で追えなかった(2026-12-04)。点が出る → 落ちる → 液体が上がる → 色が濃くなる、を 1 つずつ見せる。
        guard await wait(0.5) else { return }
        withAnimation(.easeOut(duration: 0.25 * slow)) { isDotShown = true }
        guard await wait(0.5) else { return }
        for index in goal.dots.indices where index >= preLanded {
            withAnimation(.easeIn(duration: 0.5 * slow)) { falling = index + 1 }
            guard await wait(0.5) else { return }
            landed = index + 1
            withAnimation(.spring(response: 1.0 * slow, dampingFraction: 0.7)) { level = level(afterLanding: index + 1) }
            guard await wait(0.85) else { return }
        }
        withAnimation(.easeOut(duration: 0.8 * slow)) {
            isCalm = true
            isDark = darkens
        }
        let pauses: [Double] = [0.7, 0.45, 0.22, 0.22, 0.4]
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
            isCalm = true
            isDark = darkens
            isZoomed = true
            isBallShown = true
            isTreeFading = true
            isTreeGone = true
            isDotShown = true
            step = Self.lastStep
        }
    }

    // MARK: 1. 見出し

    private var nextButton: some View {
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
        .accessibilityIdentifier("timeline-goal-next")
    }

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

    // MARK: 2. ガラスの玉

    private var hero: some View {
        GeometryReader { proxy in
            let middle: CGFloat = proxy.size.width / 2
            let center: CGPoint = CGPoint(x: middle, y: Self.heroHeight - Self.ballSize / 2 - 6)
            ZStack(alignment: .topLeading) {
                // 後ろから順に: 液体 → 点 → ガラス。玉の中に入った点は、ガラス越しに見える。ガラスは透明寄り(`Glass.clear`)。
                // 標準のガラスの後ろに置くと液体がぼやけて濃淡に見え、ガラスの上に液体を描くとガラスが液体に何もしなかった
                // (2026-12-03 に 3 通りを撮って見比べて、持ち主がこれに決めた)。
                if isBallShown {
                    liquid.frame(width: Self.ballSize, height: Self.ballSize).position(center)
                    dots(middle: middle, center: center)
                    Color.clear
                        .frame(width: Self.ballSize, height: Self.ballSize)
                        .glassEffect(Glass.clear.interactive(), in: Circle())
                        .position(center)
                }
                if !isTreeGone { tree(width: proxy.size.width, ballCenter: center) }
            }
        }
        .frame(height: Self.heroHeight)
        .accessibilityHidden(true)
    }

    /// 最初に出す知識グラフ。区切りに届いたスキルの粒へ寄ると、その粒が玉と同じ大きさ・同じ場所に重なる。
    /// 寄る前は、見出しの下から「次へ」の上までに収まるように縮める。
    @ViewBuilder
    private func tree(width: CGFloat, ballCenter: CGPoint) -> some View {
        let layout: TimelineSkillDropsView = TimelineSkillDropsView(graph: shownGraph, style: .tree(width: width))
        let size: CGSize = layout.treeContentSize
        if let node: CGPoint = layout.treeCenter(of: goal.skillID), size.width > 0, size.height > 0 {
            // 知識グラフを置ける高さ: 見出しの下から「次へ」の上まで。
            let room: CGFloat = max(240, viewHeight - 250)
            let fit: CGFloat = min(1, width / size.width, room / size.height)
            let big: CGFloat = Self.ballSize / layout.treeDropSize
            let rest: CGSize = CGSize(width: (width - size.width * fit) / 2, height: 4)
            let near: CGSize = CGSize(width: ballCenter.x - node.x * big, height: ballCenter.y - node.y * big)
            layout
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .scaleEffect(isZoomed ? big : fit, anchor: .topLeading)
                .offset(isZoomed ? near : rest)
                .opacity(isTreeFading ? 0 : 1)
                .allowsHitTesting(false)
        }
    }

    /// 最初に出す知識グラフ。画面の確かめ用(`STRUIS_GOAL_GRAPH_DEMO=big`)に、スキルの多い単元の形(7 段・24 個)に差し替えられる。
    private var shownGraph: TimelineSkillDropGraph {
        #if DEBUG
        if ProcessInfo.processInfo.environment["STRUIS_GOAL_GRAPH_DEMO"] == "big" { return Self.bigGraph(focus: goal.skillID, name: goal.skillName) }
        #endif
        return goal.graph
    }

    #if DEBUG
    private static func bigGraph(focus: String, name: String) -> TimelineSkillDropGraph {
        let widths: [Int] = [2, 4, 5, 4, 4, 3, 2]
        var drops: [TimelineSkillDrop] = []
        var links: [TimelineSkillDropLink] = []
        for (layer, width) in widths.enumerated() {
            for row in 0..<width {
                let isFocus: Bool = layer == 3 && row == 1
                let state: TimelineSkillDropState = isFocus ? .open(0.675) : (layer < 2 ? .settled : (layer == 2 ? .waiting : (layer == 3 && row == 0 ? .open(0.45) : .closed)))
                let id: String = isFocus ? focus : "demo.\(layer).\(row)"
                drops.append(TimelineSkillDrop(id: id, name: isFocus ? name : "スキル \(layer + 1)-\(row + 1)", state: state, isFocus: isFocus, layer: layer, row: row))
                if layer > 0 {
                    let above: Int = widths[layer - 1]
                    for parent in Set([min(above - 1, row * above / width), min(above - 1, (row + 1) * above / width)]) {
                        let from: String = layer - 1 == 3 && parent == 1 ? focus : "demo.\(layer - 1).\(parent)"
                        links.append(TimelineSkillDropLink(from: from, to: id))
                    }
                }
            }
        }
        return TimelineSkillDropGraph(drops: drops, links: links.sorted { $0.id < $1.id }, caption: nil)
    }
    #endif

    /// 玉の中の液体。平らな 1 色。端末を傾けた分だけ逆に回して、水面を地面に対して水平に保つ(玉は円なので、回しても量は同じ)。
    /// 揺れている間は、波を少し大きくする。
    private var liquid: some View {
        TimelineGoalLiquid(level: shownLevel, amplitude: (isCalm ? 0 : 4) + tilt.ripple)
            .fill(Theme.accentColor.opacity(isDark ? TimelineSkillFill.settledOpacity(reviews: 0) : TimelineDropSwatch.liquidOpacity))
            .rotationEffect(.radians(-tilt.angle))
            .clipShape(Circle())
    }

    /// 区切りの判定に使った答案の点。上の列から、1 つずつ玉の中へ落ちる。
    private func dots(middle: CGFloat, center: CGPoint) -> some View {
        ForEach(Array(goal.dots.enumerated()), id: \.offset) { index, dot in
            // これから落とす点(今の答案の分)だけを、玉の真上に並べる。
            let waiting: Int = goal.dots.count - preLanded
            let start: CGPoint = CGPoint(x: middle + (CGFloat(index - preLanded) - CGFloat(waiting - 1) / 2) * Self.dotPitch, y: Self.dotSize / 2 + 2)
            // 落ちる先は、玉の中の、その時の水面の少し下。
            let target: CGPoint = CGPoint(x: middle, y: center.y + Self.ballSize / 2 - Self.ballSize * max(0.2, shownLevel) + 10)
            Group {
                if dot == .correct {
                    Circle().fill(Theme.accentColor)
                } else {
                    Circle().strokeBorder(Theme.accentColor, lineWidth: 2)
                }
            }
            .frame(width: Self.dotSize, height: Self.dotSize)
            .position(fallingCount > index ? target : start)
            .opacity(landedCount > index || !isDotShown ? 0 : 1)
        }
    }

    // MARK: 3. 単元の進み

    private var unitProgress: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text((unitTitle ?? "この単元") + "のスキル").font(Typography.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                Spacer(minLength: 12)
                (Text("\(step >= 1 || goal.kind == .settled ? goal.passedCount : max(0, goal.passedCount - 1))").font(Typography.sans(size: 20, weight: .bold)).foregroundStyle(Theme.primaryText)
                    + Text(" / \(goal.unit.count)").font(Typography.sans(size: 14, weight: .medium)).foregroundStyle(Theme.secondaryText))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            HStack(spacing: goal.unit.count > 14 ? 2 : 4) {
                ForEach(goal.unit) { drop in
                    Capsule().fill(isBarFilled(drop) ? Theme.accentColor : Theme.primaryText.opacity(0.12)).frame(height: 8)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(unitTitle ?? "この単元")のスキル \(goal.unit.count) のうち \(goal.passedCount)")
    }

    /// 棒を塗るか。通ったスキルは銅色。今届いたスキルの棒は、玉が満ちた後に塗る。
    private func isBarFilled(_ drop: TimelineSkillDrop) -> Bool {
        // 定着の時は、先へ進んでよいの時にもう塗ってある。
        if drop.id == goal.skillID { return goal.kind == .settled || step >= 1 }
        return drop.state == .settled || drop.state == .waiting
    }

    // MARK: 4. 数字

    private var numbers: some View {
        HStack(alignment: .top, spacing: 0) {
            number(shown: step >= 2, label: "解いた問題") { value("\(step >= 2 ? goal.solvedCount : 0)", "問") }
            divider
            number(shown: step >= 3, label: "かかった時間") { time(step >= 3 ? Int(goal.seconds.rounded()) : 0) }
            divider
            number(shown: step >= 4, label: "解いた日") { value("\(step >= 4 ? goal.dayCount : 0)", "日") }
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

    // MARK: 5. 次の問題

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

/// 下から `level`(0〜1)まで満ちた液体(量を動かせる)。水面はゆるい波で、満ちる手前から平らになる。
struct TimelineGoalLiquid: Shape {
    var level: Double
    var amplitude: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(level, amplitude) }
        set {
            level = newValue.first
            amplitude = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path: Path = Path()
        // 空の時は何も描かない(波の分だけ、底に細い筋が出るのを避ける)。
        guard level > 0.001 else { return path }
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

/// 端末の傾きから、玉の水面の傾きを出す(小ネタ)。水面は重力の向きに合わせて水平を保ち、傾けた直後は行き過ぎて揺れ戻る。
/// 傾きは加速度センサーの重力の向きから取る(許可は要らない)。シミュレータにはセンサーが無いので、何も動かない。
@MainActor
@Observable
final class TimelineGoalTilt {
    /// 水面の傾き(ラジアン)。端末を画面の中で時計回りに傾けた角度に、揺れを足したもの。
    private(set) var angle: Double = 0
    /// 揺れの大きさ(0〜5)。波の高さに足す。
    private(set) var ripple: Double = 0

    @ObservationIgnored private var target: Double = 0
    @ObservationIgnored private var velocity: Double = 0
    @ObservationIgnored private var last: Date?
    private let manager: CMMotionManager = CMMotionManager()
    @ObservationIgnored private var demo: Task<Void, Never>?

    /// バネの強さと、揺れの収まりやすさ(弱めの減衰にして、2〜3 回揺れてから止まる)。
    private static let stiffness: Double = 70
    private static let damping: Double = 5.5

    func start() {
        #if DEBUG
        // 画面の確かめ用(`STRUIS_GOAL_TILT_DEMO=秒`): その秒数だけ待ってから、端末を左右に 30 度ずつ傾けたのと同じ値を流す。
        if let text: String = ProcessInfo.processInfo.environment["STRUIS_GOAL_TILT_DEMO"], let delay: Double = Double(text) {
            startDemo(after: delay)
            return
        }
        #endif
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity: CMAcceleration = motion?.gravity else { return }
            let x: Double = gravity.x
            let y: Double = gravity.y
            MainActor.assumeIsolated { self?.feed(deviceX: x, deviceY: y) }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        demo?.cancel()
        demo = nil
    }

    /// 端末の座標の重力を、画面の向きの座標に直す。Core Motion の重力は端末に固定した座標(縦に持った時の右が +x、上が +y)で
    /// 届くが、玉は画面の座標で回す。横向きの画面でそのまま使うと、まっすぐ持っていても 90 度傾いた水面になる。
    nonisolated static func viewGravity(x: Double, y: Double, orientation: UIInterfaceOrientation) -> (x: Double, y: Double) {
        switch orientation {
        case .landscapeRight: return (x: -y, y: x)
        case .landscapeLeft: return (x: y, y: -x)
        case .portraitUpsideDown: return (x: -x, y: -y)
        default: return (x: x, y: y)
        }
    }

    @ObservationIgnored private var orientation: UIInterfaceOrientation = UIInterfaceOrientation.portrait
    @ObservationIgnored private var orientationReadAt: Date = Date.distantPast

    /// 今の画面の向き(回した時に追いつくよう、0.5 秒ごとに読み直す)。
    private func currentOrientation() -> UIInterfaceOrientation {
        let now: Date = Date()
        if now.timeIntervalSince(orientationReadAt) > 0.5 {
            orientationReadAt = now
            let scene: UIWindowScene? = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
            if let scene { orientation = scene.effectiveGeometry.interfaceOrientation }
        }
        return orientation
    }

    /// センサーから届いた重力(端末の座標)を 1 回分受け取る。
    private func feed(deviceX: Double, deviceY: Double) {
        let gravity: (x: Double, y: Double) = Self.viewGravity(x: deviceX, y: deviceY, orientation: currentOrientation())
        feed(x: gravity.x, y: gravity.y)
    }

    /// 重力の向き(画面の座標。画面の下が真下の時は x = 0, y = -1)を 1 回分受け取る。
    private func feed(x: Double, y: Double) {
        // 画面を上に向けて寝かせるほど、画面の中の重力は短くなり、向きが定まらない。短い時は、水平(傾き 0)へ寄せる。
        let strength: Double = min(1, hypot(x, y) / 0.45)
        var raw: Double = atan2(x, -y) * strength
        // 180 度をまたいでも飛ばないように、前の値に近い方の角度にする。
        while raw - target > Double.pi { raw -= 2 * Double.pi }
        while raw - target < -Double.pi { raw += 2 * Double.pi }
        target = raw
        step()
    }

    /// バネを 1 コマ進める。
    private func step() {
        let now: Date = Date()
        let dt: Double = min(1.0 / 20, max(1.0 / 240, last.map { now.timeIntervalSince($0) } ?? 1.0 / 60))
        last = now
        velocity += (Self.stiffness * (target - angle) - Self.damping * velocity) * dt
        angle += velocity * dt
        ripple = min(5, abs(velocity) * 2.5)
    }

    #if DEBUG
    private func startDemo(after delay: Double) {
        demo?.cancel()
        demo = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            let started: Date = Date()
            while !Task.isCancelled {
                let t: Double = Date().timeIntervalSince(started)
                guard t < 18 else { break }
                // 右へ 30 度 → 戻す → 左へ 30 度 → 戻す、を 1.5 秒ずつ繰り返す。傾ける動きは 0.25 秒。最後は戻して終わる。
                let cycle: [Double] = [30, 0, -30, 0]
                let slot: Int = Int(t / 1.5)
                let poses: [Double] = (0..<12).map { $0 == 11 ? 0 : cycle[$0 % cycle.count] }
                let index: Int = min(poses.count - 1, slot)
                let from: Double = index == 0 ? 0 : poses[index - 1]
                let blend: Double = min(1, (t - Double(index) * 1.5) / 0.25)
                let degrees: Double = from + (poses[index] - from) * blend
                let radians: Double = degrees * Double.pi / 180
                self?.feed(x: sin(radians), y: -cos(radians))
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
    #endif
}
