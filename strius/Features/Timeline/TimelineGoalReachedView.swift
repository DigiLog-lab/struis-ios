import CoreMotion
import SwiftUI
import UIKit

// 区切りの結果の画面(2026-12-03。既定で出す。`-timeline-goal-screen NO` で出さない)。iPhone は全画面、iPad はカードで出す。
// 単元ツリー → 到達したスキルの玉 → 次のスキルの玉。次の問題が決まった場合だけ、予告を挟む。
// 液面と接続線を純正の Liquid Glass の背後に置く。出題と学習記録の更新は最後の onNext だけが行う。
struct TimelineGoalResultScreen: View {
    let goal: TimelineGoalReached
    let unitTitle: String?
    let formula: TimelineGoalFormula?
    let intro: TimelineGoalIntro?
    var announcesReview = false
    var reviewSkillID: String?
    var previewWater = false
    let nextLine: String
    let onNext: () -> Void

    /// 落ち始めた点の数・玉に着いた点の数。
    @State private var falling: Int = 0
    @State private var landed: Int = 0
    /// 玉の液体の量(0〜1)。
    @State private var level: Double = 0
    /// 出した所。1: 単元の進み / 2〜4: 数字 / 5: 接続線 / 6: 次の問題。
    @State private var step: Int = 0
    @State private var isSkipped: Bool = false
    @State private var didTapNext = false
    @State private var isIntro = false
    @State private var showsExplanation = false
    @State private var drawn = false
    @State private var isCurveGone = false
    @Namespace private var glass
    @Environment(\.dynamicTypeSize) private var typeSize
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
    @State private var didStart: Bool = false
    @State private var viewHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion: Bool

    @State private var returning = false
    @State private var tracing = false
    @State private var atReview = false
    @State private var reviewReady = false

    private var reviewDrop: TimelineSkillDrop? {
        guard announcesReview,
              var drop = goal.graph.reviewTarget(after: goal.skillID, next: reviewSkillID) else { return nil }
        // この試作の見本台帳に前提スキルの記録がない場合は、確かめ待ちの水位で見せる。
        #if DEBUG && targetEnvironment(simulator)
        if previewWater && SimulatorFixtures.previewScreen != nil && TimelineSkillFill.level(drop.state) == 0 { drop.state = .waiting }
        #endif
        return drop
    }

    private static let ballSize: CGFloat = 150
    private static let dotSize: CGFloat = 14
    private static let dotPitch: CGFloat = 26
    private static let heroHeight: CGFloat = 301
    private static let lastStep: Int = 6
    /// 満ちた時の液体の量。上に空気を少し残す(全部埋めると水面が消えて、傾けても何も変わらない)。
    static var fullLevel: Double {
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
    private var shownLevel: Double {
        if atReview, let drop = reviewDrop { return TimelineSkillFill.level(drop.state) * Self.fullLevel }
        return max(level, level(afterLanding: preLanded))
    }

    /// 動きを遅くする倍率(画面の確かめ用。`STRUIS_GOAL_SCREEN_SLOW=3` で 3 倍の時間をかける)。
    private var slow: Double {
        if announcesReview { return 1.5 }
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

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                        .id("goal-header")
                        .background(Theme.ground.padding(.horizontal, -2000).padding(.top, -2000).padding(.bottom, -8))
                        .zIndex(2)
                    hero.zIndex(1)
                    if isIntro, let intro {
                        Text(intro.explanation)
                            .font(Typography.sans(size: 18, weight: .medium))
                            .foregroundStyle(Theme.primaryText)
                            .multilineTextAlignment(.center)
                            .lineSpacing(9)
                            .frame(maxWidth: .infinity)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                            .opacity(showsExplanation ? 1 : 0)
                            .accessibilityIdentifier("timeline-goal-description")
                    } else {
                        if let intro {
                            Text(intro.name)
                                .font(Typography.sans(size: 16, weight: .bold))
                                .foregroundStyle(Theme.primaryText)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(0.75)
                                .matchedGeometryEffect(id: "skill", in: glass)
                                .frame(maxWidth: .infinity)
                                .padding(.leading, 176)
                                .padding(.top, -12)
                                .opacity(step == Self.lastStep ? 1 : 0)
                        }
                        unitProgress.opacity(isBallShown && !returning ? 1 : 0)
                        // 数字は到達したスキルの記録。復習先の成績としては見せない。
                        if !atReview { numbers.opacity(isBallShown && !returning ? 1 : 0) }
                        if announcesReview {
                            Text("次は復習です")
                                .font(Typography.sans(size: 20, weight: .bold))
                                .foregroundStyle(Theme.primaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 8)
                                .reveal(reviewReady)
                                .accessibilityIdentifier("timeline-review-next")
                        } else if intro == nil && !nextLine.isEmpty { next.reveal(step >= Self.lastStep) }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 24)
            }
            .onChange(of: isIntro) { _, _ in scroll.scrollTo("goal-header", anchor: .top) }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .background(Theme.ground.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { skip() }
        .accessibilityAction(named: "アニメーションをスキップ") { skip() }
        // 操作の層: 「次へ」を Liquid Glass で浮かせる(中身が長い時は、この下を流れる)。
        .safeAreaInset(edge: .bottom, spacing: 0) {
            nextButton.padding(.horizontal, 24).padding(.bottom, 8)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.height } action: { height in viewHeight = height }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: landed)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-goal-reached")
        .task(id: isIntro) {
            if isIntro {
                tilt.stop()
                if !reduceMotion {
                    do { try await Task.sleep(for: .seconds(0.86 * slow)) } catch { return }
                }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) { showsExplanation = true }
            } else {
                await run()
            }
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced {
                tilt.stop()
                if isIntro { showsExplanation = true } else { skip() }
            } else if !isIntro { tilt.start() }
        }
        .onAppear { if !reduceMotion && !isIntro { tilt.start() } }
        .onDisappear { tilt.stop() }
    }

    // MARK: 運び

    private func run() async {
        guard !didStart else { return }
        didStart = true
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorFixtures.previewScreen == "intro", intro != nil {
            skip()
            isIntro = true
            return
        }
        #endif
        if reduceMotion {
            skip()
            return
        }
        func wait(_ seconds: Double) async -> Bool {
            try? await Task.sleep(for: .seconds(seconds * slow))
            return !Task.isCancelled && !isSkipped && !isIntro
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
        if formula != nil {
            withAnimation(.easeInOut(duration: 0.65 * slow)) { drawn = true }
        }
        guard await wait(formula == nil ? 0.4 : 0.64) else { return }
        withAnimation(.easeOut(duration: 0.22 * slow)) { isDotShown = true }
        guard await wait(0.5) else { return }
        if formula != nil {
            withAnimation(.easeOut(duration: 0.25 * slow)) { isCurveGone = true }
            guard await wait(0.24) else { return }
        }
        for index in goal.dots.indices where index >= preLanded {
            withAnimation(.easeIn(duration: 0.5 * slow)) { falling = index + 1 }
            guard await wait(0.5) else { return }
            landed = index + 1
            withAnimation(.spring(response: 1.0 * slow, dampingFraction: 0.7)) { level = level(afterLanding: index + 1) }
            guard await wait(0.85) else { return }
        }
        withAnimation(.easeOut(duration: 0.8 * slow)) {
            isCalm = true
        }
        let pauses: [Double] = [0.32, 0.18, 0.15, 0.15, 0.32, 0.38]
        for (index, pause) in pauses.enumerated() {
            guard await wait(pause) else { return }
            withAnimation(.easeOut(duration: 0.35 * slow)) { step = index + 1 }
        }
        guard announcesReview else { return }
        guard reviewDrop != nil else { reviewReady = true; return }
        guard await wait(0.65) else { return }
        isTreeGone = false
        guard await wait(0.05) else { return }
        withAnimation(.easeInOut(duration: 0.32 * slow)) {
            returning = true
            isTreeFading = false
            isBallShown = false
        }
        guard await wait(0.34) else { return }
        withAnimation(.smooth(duration: 0.85 * slow)) { isZoomed = false }
        guard await wait(1.05) else { return }
        withAnimation(.easeInOut(duration: 0.92 * slow)) { tracing = true }
        guard await wait(1.05) else { return }
        withAnimation(.easeInOut(duration: 0.24 * slow)) { atReview = true }
        guard await wait(0.32) else { return }
        withAnimation(.smooth(duration: 0.85 * slow)) { isZoomed = true }
        guard await wait(0.82) else { return }
        isCalm = false
        withAnimation(.easeInOut(duration: 0.36 * slow)) {
            isTreeFading = true
            isBallShown = true
            returning = false
        }
        guard await wait(0.4) else { return }
        isTreeGone = true
        withAnimation(.easeOut(duration: 0.5 * slow)) { reviewReady = true; isCalm = true }
    }

    /// 動きを飛ばして、全部出す。
    private func skip() {
        guard !isIntro, step < Self.lastStep || (announcesReview && !reviewReady) else { return }
        isSkipped = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            if announcesReview {
                atReview = reviewDrop != nil
                reviewReady = true
                returning = false
            }
            isCurveGone = true
            falling = goal.dots.count
            landed = goal.dots.count
            level = level(afterLanding: goal.dots.count)
            isCalm = true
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
            if intro != nil && !isIntro {
                skip()
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.85 * slow)) { isIntro = true }
            } else {
                didTapNext = true
                onNext()
            }
        } label: {
            Text(isIntro ? "続ける" : "次へ").font(Typography.sans(size: 19, weight: .bold)).foregroundStyle(Theme.onAccent).frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(Theme.accentColor)
        .accessibilityIdentifier(isIntro ? "timeline-goal-continue" : "timeline-goal-next")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text((isIntro ? intro?.unit : unitTitle) ?? "スキル")
                .font(Typography.caption)
                .foregroundStyle(Theme.secondaryText)
            Group {
                if isIntro, let intro {
                    Text(intro.name)
                        .matchedGeometryEffect(id: "skill", in: glass)
                } else {
                    Text(MathPlainText.preview(atReview ? reviewDrop?.name ?? goal.skillName : goal.skillName))
                        .transition(.opacity.animation(reduceMotion ? nil : .easeOut(duration: 0.22)))
                }
            }
            .font(Typography.sans(size: 30, weight: .bold))
            .foregroundStyle(Theme.primaryText)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: 2. ガラスの玉

    private var hero: some View {
        GeometryReader { proxy in
            let middle: CGFloat = proxy.size.width / 2
            let center = CGPoint(x: middle, y: 167)
            let small = CGPoint(x: middle + 88, y: 277)
            let target = isIntro ? CGPoint(x: middle, y: 151) : small
            let diameter: CGFloat = isIntro ? min(proxy.size.width, 252) : 48
            ZStack(alignment: .topLeading) {
                if isBallShown && !isIntro {
                    if let formula, !isCurveGone {
                        TimelineGoalCurve(formula: formula, drawn: drawn, showsPoint: isDotShown)
                            .frame(width: proxy.size.width)
                            .opacity(drawn ? 1 : 0)
                    }
                    liquid.frame(width: Self.ballSize, height: Self.ballSize).position(center)
                    if !atReview { dots(middle: middle, center: center) }
                }
                if intro != nil {
                    TimelineGoalSkillLink(tip: isIntro ? target : CGPoint(x: small.x, y: small.y - 24),
                                          expanded: isIntro, drawn: step >= 5)
                }
                GlassEffectContainer(spacing: 0) {
                    ZStack {
                        if isBallShown && !isIntro {
                            Color.clear
                                .frame(width: Self.ballSize, height: Self.ballSize)
                                .glassEffect(Glass.clear.interactive(), in: Circle())
                                .glassEffectID("result", in: glass)
                                .position(center)
                        }
                        if intro != nil && step == Self.lastStep {
                            Color.clear
                                .frame(width: diameter, height: diameter)
                                .glassEffect(Glass.clear, in: Circle())
                                .glassEffectID("next", in: glass)
                                .position(target)
                        }
                    }
                }
                if !isTreeGone { tree(width: proxy.size.width, ballCenter: center) }
            }
        }
        .frame(height: intro == nil ? 248 : Self.heroHeight)
        .accessibilityHidden(true)
    }

    /// 最初に出す知識グラフ。区切りに届いたスキルの粒へ寄ると、その粒が玉と同じ大きさ・同じ場所に重なる。
    /// 寄る前は、見出しの下から「次へ」の上までに収まるように縮める。
    @ViewBuilder
    private func tree(width: CGFloat, ballCenter: CGPoint) -> some View {
        let layout: TimelineSkillDropsView = TimelineSkillDropsView(graph: shownGraph, style: .tree(width: width))
        let size: CGSize = layout.treeContentSize
        if let node: CGPoint = layout.treeCenter(of: atReview ? reviewDrop?.id ?? goal.skillID : goal.skillID), size.width > 0, size.height > 0 {
            // 知識グラフを置ける高さ: 見出しの下から「次へ」の上まで。
            let room: CGFloat = max(240, viewHeight - 250)
            let fit: CGFloat = min(1, width / size.width, room / size.height)
            let big: CGFloat = Self.ballSize / layout.treeDropSize
            let rest: CGSize = CGSize(width: (width - size.width * fit) / 2, height: 4)
            let near: CGSize = CGSize(width: ballCenter.x - node.x * big, height: ballCenter.y - node.y * big)
            layout
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .overlay {
                    if returning, let drop = reviewDrop,
                       let source = layout.treeCenter(of: goal.skillID),
                       let target = layout.treeCenter(of: drop.id) {
                        let radius = layout.treeDropSize / 2
                        let line = TimelineDropLine(from: source, to: target, inset: radius + 3)
                        ZStack(alignment: .topLeading) {
                            line.trim(from: 0, to: tracing ? 1 : 0)
                                .stroke(Theme.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            line.trim(from: tracing ? 0.89 : 0, to: tracing ? 1 : 0.01)
                                .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                .shadow(color: Theme.accentColor, radius: 5)
                                .shadow(color: Theme.accentColor, radius: 2)
                            Circle().stroke(Theme.accentColor, lineWidth: 2)
                                .frame(width: radius * 2 + 8, height: radius * 2 + 8)
                                .position(target)
                                .opacity(atReview ? 1 : 0)
                        }
                        .opacity(isZoomed ? 0 : 1)
                    }
                }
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
        guard let target = reviewDrop else { return goal.graph }
        var graph = goal.graph
        for i in graph.drops.indices {
            if graph.drops[i].id == target.id { graph.drops[i].state = target.state }
            if graph.drops[i].id == goal.skillID && isFull { graph.drops[i].state = goal.kind == .settled ? .settled : .waiting }
        }
        return graph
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
            .fill(Theme.accentColor.opacity(TimelineSkillFill.opacity(progress: TimelineSkillFill.progress(fraction: shownLevel / Self.fullLevel))))
            .rotationEffect(.radians(-tilt.angle))
            .clipShape(Circle())
    }

    /// 区切りの判定に使った答案の点。上の列から、1 つずつ玉の中へ落ちる。
    private func dots(middle: CGFloat, center: CGPoint) -> some View {
        ForEach(Array(goal.dots.enumerated()), id: \.offset) { index, dot in
            // これから落とす点(今の答案の分)だけを、玉の真上に並べる。
            let waiting: Int = goal.dots.count - preLanded
            let start: CGPoint = CGPoint(x: middle + (CGFloat(index - preLanded) - CGFloat(waiting - 1) / 2) * Self.dotPitch, y: (formula?.dotY ?? 12) + 24)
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
        opacity(shown ? 1 : 0).offset(y: shown ? 0 : 10).accessibilityHidden(!shown)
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
