import SwiftUI

// 解いた後のカードに出す、知識グラフの粒(検討中の見せ方。2026-12-02)。
// - タイムラインでは、小さい粒が横に 1 列に並ぶだけ(名前も線も出さない)。今解いた問題のスキルの粒だけ、一回り大きくして輪で囲む。
// - 列を押すと、知識グラフの画面(`TimelineSkillTreeScreen`)が、列から広がる形で開く。上が前提、下がそれを使う先。
// - 粒はスキル 1 つ。定着した粒は銅色の Liquid Glass で、前提でつながる定着した粒とは、ガラスのくびれでつながって 1 つの塊になる。
//   練習中の粒は液体が溜まる(量は進み。必要な正解数は見せない)。確かめ待ちの粒は薄い銅色に点線。まだ答案が無い粒は薄い輪。
// - 知識グラフの画面では、粒を指で引っぱれる。離すとバネで戻る。1つの `GlassEffectContainer` に入れてあるので、引っぱって
//   近づけた粒どうしは溶け合い、つながった塊を引き離すと、くびれが細くなって切れる。

/// 解いた後のカード(今の `timeline-reveal` と同じ地と角丸)。粒の横 1 列。押すと知識グラフの画面が開く。
struct TimelineSkillDropsCard: View {
    /// 列に出す粒(今のカードのスキルと、その前後 1 段)。
    let graph: TimelineSkillDropGraph
    let unitTitle: String?
    /// 知識グラフの画面に出す粒(今のカードとつながるスキル全体)。開く時にだけ計算する。
    let makeTree: () -> TimelineSkillDropGraph

    @State private var isTreePresented: Bool = false
    @Namespace private var zoom: Namespace.ID
    private static let zoomID: String = "timeline-skill-drops"

    var body: some View {
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                if let title: String = unitTitle {
                    Text(title).font(Typography.sans(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
            }
            TimelineSkillDropsView(graph: graph, style: .row)
            if let caption: TimelineSkillDropGraph.Caption = graph.caption {
                Text(Self.line(caption)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentColor.opacity(0.10), in: shape)
        .contentShape(shape)
        // 知識グラフの画面は、この列から広がって開き、閉じる時はこの列へ戻る。
        .matchedTransitionSource(id: Self.zoomID, in: zoom)
        .onTapGesture { isTreePresented = true }
        .timelineInkPassThrough()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-skill-drops")
        .fullScreenCover(isPresented: $isTreePresented) {
            TimelineSkillTreeScreen(graph: makeTree(), unitTitle: unitTitle)
                .navigationTransition(.zoom(sourceID: Self.zoomID, in: zoom))
        }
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

/// 知識グラフの画面。上が前提、下がそれを使う先。粒は引っぱれる。
struct TimelineSkillTreeScreen: View {
    let graph: TimelineSkillDropGraph
    let unitTitle: String?
    @Environment(\.dismiss) private var dismiss: DismissAction

    /// 開いた時に、今解いた問題のスキルの段が見える所から始める(段が多い時)。
    private var startAnchor: UnitPoint {
        let layers: Int = graph.layerCount
        let focus: [Int] = graph.drops.filter(\.isFocus).map(\.layer)
        guard layers > 1, !focus.isEmpty else { return UnitPoint.top }
        return UnitPoint(x: 0.5, y: Double(focus.reduce(0, +)) / Double(focus.count) / Double(layers - 1))
    }

    var body: some View {
        ZStack {
            Theme.ground.ignoresSafeArea()
            GeometryReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    TimelineSkillDropsView(graph: graph, style: .tree(width: max(0, proxy.size.width - 32)))
                        .padding(.horizontal, 16)
                        .padding(.top, 96)
                        .padding(.bottom, 110)
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(startAnchor)
            }
            VStack(spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("スキルのつながり").font(Typography.eyebrow).foregroundStyle(Theme.tertiaryText)
                        Text(unitTitle ?? "知識グラフ").font(Typography.title).foregroundStyle(Theme.primaryText)
                    }
                    Spacer(minLength: 12)
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.primaryText)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .glassSurface(.regular, in: Circle(), interactive: true)
                    .accessibilityLabel("閉じる")
                    .accessibilityIdentifier("timeline-skill-tree-close")
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                Spacer(minLength: 0)
                legend.padding(.bottom, 12)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-skill-tree")
    }

    private var legend: some View {
        HStack(spacing: 14) {
            legendItem(.settled, "定着")
            legendItem(.waiting, "確かめ待ち")
            legendItem(.open(0.55), "練習中")
            legendItem(.closed, "まだ")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassSurface(.regular, in: Capsule())
        .accessibilityHidden(true)
    }

    private func legendItem(_ state: TimelineSkillDropState, _ text: String) -> some View {
        HStack(spacing: 5) {
            TimelineDropSwatch(state: state).frame(width: 14, height: 14)
            Text(text).font(Typography.micro).foregroundStyle(Theme.secondaryText)
        }
    }
}

/// 粒の見本(ガラスを使わない小さい絵。凡例に使う)。
struct TimelineDropSwatch: View {
    let state: TimelineSkillDropState

    var body: some View {
        switch state {
        case .settled:
            Circle().fill(Theme.accentColor)
        case .waiting:
            ZStack {
                Circle().fill(Theme.accentColor.opacity(0.30))
                Circle().strokeBorder(Theme.accentColor, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
        case .open(let level):
            ZStack {
                Circle().fill(Theme.card)
                TimelineDropWave(level: level, amplitude: 1).fill(Theme.accentColor).clipShape(Circle())
                Circle().strokeBorder(Theme.accentColor.opacity(0.6), lineWidth: 1)
            }
        case .closed:
            Circle().strokeBorder(Theme.primaryText.opacity(0.22), lineWidth: 1)
        }
    }
}

struct TimelineSkillDropsView: View {
    /// 並べ方。
    enum Style: Equatable {
        /// 小さい粒の横 1 列(名前も線も出さない。押せない)。
        case row
        /// 知識グラフ。上が前提、下がそれを使う先(名前と線を出す。粒は引っぱれる)。`width` は使える幅。
        case tree(width: CGFloat)
    }

    let graph: TimelineSkillDropGraph
    let style: Style

    /// 指で引っぱっている分(粒の ID ごと)。離すとバネで 0 に戻る。
    @State private var pulls: [String: CGSize] = [:]

    private static let space: String = "timeline-skill-drops"
    private var isTree: Bool { style != .row }

    // 列: 今解いた問題のスキルの粒は一回り大きくして、輪で囲む。
    private let rowSize: CGFloat = 22
    private let rowFocusSize: CGFloat = 28
    private let rowGap: CGFloat = 8
    // 知識グラフ。
    private let treeSize: CGFloat = 50
    private let labelWidth: CGFloat = 92
    private let labelHeight: CGFloat = 36
    private let labelGap: CGFloat = 5
    private let layerGap: CGFloat = 26
    private let columnPitch: CGFloat = 100
    /// 輪は粒の外側に、この分だけ離して描く。
    private let ringGap: CGFloat = 4

    private var layerPitch: CGFloat { treeSize + labelGap + labelHeight + layerGap }
    private var widest: Int { Dictionary(grouping: graph.drops, by: \.layer).values.map(\.count).max() ?? 1 }
    private var contentWidth: CGFloat {
        guard case .tree(let width) = style else { return rowWidth }
        return max(width, CGFloat(widest) * columnPitch)
    }
    private var contentHeight: CGFloat {
        isTree ? CGFloat(graph.layerCount) * layerPitch - layerGap + ringGap * 2 : rowFocusSize + ringGap * 2
    }
    /// 列での並び(段の順、同じ段の中は並びの順)。
    private var rowOrder: [TimelineSkillDrop] { graph.drops.sorted { ($0.layer, $0.row) < ($1.layer, $1.row) } }
    private var rowWidth: CGFloat {
        rowOrder.reduce(0) { $0 + slot($1) + rowGap } - rowGap
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(graph.links) { link in line(link) }
            ForEach(graph.drops.filter(\.isFocus)) { drop in ring(drop) }
            // 列では、隣の粒と溶け合わせない(状態の違う粒までつながって見えるため)。
            GlassEffectContainer(spacing: isTree ? 14 : 3) {
                ZStack(alignment: .topLeading) {
                    ForEach(graph.links) { link in neck(link) }
                    ForEach(graph.drops) { drop in bead(drop) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            ForEach(graph.drops) { drop in label(drop) }
        }
        .frame(width: max(0, contentWidth), height: contentHeight, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
    }

    // MARK: 置く場所

    private func size(_ drop: TimelineSkillDrop) -> CGFloat {
        isTree ? treeSize : (drop.isFocus ? rowFocusSize : rowSize)
    }

    /// 列で、その粒が取る幅(輪の分を含む)。
    private func slot(_ drop: TimelineSkillDrop) -> CGFloat {
        drop.isFocus ? rowFocusSize + ringGap * 2 : rowSize
    }

    /// 引っぱっていない時の粒の中心。
    private func home(_ drop: TimelineSkillDrop) -> CGPoint {
        guard isTree else {
            var x: CGFloat = 0
            for other in rowOrder {
                if other.id == drop.id { break }
                x += slot(other) + rowGap
            }
            return CGPoint(x: x + slot(drop) / 2, y: contentHeight / 2)
        }
        // 段は上から下へ。同じ段の粒は、横の真ん中に寄せて並べる。
        let members: Int = graph.drops.filter { $0.layer == drop.layer }.count
        let x: CGFloat = contentWidth / 2 + (CGFloat(drop.row) - CGFloat(members - 1) / 2) * columnPitch
        return CGPoint(x: x, y: ringGap + treeSize / 2 + CGFloat(drop.layer) * layerPitch)
    }

    private func center(_ drop: TimelineSkillDrop) -> CGPoint {
        let base: CGPoint = home(drop)
        let pull: CGSize = pulls[drop.id] ?? CGSize.zero
        return CGPoint(x: base.x + pull.width, y: base.y + pull.height)
    }

    private func drop(_ id: String) -> TimelineSkillDrop? { graph.drops.first { $0.id == id } }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    // MARK: 線・くびれ・輪

    /// 前提の線(知識グラフだけ)。定着した粒どうしの線は、ガラスのくびれ(`neck`)で描くので、ここでは描かない。
    @ViewBuilder
    private func line(_ link: TimelineSkillDropLink) -> some View {
        if isTree, let from: TimelineSkillDrop = drop(link.from), let to: TimelineSkillDrop = drop(link.to),
           !(from.state == .settled && to.state == .settled) {
            let reached: Bool = from.state == .settled
            TimelineDropLine(from: center(from), to: center(to), inset: treeSize / 2 + 3)
                .stroke(reached ? Theme.accentColor.opacity(0.55) : Theme.primaryText.opacity(0.14),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: reached ? [] : [2, 5]))
                .allowsHitTesting(false)
        }
    }

    /// 定着した粒どうしをつなぐ、ガラスのくびれ(知識グラフだけ)。引き離すほど細くなり、元の 1.9 倍の長さで切れる。
    @ViewBuilder
    private func neck(_ link: TimelineSkillDropLink) -> some View {
        if isTree, let from: TimelineSkillDrop = drop(link.from), let to: TimelineSkillDrop = drop(link.to), from.state == .settled, to.state == .settled {
            let start: CGPoint = center(from)
            let end: CGPoint = center(to)
            let stretch: CGFloat = Self.distance(start, end) / max(1, Self.distance(home(from), home(to)))
            // 切れた時もビューは残し、幅を 0 にする(ガラスのビューを足し引きすると、近くのガラスへ形が飛んで見える)。
            let width: CGFloat = stretch < 1.9 ? max(5, 18 / max(1, stretch * stretch)) : 0
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassEffect(.regular.tint(Theme.accentColor), in: TimelineDropNeck(from: start, to: end, width: width))
                .opacity(width > 0 ? 1 : 0)
                .allowsHitTesting(false)
        }
    }

    /// 今解いた問題のスキルの粒を囲む輪(アクセント)。
    private func ring(_ drop: TimelineSkillDrop) -> some View {
        let diameter: CGFloat = size(drop) + ringGap * 2
        return Circle()
            .strokeBorder(Theme.accentColor, lineWidth: isTree ? 2.5 : 2)
            .frame(width: diameter, height: diameter)
            .position(center(drop))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: 粒

    @ViewBuilder
    private func bead(_ drop: TimelineSkillDrop) -> some View {
        let diameter: CGFloat = size(drop)
        if isTree {
            surface(drop)
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
                .accessibilityElement()
                .accessibilityLabel(drop.name)
                .accessibilityIdentifier("timeline-skill-drop-" + drop.id)
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.space))
                        .onChanged { value in pulls[drop.id] = value.translation }
                        .onEnded { _ in
                            withAnimation(.spring(response: 0.5, dampingFraction: 0.5)) { pulls[drop.id] = nil }
                        }
                )
                .position(center(drop))
        } else {
            // 列の粒は押せない(列を押すと、知識グラフの画面が開く)。
            surface(drop)
                .frame(width: diameter, height: diameter)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .position(center(drop))
        }
    }

    @ViewBuilder
    private func surface(_ drop: TimelineSkillDrop) -> some View {
        switch drop.state {
        case .settled:
            Color.clear.glassEffect(.regular.tint(Theme.accentColor).interactive(isTree), in: Circle())
        case .waiting:
            Circle().strokeBorder(Theme.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                .glassEffect(.regular.tint(Theme.accentColor.opacity(0.35)).interactive(isTree), in: Circle())
        case .open(let level):
            ZStack {
                TimelineDropWave(level: level, amplitude: isTree ? 2.2 : 1.4).fill(Theme.accentColor).clipShape(Circle())
                Circle().strokeBorder(Theme.accentColor.opacity(0.55), lineWidth: 1.5)
            }
            .glassEffect(.regular.interactive(isTree), in: Circle())
        case .closed:
            // ガラスにしない(透明のガラスは、この地の上では白く光って一番目立った)。
            ZStack {
                Circle().fill(Theme.card.opacity(0.45))
                Circle().strokeBorder(Theme.primaryText.opacity(0.14), lineWidth: 1.5)
            }
        }
    }

    @ViewBuilder
    private func label(_ drop: TimelineSkillDrop) -> some View {
        if isTree {
            let point: CGPoint = center(drop)
            Text(drop.name)
                .font(Typography.sans(size: 11, weight: drop.isFocus ? .bold : .medium, relativeTo: .caption2))
                .foregroundStyle(drop.isFocus ? Theme.primaryText : Theme.secondaryText)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                // 2 行まで、要るだけの高さを取る(下の余白と地の分で 1 行に切られないように)。
                .frame(maxWidth: labelWidth - 10)
                .fixedSize(horizontal: false, vertical: true)
                // 名前の下を通る線とくびれは、名前の地で隠す(銅色のくびれの上では、名前が読めなかった)。
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Theme.ground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .frame(width: labelWidth, height: labelHeight, alignment: .top)
                .position(x: point.x, y: point.y + treeSize / 2 + labelGap + labelHeight / 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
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
        var result: TimelineSkillDropGraph = graph
        for index in result.drops.indices { result.drops[index].state = state(for: result.drops[index].id) }
        result.caption = TimelineSkillDropGraph.caption(for: result.drops)
        return result
    }

    /// 粒の ID ごとに決まった状態(列と知識グラフの画面で、同じ粒が同じ状態になるように、並びの順ではなく ID で決める)。
    private static func state(for id: String) -> TimelineSkillDropState {
        switch id {
        case "quad.vertex_form", "quad.expand": return .settled
        case "quad.axis_vs_range": return .open(0.62)
        default:
            let pool: [TimelineSkillDropState] = [.waiting, .closed, .settled, .open(0.35), .closed]
            let sum: Int = id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
            return pool[sum % pool.count]
        }
    }
}
#endif
