import SwiftUI
import UIKit

// 「区切りまでの問題数」の点と、知識グラフの画面(検討中の見せ方。2026-12-02)。
// - タイムラインの上の帯に、小さい点が並ぶ。今のスキルの直近 5 問の ○×(足りない分は空)。区切りの判定そのものは変えない。
//   解いた後のカードには何も足さない(粒のカードは目立ちすぎた)。
// - 点の列を押すと、知識グラフの画面(`TimelineSkillTreeScreen`)が、点の列から広がる形で開く。上が前提、下がそれを使う先。
//   今解いている問題のスキルの粒は、輪で囲む。
// - 粒はスキル 1 つ。定着した粒は銅色の Liquid Glass で、前提でつながる定着した粒とは、ガラスのくびれでつながって 1 つの塊になる。
//   練習中の粒は薄い銅色の液体が溜まる(量は進み)。確かめ待ちの粒は薄い銅色に点線。まだ答案が無い粒は薄い輪。
// - 知識グラフの画面では、粒を指で引っぱれる。離すとバネで戻る。1つの `GlassEffectContainer` に入れてあるので、引っぱって
//   近づけた粒どうしは溶け合い、つながった塊を引き離すと、くびれが細くなって切れる。

/// 上の帯に出す「区切りまでの問題数」。小さい点の列。押すと、知識グラフの画面が点の列から広がって開く。
struct TimelineGoalDotsButton: View {
    let dots: [TimelineGoalDot]
    let unitTitle: String?
    /// 知識グラフの画面に出す粒(今のカードとつながるスキル全体)。開く時にだけ計算する。
    let makeTree: () -> TimelineSkillDropGraph?

    @State private var tree: TimelineSkillDropGraph?
    @Namespace private var zoom: Namespace.ID
    private static let zoomID: String = "timeline-goal-dots"

    /// 見えている点をそのまま読む(「あと何問」とは言わない。空の点は、まだ 5 問に足りない分)。
    static func marksLabel(_ dots: [TimelineGoalDot]) -> String {
        let words: [String] = dots.map { dot in
            switch dot {
            case .correct: return "正解"
            case .wrong: return "不正解"
            case .empty: return "まだ"
            }
        }
        return "直近の正誤: " + words.joined(separator: "、")
    }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(dots.enumerated()), id: \.offset) { _, dot in
                switch dot {
                case .correct: Circle().fill(Theme.accentColor)
                case .wrong: Circle().strokeBorder(Theme.accentColor.opacity(0.7), lineWidth: 1.5)
                case .empty: Circle().fill(Theme.primaryText.opacity(0.13))
                }
            }
            .frame(width: 8, height: 8)
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .contentShape(Rectangle())
        // 知識グラフの画面は、この点の列から広がって開き、閉じる時はここへ戻る。
        .matchedTransitionSource(id: Self.zoomID, in: zoom)
        .onTapGesture { tree = makeTree() }
        .timelineInkPassThrough()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.marksLabel(dots))
        .accessibilityHint("スキルのつながりを開く")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("timeline-goal-dots")
        .fullScreenCover(isPresented: Binding(get: { tree != nil }, set: { if !$0 { tree = nil } })) {
            if let graph: TimelineSkillDropGraph = tree {
                TimelineSkillTreeScreen(graph: graph, unitTitle: unitTitle)
                    .navigationTransition(.zoom(sourceID: Self.zoomID, in: zoom))
            }
        }
    }
}

/// 知識グラフの画面。上が前提、下がそれを使う先。粒は引っぱれる。
struct TimelineSkillTreeScreen: View {
    let graph: TimelineSkillDropGraph
    let unitTitle: String?
    @Environment(\.dismiss) private var dismiss: DismissAction

    var body: some View {
        // 見出し・知識グラフ・凡例を縦に積む。前は凡例を知識グラフの上に重ねていたので、いちばん下の段の粒と名前に
        // 凡例が重なった(2026-12-12 の実機の iPad)。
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
            .padding(.bottom, 8)
            GeometryReader { proxy in
                let tree = TimelineSkillDropsView(graph: graph, style: .tree(width: max(0, proxy.size.width - 32)))
                // 段が幅に収まるように折り返すので、スクロールは縦だけ。
                ScrollView(.vertical) {
                    tree
                        .padding(.horizontal, 16)
                        .padding(.vertical, 20)
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(UnitPoint(x: 0.5, y: tree.focusFraction ?? 0))
            }
            legend.padding(.top, 8).padding(.bottom, 12)
        }
        .background(Theme.ground.ignoresSafeArea())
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
    /// 定着した後の復習で ○ になった回数(定着した粒の色の濃さ)。
    var reviews: Int = 0
    /// 決まった薄さの液体(ページの器など)。粒の液体は進みに比例して濃くなる(`TimelineSkillFill.opacity`)。
    static let liquidOpacity: Double = TimelineSkillFill.practiceOpacity

    var body: some View {
        switch state {
        case .settled:
            Circle().fill(Theme.accentColor.opacity(TimelineSkillFill.opacity(state, reviews: reviews)))
        case .waiting, .open:
            ZStack {
                Circle().fill(Theme.card)
                TimelineDropWave(level: TimelineSkillFill.level(state), amplitude: 1).fill(Theme.accentColor.opacity(TimelineSkillFill.opacity(state))).clipShape(Circle())
                if state == .waiting {
                    Circle().strokeBorder(Theme.accentColor, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                } else {
                    Circle().strokeBorder(Theme.accentColor.opacity(0.6), lineWidth: 1)
                }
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
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

    private static let space: String = "timeline-skill-drops"
    private var isTree: Bool { style != .row }

    /// ほかのファイル(区切りの結果の画面)からも作れるように、明示して書く。
    init(graph: TimelineSkillDropGraph, style: Style) {
        self.graph = graph
        self.style = style
    }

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
    private var contentWidth: CGFloat {
        guard case .tree(let width) = style else { return rowWidth }
        return max(width, columnPitch)
    }
    private var contentHeight: CGFloat {
        isTree ? CGFloat(treeLayout.lines) * layerPitch - layerGap + ringGap * 2 : rowFocusSize + ringGap * 2
    }

    /// 知識グラフの並び。1つの段に幅より多く粒がある時は、段を何行かに折り返す。前は幅を超えた分を横スクロールにして
    /// 真ん中から見せていたので、iPad の実機で左端の粒が画面の外に切れていた(2026-12-12)。
    private struct TreeLayout {
        /// 粒ごとの、行の番号(上から)・その行の中の位置・その行の粒の数。
        var slots: [String: (line: Int, column: Int, count: Int)] = [:]
        var lines: Int = 0
    }

    private var treeLayout: TreeLayout {
        var layout = TreeLayout()
        let perLine: Int = max(1, Int(contentWidth / columnPitch))
        let layers: [Int: [TimelineSkillDrop]] = Dictionary(grouping: graph.drops, by: \.layer)
        for layer in layers.keys.sorted() {
            let members: [TimelineSkillDrop] = (layers[layer] ?? []).sorted { $0.row < $1.row }
            for (index, member) in members.enumerated() {
                let line: Int = index / perLine
                layout.slots[member.id] = (layout.lines + line, index % perLine, min(perLine, members.count - line * perLine))
            }
            layout.lines += max(1, (members.count + perLine - 1) / perLine)
        }
        return layout
    }

    /// 今解いた問題のスキルの粒の高さ(0 = 上端、1 = 下端)。知識グラフの画面を開いた時に、そこから見せる。
    var focusFraction: Double? {
        let focus: [CGFloat] = graph.drops.filter(\.isFocus).map { home($0).y }
        guard isTree, !focus.isEmpty, contentHeight > 0 else { return nil }
        return Double(focus.reduce(0, +) / CGFloat(focus.count) / contentHeight)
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
        // 段は上から下へ。同じ行の粒は、横の真ん中に寄せて並べる。
        guard let slot = treeLayout.slots[drop.id] else { return CGPoint(x: contentWidth / 2, y: ringGap + treeSize / 2) }
        let x: CGFloat = contentWidth / 2 + (CGFloat(slot.column) - CGFloat(slot.count - 1) / 2) * columnPitch
        return CGPoint(x: x, y: ringGap + treeSize / 2 + CGFloat(slot.line) * layerPitch)
    }

    private func center(_ drop: TimelineSkillDrop) -> CGPoint {
        let base: CGPoint = home(drop)
        let pull: CGSize = pulls[drop.id] ?? CGSize.zero
        return CGPoint(x: base.x + pull.width, y: base.y + pull.height)
    }

    private func drop(_ id: String) -> TimelineSkillDrop? { graph.drops.first { $0.id == id } }

    /// 知識グラフ全体の大きさ・粒の直径・粒の中心(引っぱっていない時)。区切りの結果の画面が、粒へ寄る動きに使う。
    var treeContentSize: CGSize { CGSize(width: max(0, contentWidth), height: contentHeight) }
    var treeDropSize: CGFloat { treeSize }
    func treeCenter(of id: String) -> CGPoint? { drop(id).map { home($0) } }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    // MARK: 線・くびれ・輪

    /// 前提の線(知識グラフだけ)。定着した粒どうしの線は、ガラスのくびれ(`neck`)で描くので、ここでは描かない。
    @ViewBuilder
    private func line(_ link: TimelineSkillDropLink) -> some View {
        if isTree, let from: TimelineSkillDrop = drop(link.from), let to: TimelineSkillDrop = drop(link.to),
           !(from.state == .settled && to.state == .settled) {
            // 前提の側が通っていれば(定着・確かめ待ち)、その先へ届く線として実線にする。
            let reached: Bool = from.state == .settled || from.state == .waiting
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
            let width: CGFloat = stretch < 1.9 ? max(4, 13 / max(1, stretch * stretch)) : 0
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
            // 定着: 満ちた粒。復習で ○ になるたびに濃くなる。
            Color.clear.glassEffect(.regular.tint(Theme.accentColor.opacity(TimelineSkillFill.opacity(drop.state, reviews: drop.reviews))).interactive(isTree), in: Circle())
        case .waiting, .open:
            // 練習中は半分まで溜まり、確かめ待ち(先へ進んでよい)で半分。確かめ待ちは点線の縁にする。
            ZStack {
                TimelineDropWave(level: TimelineSkillFill.level(drop.state), amplitude: isTree ? 2.2 : 1.4)
                    .fill(Theme.accentColor.opacity(TimelineSkillFill.opacity(drop.state))).clipShape(Circle())
                if drop.state == .waiting {
                    Circle().strokeBorder(Theme.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                } else {
                    Circle().strokeBorder(Theme.accentColor.opacity(0.55), lineWidth: 1.5)
                }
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

    /// 既存のネイティブ数式レンダラーを使い、ラベル自体の2行折り返しは Text に任せる。
    private func skillName(_ drop: TimelineSkillDrop, width: CGFloat) -> Text {
        guard let source = drop.mathLabel else { return Text(verbatim: drop.name) }
        let foreground = drop.isFocus ? Theme.primaryText : Theme.secondaryText
        let traits = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
        let mathStyle = NativeMathStyle(color: UIColor(foreground).resolvedColor(with: traits),
                                        fontSize: 11, fontWeight: drop.isFocus ? 700 : 500,
                                        scale: displayScale, category: UIContentSizeCategory(dynamicTypeSize))
        var label = Text(verbatim: "")
        for token in MathTextLayout.tokenize(source) {
            let fragment: Text
            switch token {
            case .text(let text):
                fragment = Text(verbatim: MathPlainText.readable(text))
            case .inline(let latex), .display(let latex):
                if let glyph = NativeMathRenderer.shared.glyph(latex: latex, display: false, style: mathStyle, highlighted: false),
                   glyph.size.width <= width, glyph.size.height > 1 {
                    fragment = Text(Image(uiImage: glyph.image)).baselineOffset(-glyph.baseline)
                } else {
                    // 未対応・幅超過の式は読める短い表記に戻し、LaTeX の区切りや命令は見せない。
                    fragment = Text(verbatim: MathPlainText.convert(latex))
                }
            }
            label = Text("\(label)\(fragment)")
        }
        return label
    }

    @ViewBuilder
    private func label(_ drop: TimelineSkillDrop) -> some View {
        if isTree {
            let point: CGPoint = center(drop)
            skillName(drop, width: labelWidth - 10)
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

/// 粒と粒をつなぐ、ガラスで描くくびれ。両端は `width` の太さで粒に付き、真ん中はその 4 割まで細くなる(液体の橋の形)。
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
        // 線に直角な向き(長さ 1)。
        let side: CGVector = CGVector(dx: -(to.y - from.y) / length, dy: (to.x - from.x) / length)
        let end: CGFloat = width / 2
        // 曲線の制御点は、真ん中で線の側へ寄せる(制御点を線の上に置くと、真ん中の太さは両端の半分になる。少し外に置いて 4 割にする)。
        let waist: CGFloat = -end * 0.2
        let middle: CGPoint = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        func point(_ base: CGPoint, _ offset: CGFloat) -> CGPoint { CGPoint(x: base.x + side.dx * offset, y: base.y + side.dy * offset) }
        var path: Path = Path()
        path.move(to: point(from, end))
        path.addQuadCurve(to: point(to, end), control: point(middle, waist))
        path.addLine(to: point(to, -end))
        path.addQuadCurve(to: point(from, -end), control: point(middle, -waist))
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

    /// 上の帯の点(○ 2 つ、× 1 つ、残り 2 つ)。
    static let goalDots: [TimelineGoalDot] = [.correct, .correct, .wrong, .empty, .empty]

    static func apply(_ graph: TimelineSkillDropGraph) -> TimelineSkillDropGraph {
        var result: TimelineSkillDropGraph = TimelineSkillDropsWideDemo.widened(graph)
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


#if DEBUG
/// 画面の確かめ用(`-skill-drops-wide`、`-skill-drops-demo` と一緒に使う): 知識グラフの一番上の段に粒を 14 個、一番下の段の
/// 下に 6 個足す。1 つの段に iPad の幅より多い粒が並ぶ時の「スキルのつながり」を撮る(2026-12-12 の実機で、左端の粒が切れ、
/// 凡例が下の段に重なった)。
enum TimelineSkillDropsWideDemo {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-skill-drops-wide") }

    private static let topNames: [String] = [
        "積和の公式", "一次式の置換積分", "半角の公式(2乗の次数下げ)", "sin nπ・cos nπ の値", "変数の拡大縮小と関数の周期",
        "cos x・sin x を指数関数で表す", "1/i = −i を使った整理", "対称な区間での偶関数・奇関数の積分", "偶関数・奇関数の判定",
        "偶関数・奇関数の積の偶奇", "多項式の定積分", "xcos nx などの部分積分", "複素指数関数の微分", "三角関数の積分と直交性",
    ]
    private static let bottomNames: [String] = [
        "フーリエ級数の形", "複素フーリエ級数の形", "周期 2L のフーリエ級数", "パーセバルの等式", "係数からフーリエ級数を書く", "フーリエ変換の計算",
    ]

    static func widened(_ graph: TimelineSkillDropGraph) -> TimelineSkillDropGraph {
        guard isEnabled, let target = graph.drops.first(where: \.isFocus) ?? graph.drops.first else { return graph }
        var result = graph
        let topCount = graph.drops.filter { $0.layer == 0 }.count
        for (index, name) in topNames.enumerated() {
            result.drops.append(TimelineSkillDrop(id: "wide.top\(index)", name: name, state: .closed, isFocus: false, layer: 0, row: topCount + index))
            result.links.append(TimelineSkillDropLink(from: "wide.top\(index)", to: target.id))
        }
        let bottom = (graph.drops.map(\.layer).max() ?? 0) + 1
        let last = graph.drops.filter { $0.layer == bottom - 1 }.first ?? target
        for (index, name) in bottomNames.enumerated() {
            result.drops.append(TimelineSkillDrop(id: "wide.bottom\(index)", name: name, state: .closed, isFocus: false, layer: bottom, row: index))
            result.links.append(TimelineSkillDropLink(from: last.id, to: "wide.bottom\(index)"))
        }
        return result
    }
}
#endif
