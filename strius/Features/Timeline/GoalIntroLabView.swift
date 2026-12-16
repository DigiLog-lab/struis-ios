#if DEBUG
import SwiftUI

/// 「頂点の座標」から「最小値」へのつなぎを確かめる見本。起動引数 -goal-intro-lab 専用。
struct GoalIntroLabView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        if TimelineLayout.isPad(sizeClass) {
            // 区切りの結果と同じシート。ぼかすのはシートの背後だけ。
            backdrop
                .saturation(0.35)
                .blur(radius: 24)
                .overlay { Theme.ground.opacity(0.65).ignoresSafeArea() }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .sheet(isPresented: .constant(true)) {
                    GoalIntroSequence()
                        .frame(minWidth: 480, idealWidth: 560, maxWidth: 560,
                               minHeight: 520, idealHeight: 680, maxHeight: 680)
                        .presentationSizing(.fitted)
                        .presentationBackground(Theme.ground)
                        .interactiveDismissDisabled()
                }
        } else {
            GoalIntroSequence()
        }
    }

    // 既存のパネルと固定の見出しだけを敷く。教材・答案・学習記録は読み込まない。
    private var backdrop: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TimelineChip(text: "数学Ⅰ　二次関数", symbol: "book")
                Spacer()
                Image(systemName: "pencil.tip")
            }
            TimelineProblemPanel(height: .constant(nil), collapsedLine: "頂点の座標") {
                Text("頂点の座標").font(Typography.title)
            }
            HStack {
                Text("二次関数").font(Typography.body)
                Spacer()
                Circle().fill(Theme.accentColor)
                    .frame(width: TimelineLayout.sendDiameter, height: TimelineLayout.sendDiameter)
            }
        }
        .padding(TimelineLayout.panelLeading)
        .background(LinearGradient(colors: [Theme.card, Theme.ground], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea())
    }
}

private struct GoalIntroSequence: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glassNamespace
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var step: Step = .tree

    private static let ballDiameter: CGFloat = 150
    private static let ballCenter = CGPoint(x: 171, y: 170)
    private static let introCenter = CGPoint(x: 171, y: 151)
    private static let initialState: TimelineSkillDropState = .open(0.75)
    private static let fullLevel = 0.82

    private enum Step: Int {
        case tree, zoom, result, curve, vertex, point, drop, splash, progress, link, node
        case intro, explanation

        /// この場面の開始から次の場面までの秒数と、切り替えに使う動き。
        var transition: (after: Double, next: Step, motion: Animation)? {
            switch self {
            case .tree: (1.2, .zoom, .easeInOut(duration: 0.85))
            case .zoom: (0.64, .result, .easeOut(duration: 0.28))
            case .result: (0.25, .curve, .easeInOut(duration: 0.76))
            case .curve: (0.73, .vertex, .easeOut(duration: 0.2))
            case .vertex: (0.64, .point, .easeInOut(duration: 0.28))
            case .point: (0.24, .drop, .easeIn(duration: 0.64))
            case .drop: (0.64, .splash, .easeOut(duration: 0.1))
            case .splash: (0.32, .progress, .smooth(duration: 0.42))
            case .progress: (0.38, .link, .easeInOut(duration: 0.42))
            case .link: (0.38, .node, .spring(duration: 0.55, bounce: 0.2))
            case .intro: (0.86, .explanation, .easeOut(duration: 0.35))
            case .node, .explanation: nil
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
                let scale = max(0.01, min(area.size.width / 342, area.size.height / 536, 1.25))
                let width = max(342, area.size.width / scale)
                stage(width: width)
                    .frame(width: width, height: 536, alignment: .topLeading)
                    .scaleEffect(scale)
                    .position(x: area.size.width / 2, y: area.size.height / 2)
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture {
                if !reached(.node) { step = .node }
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Theme.primaryText)
        .background(Theme.ground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            nextButton.padding(.horizontal, 24).padding(.bottom, 8)
        }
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
                // 試作は予告で終了。出題やタイムラインには接続せず、見本の先頭に戻す。
                step = reduceMotion ? .node : .tree
            } else {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.85)) {
                    step = reduceMotion ? .explanation : .intro
                }
            }
        } label: {
            Text(isIntro ? "続ける" : "次へ")
                .font(Typography.sans(size: 17, weight: .bold))
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(Theme.accentColor)
        .accessibilityIdentifier(isIntro ? "goal-lab-continue" : "goal-lab-next")
    }

    private func stage(width: CGFloat) -> some View {
        // 図は中央、見出しと成績はカードの左右の余白に揃える。
        let inset = (width - 342) / 2
        return ZStack(alignment: .topLeading) {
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

            result(inset: inset).offset(y: 68)
            ZStack {
                minimumBackdrop
                glassOrbs
            }
            .frame(width: 342, height: 320)
            .offset(x: inset, y: 68)
            if !reached(.curve) {
                tree.frame(width: 342, height: 468, alignment: .topLeading).clipped().offset(x: inset, y: 68)
            }
            Text("次は、頂点の座標を使って\n二次関数の最小値を求めます。")
                .font(Typography.sans(size: 18, weight: .medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .lineSpacing(9)
                .frame(width: width)
                .offset(y: 388)
                .opacity(step == .explanation ? 1 : 0)
                .accessibilityHidden(step != .explanation)
                .accessibilityIdentifier("goal-lab-description")

            // 次の粒の下の名前が、そのまま次の見出しになる。
            Text("最小値")
                .scaleEffect(isIntro ? 1 : 0.5, anchor: .topLeading)
                .offset(x: isIntro ? 0 : inset + 237)
                .animation(reduceMotion || !isIntro ? nil : .easeOut(duration: 0.56), value: isIntro)
                .offset(y: isIntro ? 24 : 379)
                .opacity(reached(.node) ? 1 : 0)
        }
        .font(Typography.sans(size: 30, weight: .bold))
    }

    private var tree: some View {
        let layout = TimelineSkillDropsView(graph: Self.graph, style: .tree(width: 342))
        let size = layout.treeContentSize
        let node = layout.treeCenter(of: "vertex") ?? .zero
        let scale = Self.ballDiameter / layout.treeDropSize
        return layout
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .scaleEffect(reached(.zoom) ? scale : 1, anchor: .topLeading)
            .offset(x: reached(.zoom) ? Self.ballCenter.x - node.x * scale : 0,
                    y: reached(.zoom) ? Self.ballCenter.y - node.y * scale : 10)
            .opacity(reached(.result) ? 0 : 1)
            .allowsHitTesting(false)
    }

    private static let graph = TimelineSkillDropGraph(drops: [
        .init(id: "square", name: "平方完成", state: .settled, isFocus: false, layer: 0, row: 0),
        .init(id: "shift", name: "グラフの移動", state: .settled, isFocus: false, layer: 0, row: 1),
        .init(id: "vertex", name: "頂点の座標", state: initialState, isFocus: true, layer: 1, row: 0),
        .init(id: "max", name: "最大値", state: .closed, isFocus: false, layer: 2, row: 0),
        .init(id: "min", name: "最小値", state: .closed, isFocus: false, layer: 2, row: 1),
        .init(id: "range", name: "値域", state: .closed, isFocus: false, layer: 3, row: 0),
    ], links: [
        .init(from: "square", to: "vertex"), .init(from: "shift", to: "vertex"),
        .init(from: "vertex", to: "max"), .init(from: "vertex", to: "min"),
        .init(from: "max", to: "range"), .init(from: "min", to: "range"),
    ], caption: nil)

    private func result(inset: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            vertexAndLiquid.offset(x: inset)
            summary.offset(y: 350)
        }
        .opacity(reached(.result) && !isIntro ? 1 : 0)
        .animation(reduceMotion || !isIntro ? nil : .easeOut(duration: 0.3), value: isIntro)
        .accessibilityHidden(!reached(.result) || isIntro)
    }

    private var vertexAndLiquid: some View {
        let center = Self.ballCenter
        let diameter = Self.ballDiameter
        let state: TimelineSkillDropState = reached(.splash) ? .waiting : Self.initialState
        let level = TimelineSkillFill.level(state) * Self.fullLevel
        let surfaceY = center.y + diameter * (0.5 - TimelineSkillFill.level(Self.initialState) * Self.fullLevel)
        return ZStack(alignment: .topLeading) {
            vertexGraph
                .opacity(reached(.point) ? 0 : 1)
            TimelineGoalLiquid(level: level, amplitude: step == .splash ? 6 : 0)
                .fill(Theme.accentColor.opacity(TimelineSkillFill.opacity(state)))
                .frame(width: diameter, height: diameter)
                .clipShape(Circle())
                .position(center)
                .animation(step == .splash && !reduceMotion ? .spring(response: 0.65, dampingFraction: 0.65) : nil,
                           value: reached(.splash))

            Circle()
                .fill(Theme.accentColor)
                .frame(width: 14, height: 14)
                .position(x: center.x, y: reached(.drop) ? surfaceY + 10 : 75)
                .opacity(reached(.vertex) && !reached(.splash) ? 1 : 0)
        }
        .frame(width: 342)
        .accessibilityHidden(true)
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

    private static let dotGrid = Path { paper in
        for row in -4...4 {
            for column in -5...5 {
                let x = introCenter.x + CGFloat(column) * 28
                let y = introCenter.y + CGFloat(row) * 28
                paper.addEllipse(in: CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2))
            }
        }
    }

    /// 方眼も曲線も玉の外まで続く一枚の背景。屈折は手前のガラスに任せる。
    private var minimumBackdrop: some View {
        ZStack(alignment: .topLeading) {
            Self.dotGrid
                .fill(Theme.accentColor.opacity(0.36))
                .opacity(isIntro ? 1 : 0)

            SkillLink(expansion: isIntro ? 1 : 0)
                .trim(from: 0, to: reached(.link) ? 1 : 0)
                .stroke(Theme.accentColor.opacity(isIntro ? 1 : 0.8),
                        style: StrokeStyle(lineWidth: isIntro ? 4 : 1.7, lineCap: .round))

            Circle()
                .fill(Theme.accentColor)
                .frame(width: 16, height: 16)
                .position(SkillLink.minimum)
                .opacity(step == .explanation ? 1 : 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 「次へ」で、スキルを結ぶ線を左右対称の放物線に開く。
    private nonisolated struct SkillLink: Shape {
        static let minimum = CGPoint(x: 171, y: 191)
        var expansion: CGFloat

        var animatableData: CGFloat {
            get { expansion }
            set { expansion = newValue }
        }

        func path(in rect: CGRect) -> Path {
            func point(_ x: CGFloat, _ y: CGFloat, dx: CGFloat, dy: CGFloat) -> CGPoint {
                CGPoint(x: x + (Self.minimum.x + dx - x) * expansion,
                        y: y + (Self.minimum.y + dy - y) * expansion)
            }
            // 頂点からの高さを両端で 138、制御点で逆向きに 46 とし、中点を minimum に合わせる。
            var path = Path()
            path.move(to: point(219, 227, dx: -162, dy: -138))
            path.addCurve(to: point(259, 256, dx: 162, dy: -138),
                          control1: point(239, 244, dx: -54, dy: 46),
                          control2: point(259, 231, dx: 54, dy: 46))
            return path
        }
    }

    /// 現行のリザルトと同じ順で、単色の液体と点の手前に透明なガラスを置く。
    /// 「次へ」で小さい玉をそのまま拡大し、光沢と屈折はどちらもシステムに任せる。
    private var glassOrbs: some View {
        GlassEffectContainer(spacing: 0) {
            ZStack {
                if reached(.result) && !isIntro {
                    Color.clear
                        .frame(width: Self.ballDiameter, height: Self.ballDiameter)
                        .glassEffect(Glass.clear.interactive(), in: Circle())
                        .glassEffectID("vertex", in: glassNamespace)
                        .position(Self.ballCenter)
                }
                if reached(.node) {
                    let diameter: CGFloat = isIntro ? 252 : 48
                    Color.clear
                        .frame(width: diameter, height: diameter)
                        .glassEffect(Glass.clear, in: Circle())
                        .glassEffectID("minimum", in: glassNamespace)
                        .position(isIntro ? Self.introCenter : CGPoint(x: 259, y: 280))
                }
            }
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
    }

    private func statistic(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(Typography.sans(size: 20, weight: .bold))
            Text(title).font(Typography.caption).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
