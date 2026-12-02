import SwiftUI

// 解いた後のカードに出す、知識グラフの粒(検討中の見せ方。2026-12-02)。
// - タイムラインでは、小さい粒が横に 1 列に並ぶだけ(名前も線も出さない)。カードを押すと、同じ粒がその場でグラフの位置へ動き、
//   名前と線が出る。もう一度押すと列に戻る。粒を引っぱれるのは、開いている間だけ。
// - 粒はスキル 1 つ。左が前提、右がそれを使う先。線は「○○を解くには××が要る」。
// - 粒はどれも Liquid Glass。定着した粒は銅色で、前提でつながる定着した粒とは、ガラスのくびれでつながって 1 つの塊になる。
//   練習中の粒は液体が溜まる(量は進み。必要な正解数は見せない)。確かめ待ちの粒は薄い銅色に点線。
// - 粒は指で引っぱれる。離すとバネで戻る。1つの `GlassEffectContainer` に入れてあるので、引っぱって近づけた粒どうしは溶け合い、
//   つながった塊を引き離すと、くびれが細くなって切れる。

/// 粒のグラフを載せたカード(今の `timeline-reveal` と同じ地と角丸)。
struct TimelineSkillDropsCard: View {
    let graph: TimelineSkillDropGraph
    let unitTitle: String?
    /// 開いている(グラフの並び)か、畳んでいる(横 1 列)か。
    @State private var isExpanded: Bool = false

    var body: some View {
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                if let title: String = unitTitle {
                    Text(title).font(Typography.sans(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .rotationEffect(Angle.degrees(isExpanded ? 180 : 0))
            }
            TimelineSkillDropsView(graph: graph, isExpanded: isExpanded)
            if let caption: TimelineSkillDropGraph.Caption = graph.caption {
                Text(Self.line(caption)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentColor.opacity(0.10), in: shape)
        .contentShape(shape)
        .onTapGesture {
            withAnimation(Self.toggleAnimation) { isExpanded.toggle() }
        }
        .timelineInkPassThrough()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-skill-drops")
    }

    /// 開く・畳む動き。DEBUG の `-skill-drops-slow` では 4 秒かけて動かす(途中の形を録画で確かめる用)。
    private static var toggleAnimation: Animation {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-skill-drops-slow") { return Animation.linear(duration: 4) }
        #endif
        return Animation.spring(response: 0.5, dampingFraction: 0.8)
    }

    private static func line(_ caption: TimelineSkillDropGraph.Caption) -> AttributedString {
        // スキルの名前の途中では改行しない(文字の間に WORD JOINER)。
        var name: AttributedString = AttributedString(caption.name.map { String($0) }.joined(separator: "\u{2060}"))
        name.font = Typography.sans(size: 15, weight: .bold)
        name.foregroundColor = Theme.primaryText
        var tail: AttributedString = AttributedString(caption.tail)
        tail.font = Typography.sans(size: 15, weight: .medium)
        tail.foregroundColor = Theme.secondaryText
        return name + tail
    }
}

struct TimelineSkillDropsView: View {
    let graph: TimelineSkillDropGraph
    /// 開いている時はグラフの並び(名前と線も出す)、畳んでいる時は小さい粒の横 1 列。
    let isExpanded: Bool

    /// 指で引っぱっている分(粒の ID ごと)。離すとバネで 0 に戻る。
    @State private var pulls: [String: CGSize] = [:]
    @State private var width: CGFloat = 0

    private static let space: String = "timeline-skill-drops"
    private let fullSize: CGFloat = 46
    private let smallSize: CGFloat = 26
    private let smallGap: CGFloat = 10
    private var size: CGFloat { isExpanded ? fullSize : smallSize }
    private let labelWidth: CGFloat = 88
    private let labelHeight: CGFloat = 30
    private let labelGap: CGFloat = 5
    private let rowGap: CGFloat = 10
    private var rowPitch: CGFloat { fullSize + labelGap + labelHeight + rowGap }
    private var graphHeight: CGFloat { CGFloat(max(1, graph.rowCount)) * rowPitch - rowGap }
    private var height: CGFloat { isExpanded ? graphHeight : smallSize }
    /// 畳んだ列での並び(段の順、同じ段の中は並びの順)。
    private var rowOrder: [String] {
        graph.drops.sorted { ($0.layer, $0.row) < ($1.layer, $1.row) }.map(\.id)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if width > 0 {
                ForEach(graph.links) { link in line(link) }
                // 畳んだ列では、隣の粒と溶け合わせない(状態の違う粒までつながって見えるため)。
                GlassEffectContainer(spacing: isExpanded ? 14 : 4) {
                    ZStack(alignment: .topLeading) {
                        ForEach(graph.links) { link in neck(link) }
                        ForEach(graph.drops) { drop in bead(drop) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                ForEach(graph.drops) { drop in label(drop) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: height)
        .coordinateSpace(.named(Self.space))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    // MARK: 置く場所

    /// 引っぱっていない時の粒の中心。畳んでいる時は横 1 列。開いている時は、段は左から右へ、同じ段の粒は縦に並べる。
    private func home(_ drop: TimelineSkillDrop) -> CGPoint {
        guard isExpanded else {
            let index: Int = rowOrder.firstIndex(of: drop.id) ?? 0
            return CGPoint(x: smallSize / 2 + CGFloat(index) * (smallSize + smallGap), y: smallSize / 2)
        }
        let layers: Int = graph.layerCount
        let inset: CGFloat = max(0, (labelWidth - fullSize) / 2)
        let span: CGFloat = max(0, width - fullSize - inset * 2)
        let step: CGFloat = layers > 1 ? min(132, span / CGFloat(layers - 1)) : 0
        let members: Int = graph.drops.filter { $0.layer == drop.layer }.count
        let top: CGFloat = (graphHeight - (CGFloat(members) * rowPitch - rowGap)) / 2
        return CGPoint(x: inset + fullSize / 2 + step * CGFloat(drop.layer), y: top + fullSize / 2 + CGFloat(drop.row) * rowPitch)
    }

    private func center(_ drop: TimelineSkillDrop) -> CGPoint {
        let base: CGPoint = home(drop)
        let pull: CGSize = pulls[drop.id] ?? CGSize.zero
        return CGPoint(x: base.x + pull.width, y: base.y + pull.height)
    }

    private func drop(_ id: String) -> TimelineSkillDrop? { graph.drops.first { $0.id == id } }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    // MARK: 線とくびれ

    /// 前提の線。定着した粒どうしの線は、ガラスのくびれ(`neck`)で描くので、ここでは描かない。
    @ViewBuilder
    private func line(_ link: TimelineSkillDropLink) -> some View {
        if let from: TimelineSkillDrop = drop(link.from), let to: TimelineSkillDrop = drop(link.to), !(from.state == .settled && to.state == .settled) {
            let reached: Bool = from.state == .settled
            TimelineDropLine(from: center(from), to: center(to), inset: size / 2 + 3)
                .stroke(reached ? Theme.accentColor.opacity(0.55) : Theme.primaryText.opacity(0.14),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: reached ? [] : [2, 5]))
                .opacity(isExpanded ? 1 : 0)
                .allowsHitTesting(false)
        }
    }

    /// 定着した粒どうしをつなぐ、ガラスのくびれ。引き離すほど細くなり、元の 1.9 倍の長さで切れる。
    @ViewBuilder
    private func neck(_ link: TimelineSkillDropLink) -> some View {
        if let from: TimelineSkillDrop = drop(link.from), let to: TimelineSkillDrop = drop(link.to), from.state == .settled, to.state == .settled {
            let start: CGPoint = center(from)
            let end: CGPoint = center(to)
            let stretch: CGFloat = Self.distance(start, end) / max(1, Self.distance(home(from), home(to)))
            // 切れた時もビューは残し、幅を 0 にする(ガラスのビューを足し引きすると、近くのガラスへ形が飛んで見える)。
            let width: CGFloat = isExpanded && stretch < 1.9 ? max(5, 18 / max(1, stretch * stretch)) : 0
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassEffect(.regular.tint(Theme.accentColor), in: TimelineDropNeck(from: start, to: end, width: width))
                .opacity(width > 0 ? 1 : 0)
                .allowsHitTesting(false)
        }
    }

    // MARK: 粒

    private func bead(_ drop: TimelineSkillDrop) -> some View {
        surface(drop)
            .frame(width: size, height: size)
            .contentShape(Circle())
            .accessibilityElement()
            .accessibilityLabel(drop.name)
            .accessibilityIdentifier("timeline-skill-drop-" + drop.id)
            // 開いている間は、粒を押してもカードは畳まない(押した手応えだけ)。畳んでいる間は、押したらカードが開く。
            .onTapGesture {}
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.space))
                    .onChanged { value in pulls[drop.id] = value.translation }
                    .onEnded { _ in
                        withAnimation(.spring(response: 0.5, dampingFraction: 0.5)) { pulls[drop.id] = nil }
                    }
            )
            .allowsHitTesting(isExpanded)
            .position(center(drop))
    }

    @ViewBuilder
    private func surface(_ drop: TimelineSkillDrop) -> some View {
        switch drop.state {
        case .settled:
            Color.clear.glassEffect(.regular.tint(Theme.accentColor).interactive(), in: Circle())
        case .waiting:
            Circle().strokeBorder(Theme.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                .glassEffect(.regular.tint(Theme.accentColor.opacity(0.35)).interactive(), in: Circle())
        case .open(let level):
            ZStack {
                TimelineDropWave(level: level, amplitude: 2.2).fill(Theme.accentColor).clipShape(Circle())
                Circle().strokeBorder(Theme.accentColor.opacity(drop.isFocus ? 0.8 : 0.5), lineWidth: 1.5)
            }
            .glassEffect(.regular.interactive(), in: Circle())
        case .closed:
            // ガラスにしない(透明のガラスは、この地の上では白く光って一番目立った)。
            ZStack {
                Circle().fill(Theme.card.opacity(0.45))
                Circle().strokeBorder(Theme.primaryText.opacity(0.14), lineWidth: 1.5)
            }
        }
    }

    private func label(_ drop: TimelineSkillDrop) -> some View {
        let point: CGPoint = center(drop)
        return Text(drop.name)
            .font(Typography.sans(size: 11, weight: drop.isFocus ? .bold : .medium, relativeTo: .caption2))
            .foregroundStyle(drop.isFocus ? Theme.primaryText : Theme.secondaryText)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .frame(width: labelWidth, height: labelHeight, alignment: .top)
            .position(x: point.x, y: point.y + size / 2 + labelGap + labelHeight / 2)
            .opacity(isExpanded ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// 粒と粒をつなぐ線(端の点が動く時は、線も一緒に動かす)。
struct TimelineDropLine: Shape {
    var from: CGPoint
    var to: CGPoint
    /// 両端を縮める長さ(粒の半径の分。粒の中に線を入れない)。
    var inset: CGFloat = 0

    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set {
            from.animatableData = newValue.first
            to.animatableData = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path: Path = Path()
        let length: CGFloat = hypot(to.x - from.x, to.y - from.y)
        guard length > inset * 2 + 1 else { return path }
        let unit: CGVector = CGVector(dx: (to.x - from.x) / length, dy: (to.y - from.y) / length)
        path.move(to: CGPoint(x: from.x + unit.dx * inset, y: from.y + unit.dy * inset))
        path.addLine(to: CGPoint(x: to.x - unit.dx * inset, y: to.y - unit.dy * inset))
        return path
    }
}

/// 粒と粒をつなぐ帯(ガラスで描くくびれ)。
struct TimelineDropNeck: Shape {
    var from: CGPoint
    var to: CGPoint
    var width: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>, CGFloat> {
        get { AnimatablePair(AnimatablePair(from.animatableData, to.animatableData), width) }
        set {
            from.animatableData = newValue.first.first
            to.animatableData = newValue.first.second
            width = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard width > 0.01 else { return Path() }
        let length: CGFloat = max(1, hypot(to.x - from.x, to.y - from.y))
        let normal: CGVector = CGVector(dx: -(to.y - from.y) / length * width / 2, dy: (to.x - from.x) / length * width / 2)
        var path: Path = Path()
        path.move(to: CGPoint(x: from.x + normal.dx, y: from.y + normal.dy))
        path.addLine(to: CGPoint(x: to.x + normal.dx, y: to.y + normal.dy))
        path.addLine(to: CGPoint(x: to.x - normal.dx, y: to.y - normal.dy))
        path.addLine(to: CGPoint(x: from.x - normal.dx, y: from.y - normal.dy))
        path.closeSubpath()
        return path
    }
}

/// 下から `level`(0〜1)まで満ちた液体。水面はゆるい波。
struct TimelineDropWave: Shape {
    let level: Double
    let amplitude: Double

    func path(in rect: CGRect) -> Path {
        var path: Path = Path()
        let top: CGFloat = rect.maxY - rect.height * level
        let steps: Int = 24
        path.move(to: CGPoint(x: rect.minX, y: top))
        for step in 0...steps {
            let t: Double = Double(step) / Double(steps)
            path.addLine(to: CGPoint(x: rect.minX + rect.width * t, y: top + sin(t * Double.pi * 2) * amplitude))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

#if DEBUG
/// 画面の確かめ用(`-skill-drops-demo`): 実際の知識グラフの粒に、全部の状態が並ぶように状態だけを割り当てる。
enum TimelineSkillDropsDemo {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-skill-drops-demo") }

    static func apply(_ graph: TimelineSkillDropGraph) -> TimelineSkillDropGraph {
        let states: [TimelineSkillDropState] = [.settled, .open(0.62), .closed, .settled, .waiting]
        var result: TimelineSkillDropGraph = graph
        for index in result.drops.indices { result.drops[index].state = states[index % states.count] }
        result.caption = TimelineSkillDropGraph.caption(for: result.drops)
        return result
    }
}
#endif
