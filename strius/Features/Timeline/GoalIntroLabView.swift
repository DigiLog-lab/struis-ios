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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var step: Step = .tree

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
            if !reached(.curve) {
                tree.frame(width: 342, height: 468, alignment: .topLeading).clipped().offset(x: inset, y: 68)
            }
            nextOrb.offset(x: inset, y: 68)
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

    private func result(inset: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            vertexAndOrb.offset(x: inset)
            summary.offset(y: 350)
        }
        .opacity(reached(.result) && !isIntro ? 1 : 0)
        .animation(reduceMotion || !isIntro ? nil : .easeOut(duration: 0.3), value: isIntro)
        .accessibilityHidden(!reached(.result) || isIntro)
    }

    private var vertexAndOrb: some View {
        ZStack(alignment: .topLeading) {
            vertexGraph
                .opacity(reached(.point) ? 0 : 1)
            liquid
                .frame(width: 150, height: 150)
                .clipShape(Circle())
                .position(x: 171, y: 170)

            // 頂点の点は玉の外では元の大きさ。中では液面と同じレンズを通す。
            GoalRefractedDrop(y: reached(.drop) ? 21 : -95, radius: reached(.point) ? 7.5 : 4.7)
                .fill(Theme.accentColor)
                .frame(width: 150, height: 150)
                .position(x: 171, y: 170)
                .opacity(reached(.vertex) && !reached(.splash) ? 1 : 0)

            orb(diameter: 150, filled: true).position(x: 171, y: 170)

            Path { path in
                path.move(to: CGPoint(x: 219, y: 227))
                path.addCurve(to: CGPoint(x: 259, y: 256),
                              control1: CGPoint(x: 239, y: 244), control2: CGPoint(x: 259, y: 231))
            }
            .trim(from: 0, to: reached(.link) ? 1 : 0)
            .stroke(Theme.accentColor.opacity(0.8), lineWidth: 1.7)
        }
        .frame(width: 342)
        .accessibilityHidden(true)
    }

    private var liquid: some View {
        let time: Double = reached(.splash) ? 1.1 : 0
        let copper = Theme.accentColor
        let opacity = TimelineSkillFill.opacity(reached(.splash) ? .waiting : .open(0.75))
        return ZStack {
            GoalLiquidProfile(time: time, back: true)
                .fill(LinearGradient(colors: [copper.opacity(0.42), copper.opacity(0.13), copper.opacity(0.32)],
                                     startPoint: .leading, endPoint: .trailing))
            GoalLiquidProfile(time: time)
                .fill(RadialGradient(stops: [
                    .init(color: copper.opacity(opacity * 0.75), location: 0),
                    .init(color: copper.opacity(opacity), location: 0.74),
                    .init(color: copper.opacity(opacity * 0.5), location: 0.92),
                    .init(color: copper.opacity(opacity), location: 1),
                ], center: .center, startRadius: 0, endRadius: 75))
            GoalLiquidProfile(time: time, back: true, lineOnly: true)
                .stroke(copper.opacity(0.7), lineWidth: 0.9)
            GoalLiquidProfile(time: time, lineOnly: true)
                .stroke(.white.opacity(0.84), lineWidth: 1.2)
        }
        .animation(step == .splash && !reduceMotion ? .linear(duration: 1.1) : nil, value: time)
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

    private func orb(diameter: CGFloat, filled: Bool = false) -> some View {
        // 単色の背景でも透明な玉の厚みが読めるよう、縁の内側に光と銅色を残す。
        let copper = Theme.accentColor
        let light = Color.white.opacity(scheme == .light ? 0.92 : 0.42)
        let shade = Theme.primaryText.opacity(scheme == .light ? 0.14 : 0.06)
        return ZStack {
            // ガラスの縁が背後の像を大きくずらす部分でも、落ちる点を見失わせない。
            Color.clear.glassEffect(.clear, in: Circle()).opacity(filled ? 0.56 : 0.24)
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
    }

    private func statistic(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(Typography.sans(size: 20, weight: .bold))
            Text(title).font(Typography.caption).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 正面から見た球の中心面にある点を、ガラスを通して見える位置に移す。
/// スネルの法則で、画面上の半径 r を通る光線が中心面を横切る半径を求め、逆引きする。
private nonisolated struct GoalLens {
    let rect: CGRect
    let index = 1.5
    var radius: Double { rect.width / 2 }

    func project(x: Double, y: Double) -> CGPoint {
        let distance = hypot(x, y) / radius
        guard distance > 0, distance < 1 else {
            return CGPoint(x: rect.midX + x, y: rect.midY + y)
        }
        var low = distance
        var high = min(1, distance * index)
        for _ in 0..<12 {
            let r = (low + high) / 2
            let square = r * r
            let source = r / (square + sqrt((1 - square) * (index * index - square)))
            if source < distance { low = r } else { high = r }
        }
        let scale = (low + high) / (2 * distance)
        return CGPoint(x: rect.midX + x * scale, y: rect.midY + y * scale)
    }
}

private struct GoalRefractedDrop: Shape {
    var y: Double
    var radius: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(y, radius) }
        set {
            y = newValue.first
            radius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let lens = GoalLens(rect: rect)
        var path = Path()
        // 上端をまたぐ間だけ、球の外から直接見える像から屈折像へ移る。
        let entry = min(1, max(0, (y + lens.radius + radius) / (3 * radius)))
        for i in 0..<48 {
            let angle = 2 * Double.pi * Double(i) / 48
            let x = radius * cos(angle)
            let height = y + radius * sin(angle)
            let image = lens.project(x: x, y: height)
            let point = CGPoint(x: (rect.midX + x) * (1 - entry) + image.x * entry,
                                y: (rect.midY + height) * (1 - entry) + image.y * entry)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

/// 着水点から両側に減衰する波。水面の奥と手前を別々に屈折させ、縁では重ねる。
private struct GoalLiquidProfile: Shape {
    var time: Double
    var back = false
    var lineOnly = false

    var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let lens = GoalLens(rect: rect)
        let before = TimelineSkillFill.level(.open(0.75))
        let after = TimelineSkillFill.level(.waiting)
        let rise = time >= 1.1 ? 1 : 1 - exp(-8 * time) * (cos(10 * time) + 0.8 * sin(10 * time))
        let level = 0.82 * (before + (after - before) * rise)
        let midY = lens.radius * (1 - 2 * level) / lens.index
        let halfWidth = sqrt(lens.radius * lens.radius - midY * midY)
        var path = Path()
        for i in -80...80 {
            // 水面を少し上から見た楕円。縁へ向かうほど手前と奥の距離が縮む。
            let angle = Double(i) * .pi / 160
            let x = halfWidth * sin(angle)
            let depth = (back ? -4.6 : 4.6) + ripple(at: abs(x)) * (back ? 0.45 : 1)
            let point = lens.project(x: x, y: midY + depth * cos(angle))
            if i == -80 { path.move(to: point) } else { path.addLine(to: point) }
        }
        if !lineOnly {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }

    private func ripple(at distance: Double) -> Double {
        guard time > 0, time < 1.1 else { return 0 }
        let displacement = distance - 115 * time
        let crest = -7 * exp(-displacement * displacement / 110)
        let trough = 5 * exp(-pow(displacement + 14, 2) / 150)
        let rebound = -10 * exp(-pow((time - 0.2) / 0.07, 2) - distance * distance / 54)
        return (crest + trough + rebound) * (1 - exp(-28 * time)) * exp(-2.2 * time)
    }
}
#endif
