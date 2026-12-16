#if DEBUG
import SwiftUI

/// 「頂点の座標」から「最小値」へのつなぎを確かめる見本。起動引数 -goal-intro-lab 専用。
struct GoalIntroLabView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var step: Step = .tree

    private enum Step: Int {
        case tree, zoom, result, curve, vertex, point, drop, splash, progress, link, node
        case intro, explanation, exercise

        /// この場面の開始から次の場面までの秒数と、切り替えに使う動き。
        var transition: (after: Double, next: Step, motion: Animation)? {
            switch self {
            case .tree: (1.2, .zoom, .easeInOut(duration: 0.85))
            case .zoom: (0.64, .result, .easeOut(duration: 0.28))
            case .result: (0.25, .curve, .easeInOut(duration: 0.76))
            case .curve: (0.73, .vertex, .easeOut(duration: 0.2))
            case .vertex: (0.64, .point, .easeInOut(duration: 0.28))
            case .point: (0.24, .drop, .easeIn(duration: 0.53))
            case .drop: (0.53, .splash, .spring(duration: 0.45, bounce: 0.25))
            case .splash: (0.23, .progress, .spring(duration: 0.75, bounce: 0.55))
            case .progress: (0.38, .link, .easeInOut(duration: 0.42))
            case .link: (0.38, .node, .spring(duration: 0.55, bounce: 0.2))
            case .intro: (0.86, .explanation, .easeOut(duration: 0.35))
            case .node, .explanation, .exercise: nil
            }
        }
    }

    private func reached(_ target: Step) -> Bool { step.rawValue >= target.rawValue }
    private var isIntro: Bool { reached(.intro) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                StruisBrandHeader()
                Spacer()
                Button {
                    step = reduceMotion ? .node : .tree
                } label: {
                    Label("最初から", systemImage: "arrow.counterclockwise")
                        .font(Typography.body)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("goal-lab-replay")
            }
            .padding(.top, 8)

            GeometryReader { area in
                let scale = min(area.size.width / 342, area.size.height / 536, 1.25)
                stage
                    .frame(width: 342, height: 536, alignment: .topLeading)
                    .scaleEffect(scale)
                    .position(x: area.size.width / 2, y: area.size.height / 2)
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture {
                if !reached(.node) { step = .node }
            }

            nextButton
                .opacity(step == .exercise ? 0 : 1)
                .allowsHitTesting(step != .exercise)
                .accessibilityHidden(step == .exercise)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .frame(maxWidth: 476, maxHeight: 880)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Theme.primaryText)
        .background(Theme.ground.ignoresSafeArea())
        .task(id: step) {
            let current = step
            guard let transition = current.transition else { return }
            if reduceMotion {
                step = isIntro ? .explanation : .node
                return
            }
            do {
                try await Task.sleep(for: .seconds(transition.after))
                guard step == current else { return }
                withAnimation(transition.motion) { step = transition.next }
            } catch { /* タップで場面を変えたら、前の場面の予約は取り消す。 */ }
        }
    }

    private var nextButton: some View {
        Button {
            if isIntro {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { step = .exercise }
            } else {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.85)) {
                    step = reduceMotion ? .explanation : .intro
                }
            }
        } label: {
            Text(isIntro ? "続ける" : "次へ")
                .font(Typography.sans(size: 19, weight: .bold))
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 30)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(Theme.accentColor)
        .accessibilityIdentifier(isIntro ? "goal-lab-continue" : "goal-lab-next")
    }

    private var stage: some View {
        ZStack(alignment: .topLeading) {
            Text("数学Ⅰ　二次関数")
                .font(Typography.sans(size: 13, weight: .medium))
                .foregroundStyle(Theme.secondaryText)

            Text("スキルのつながり")
                .opacity(reached(.zoom) ? 0 : 1)
                .offset(y: 24)

            HStack(alignment: .center) {
                Text("頂点の座標").lineLimit(1).minimumScaleFactor(0.72)
                Spacer()
                Text("𝑦 = (𝑥 − 2)² − 1")
                    .font(.system(size: 19, design: .serif))
                    .foregroundStyle(Theme.secondaryText)
            }
            .opacity(reached(.result) && !isIntro ? 1 : 0)
            .offset(y: 24)

            if step == .exercise {
                PracticeExample().offset(y: 112)
            } else {
                result.offset(y: 68)
                if !reached(.curve) {
                    tree.frame(width: 342, height: 468, alignment: .topLeading).clipped().offset(y: 68)
                }
                nextOrb.offset(y: 68)
                Text("次は、頂点の座標を使って\n二次関数の最小値を求めます。")
                    .font(Typography.sans(size: 18, weight: .medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .lineSpacing(9)
                    .frame(width: 342)
                    .offset(y: 388)
                    .opacity(step == .explanation ? 1 : 0)
                    .accessibilityHidden(step != .explanation)
                    .accessibilityIdentifier("goal-lab-description")
            }

            // 次の粒の下の名前が、そのまま次の見出しになる。
            Text("最小値")
                .scaleEffect(isIntro ? 1 : 0.5, anchor: .topLeading)
                .offset(x: isIntro ? 0 : 237)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.56), value: isIntro)
                .offset(y: isIntro ? 24 : 379)
                .opacity(reached(.node) ? 1 : 0)
        }
        .font(Typography.sans(size: 30, weight: .bold))
    }

    private var tree: some View {
        let layout = TimelineSkillDropsView(graph: Self.graph, style: .tree(width: 342))
        let size = layout.treeContentSize
        let node = layout.treeCenter(of: "vertex") ?? .zero
        let scale = 150 / layout.treeDropSize
        return layout
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .scaleEffect(reached(.zoom) ? scale : 1, anchor: .topLeading)
            .offset(x: reached(.zoom) ? 171 - node.x * scale : 0,
                    y: reached(.zoom) ? 170 - node.y * scale : 10)
            .opacity(reached(.result) ? 0 : 1)
            .allowsHitTesting(false)
    }

    private static let graph = TimelineSkillDropGraph(drops: [
        .init(id: "square", name: "平方完成", state: .settled, isFocus: false, layer: 0, row: 0),
        .init(id: "shift", name: "グラフの移動", state: .settled, isFocus: false, layer: 0, row: 1),
        .init(id: "vertex", name: "頂点の座標", state: .open(0.75), isFocus: true, layer: 1, row: 0),
        .init(id: "max", name: "最大値", state: .closed, isFocus: false, layer: 2, row: 0),
        .init(id: "min", name: "最小値", state: .closed, isFocus: false, layer: 2, row: 1),
        .init(id: "range", name: "値域", state: .closed, isFocus: false, layer: 3, row: 0),
    ], links: [
        .init(from: "square", to: "vertex"), .init(from: "shift", to: "vertex"),
        .init(from: "vertex", to: "max"), .init(from: "vertex", to: "min"),
        .init(from: "max", to: "range"), .init(from: "min", to: "range"),
    ], caption: nil)

    private var result: some View {
        ZStack(alignment: .topLeading) {
            vertexGraph
                .opacity(reached(.point) ? 0 : 1)
            TimelineGoalLiquid(level: 0.82 * TimelineSkillFill.level(reached(.splash) ? .waiting : .open(0.75)),
                               amplitude: step == .splash ? 9 : 0)
                .fill(Theme.accentColor.opacity(TimelineSkillFill.opacity(reached(.splash) ? .waiting : .open(0.75))))
                .frame(width: 150, height: 150)
                .clipShape(Circle())
                .position(x: 171, y: 170)

            Circle()
                .fill(Theme.accentColor)
                .frame(width: 15, height: 15)
                .scaleEffect(reached(.point) ? 1 : 0.63)
                .position(x: 171, y: reached(.drop) ? 191 : 75)
                .opacity(reached(.vertex) && !reached(.splash) ? 1 : 0)

            orb(diameter: 150).position(x: 171, y: 170)

            Path { path in
                path.move(to: CGPoint(x: 219, y: 227))
                path.addCurve(to: CGPoint(x: 259, y: 256),
                              control1: CGPoint(x: 239, y: 244), control2: CGPoint(x: 259, y: 231))
            }
            .trim(from: 0, to: reached(.link) ? 1 : 0)
            .stroke(Theme.accentColor.opacity(0.8), lineWidth: 1.7)
            summary.offset(y: 350)
        }
        .opacity(reached(.result) && !isIntro ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: isIntro)
        .accessibilityHidden(!reached(.result) || isIntro)
    }

    /// 放物線の頂点と、落ちていく点の始点を重ねる。
    private var vertexGraph: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: 66, y: 55))
                path.addLine(to: CGPoint(x: 264, y: 55))
                path.move(to: CGPoint(x: 99, y: 88))
                path.addLine(to: CGPoint(x: 99, y: 4))
            }
            .stroke(Theme.secondaryText.opacity(0.6), lineWidth: 1)
            Text("𝑥").position(x: 274, y: 55)
            Text("𝑦").position(x: 86, y: 9)
            Text("0").position(x: 87, y: 44)
            Path { path in
                path.move(to: CGPoint(x: 106.2, y: 10.2))
                path.addQuadCurve(to: CGPoint(x: 235.8, y: 10.2), control: CGPoint(x: 171, y: 139.8))
            }
            .trim(from: 0, to: reached(.curve) ? 1 : 0)
            .stroke(Theme.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            Group {
                Path { path in
                    path.move(to: CGPoint(x: 99, y: 75))
                    path.addLine(to: CGPoint(x: 171, y: 75))
                    path.addLine(to: CGPoint(x: 171, y: 55))
                }
                .stroke(Theme.accentColor.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                Text("2").position(x: 171, y: 44)
                Text("−1").position(x: 83, y: 75)
                Text("(2, −1)").font(Typography.body).foregroundStyle(Theme.primaryText)
                    .position(x: 229, y: 77)
            }
            .opacity(reached(.vertex) ? 1 : 0)
        }
        .font(Typography.sans(size: 12, weight: .medium))
        .foregroundStyle(Theme.secondaryText)
        .accessibilityHidden(true)
    }

    private var nextOrb: some View {
        orb(diameter: isIntro ? 252 : 48)
            .scaleEffect(reached(.node) ? 1 : 0.65)
            .position(x: isIntro ? 171 : 259, y: isIntro ? 151 : 280)
            .opacity(reached(.node) ? 1 : 0)
    }

    private func orb(diameter: CGFloat) -> some View {
        // 単色の背景でも透明な玉の厚みが読めるよう、縁の内側に光と銅色を残す。
        let copper = Theme.accentColor
        let light = Color.white.opacity(scheme == .light ? 0.92 : 0.42)
        let shade = Theme.primaryText.opacity(scheme == .light ? 0.14 : 0.06)
        return ZStack {
            Color.clear.glassEffect(.clear, in: Circle()).opacity(0.24)
            Circle().fill(LinearGradient(stops: [
                .init(color: light.opacity(0.38), location: 0),
                .init(color: .clear, location: 0.58),
                .init(color: copper.opacity(0.19), location: 1),
            ], startPoint: .top, endPoint: .bottom))
            Circle().fill(RadialGradient(stops: [
                .init(color: .clear, location: 0.75),
                .init(color: copper.opacity(0.06), location: 0.9),
                .init(color: shade, location: 0.95),
                .init(color: light.opacity(0.8), location: 0.975),
                .init(color: copper.opacity(0.22), location: 1),
            ], center: .center, startRadius: 0, endRadius: diameter / 2))
            Circle().strokeBorder(copper.opacity(0.44), lineWidth: 1)
            Circle().inset(by: diameter * 0.036)
                .stroke(LinearGradient(colors: [light, .clear, light.opacity(0.75)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: diameter * 0.011)
            Ellipse().fill(light)
                .frame(width: diameter * 0.225, height: diameter * 0.05)
                .rotationEffect(.degrees(-41))
                .offset(x: -diameter * 0.26, y: -diameter * 0.29)
        }
        .frame(width: diameter, height: diameter)
            .background(alignment: .bottom) {
                Ellipse().fill(Theme.primaryText.opacity(0.12))
                    .frame(width: diameter * 0.58, height: diameter * 0.044)
                    .blur(radius: diameter * 0.032)
                    .offset(y: diameter * 0.046)
            }
            .accessibilityHidden(true)
    }

    private var summary: some View {
        VStack(spacing: 8) {
            HStack(alignment: .lastTextBaseline) {
                Text("二次関数のスキル").font(Typography.caption)
                Spacer()
                Text(reached(.progress) ? "3 / 6" : "2 / 6")
                    .font(Typography.sans(size: 16, weight: .bold))
                    .contentTransition(.numericText())
            }
            HStack(spacing: 4) {
                ForEach(0..<6) { index in
                    Capsule().fill(Theme.primaryText.opacity(0.1))
                        .overlay {
                            Capsule().fill(Theme.accentColor)
                                .scaleEffect(x: index < (reached(.progress) ? 3 : 2) ? 1 : 0, anchor: .leading)
                        }
                }
            }
            .frame(height: 8)
            HStack(spacing: typeSize > .large ? 8 : 14) {
                statistic("5問", "解いた問題")
                Divider()
                statistic("7分19秒", "かかった時間")
                    .frame(width: typeSize > .large ? 118 : nil)
                Divider()
                statistic("2日", "解いた日")
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(height: typeSize > .large ? 64 : 52)
            .padding(.top, 9)
        }
        .frame(width: 342)
    }

    private func statistic(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(Typography.sans(size: 20, weight: .bold))
            Text(title).font(Typography.caption).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 遷移先の見本。答えはこの画面だけに置き、学習記録に残さない。
private struct PracticeExample: View {
    @State private var answer = ""
    @State private var feedback = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("練習問題").font(Typography.title)
            Text("次の二次関数の最小値を求めなさい。")
                .accessibilityIdentifier("goal-lab-prompt")
            Text("𝑦 = (𝑥 − 3)² + 4")
                .font(.system(size: 27, design: .serif))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            Divider()
            Text("最小値")
            HStack(spacing: 10) {
                TextField("答えを入力", text: $answer)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .focused($editing)
                    .frame(height: 50)
                    .background(.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityIdentifier("goal-lab-answer")
                    .onChange(of: answer) { feedback = "" }
                Button("確かめる") {
                    editing = false
                    let value = answer.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? answer
                    guard !value.isEmpty else {
                        feedback = "答えを入力してください。"
                        editing = true
                        return
                    }
                    feedback = Int(value) == 4 ? "正解です。最小値は 4 です。" : "もう一度考えてみましょう。"
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .font(Typography.sans(size: 19, weight: .bold))
                .foregroundStyle(Theme.onAccent)
                .tint(Theme.accentColor)
                .accessibilityIdentifier("goal-lab-check")
            }
            Text(feedback).font(Typography.sans(size: 16, weight: .bold))
        }
        .font(Typography.body)
    }
}
#endif
