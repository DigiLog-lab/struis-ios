import SwiftUI

// 区切りの画面(検討中の見せ方。2026-12-03。`-timeline-goal-screen YES`)。
// - 上の帯の点が 5 つ埋まった(今解いた問題のスキルが「先へ進んでよい」になった)結果の画面で「次へ」を押すと、問題の欄が
//   この画面に替わる。上の帯・下の帯・「次へ」のボタンはそのまま残り、同じ場所の「次へ」をもう一度押すと次の問題へ進む。
// - 見せるもの: 上に、単元のスキルのうち通った数(スキル 1 つが 1 本の短い棒)。その下に、通ったスキルの周りのつながり
//   (上が前提、下がそれを使う先)。
// - 動き: 上の帯の 5 つの点が 1 つの粒にまとまり、通ったスキルの粒の場所へ落ちる。落ちた所で、粒が「確かめ待ち」に変わり、
//   棒が 1 本増え、その粒から先への線が実線になる。最後に、次の問題で新しく使うスキルの粒に輪が付く(下の帯の輪と同じ形)。
// - 褒める言葉・点数・バッジは出さない。文字は、単元の名前・通った数・スキルの名前だけ。

struct TimelineGoalReachedView: View {
    let goal: TimelineGoalReached
    let unitTitle: String?
    /// 上の帯の点の列の枠(この画面の座標。上の帯は画面の上にあるので、y は負になる)。5 つの点はここから出る。
    /// 無ければ、この画面の上の端の真ん中から出す。
    let dotsFrame: CGRect?

    /// 動きの進み。0: 点が並んでいる / 1: 点が集まる / 2: 粒が落ちる / 3: 粒が着いた / 4: 先への線がつながる /
    /// 5: 次のスキルに輪が付く / 6: 終わり。
    @State private var stage: Int = 0
    @State private var started: Date = Date()
    @State private var appeared: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion: Bool

    /// 動きの時刻(秒)。
    private enum Beat {
        static let gather: Double = 0.45
        static let fall: Double = 1.05
        static let land: Double = 1.85
        static let lines: Double = 2.25
        static let next: Double = 2.8
        static let end: Double = 3.4
        /// 着いた粒が消えるまで。
        static let fade: Double = 0.22
    }

    // 知識グラフの画面(`TimelineSkillDropsView` の `.tree`)と同じ寸法。
    private static let dropSize: CGFloat = 50
    private static let labelWidth: CGFloat = 92
    private static let labelHeight: CGFloat = 36
    private static let labelGap: CGFloat = 5
    private static let layerGap: CGFloat = 26
    private static let columnPitch: CGFloat = 100
    private static let ringGap: CGFloat = 4
    /// 上の、通った数の欄の高さ。
    private static let headerHeight: CGFloat = 62
    /// 右下の「次へ」のボタンのために空けておく高さ。
    private static let bottomReserve: CGFloat = 132
    /// 上の帯の点の大きさと間隔(`TimelineGoalDotsButton` と同じ)。
    private static let dotSize: CGFloat = 8
    private static let dotPitch: CGFloat = 13

    /// 動きを遅くする倍率(画面の確かめ用。`STRUIS_GOAL_SCREEN_SLOW=3` で 3 倍の時間をかける)。
    private var slow: Double {
        #if DEBUG
        if let text: String = ProcessInfo.processInfo.environment["STRUIS_GOAL_SCREEN_SLOW"], let value: Double = Double(text), value > 0 { return value }
        #endif
        return 1
    }

    /// つながりの置き方(画面の大きさに合わせて縮める)。
    private struct Metrics {
        let size: CGFloat
        let column: CGFloat
        let pitch: CGFloat
        let top: CGFloat
        let width: CGFloat
        let members: [Int: Int]

        func center(_ drop: TimelineSkillDrop) -> CGPoint {
            let count: Int = members[drop.layer] ?? 1
            return CGPoint(x: width / 2 + (CGFloat(drop.row) - CGFloat(count - 1) / 2) * column, y: top + CGFloat(drop.layer) * pitch)
        }
    }

    private func metrics(_ area: CGSize) -> Metrics {
        let members: [Int: Int] = Dictionary(grouping: goal.graph.drops, by: \.layer).mapValues(\.count)
        let widest: Int = members.values.max() ?? 1
        let layers: Int = goal.graph.layerCount
        let fixed: CGFloat = Self.labelGap + Self.labelHeight
        let natural: CGFloat = CGFloat(layers) * (Self.dropSize + fixed + Self.layerGap) - Self.layerGap
        let room: CGFloat = max(120, area.height - Self.headerHeight - Self.bottomReserve)
        let scale: CGFloat = max(0.6, min(1, (area.width - 24) / (CGFloat(widest) * Self.columnPitch), room / natural))
        let size: CGFloat = Self.dropSize * scale
        let pitch: CGFloat = size + fixed + Self.layerGap * scale
        let height: CGFloat = CGFloat(layers) * pitch - Self.layerGap * scale
        // 空いた高さの 4 割を上に置く(真ん中より少し上)。
        let top: CGFloat = Self.headerHeight + max(0, room - height) * 0.4 + size / 2 + Self.ringGap
        return Metrics(size: size, column: Self.columnPitch * scale, pitch: pitch, top: top, width: area.width, members: members)
    }

    var body: some View {
        GeometryReader { proxy in
            let m: Metrics = metrics(proxy.size)
            ZStack(alignment: .topLeading) {
                header
                    .padding(.horizontal, 22)
                    .padding(.top, 12)
                    .frame(width: proxy.size.width, alignment: .leading)
                ZStack(alignment: .topLeading) {
                    // 線は、名前の所で切る(タイムラインの地は上下で色が変わるので、名前に地の色を敷くと四角く見えた)。
                    ZStack(alignment: .topLeading) {
                        ForEach(goal.graph.links) { link in line(link, m) }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                    .mask {
                        ZStack(alignment: .topLeading) {
                            Rectangle().fill(Color.black)
                            ForEach(goal.graph.drops) { drop in label(drop, m, asCutout: true).blendMode(.destinationOut) }
                        }
                        .compositingGroup()
                    }
                    pulse(m)
                    nextRing(m)
                    GlassEffectContainer(spacing: 14) {
                        ZStack(alignment: .topLeading) {
                            ForEach(goal.graph.links) { link in neck(link, m) }
                            ForEach(goal.graph.drops) { drop in bead(drop, m) }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    ForEach(goal.graph.drops) { drop in label(drop, m, asCutout: false) }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                wrongDots(proxy.size)
                flight(m, area: proxy.size)
            }
            .opacity(appeared ? 1 : 0)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(unitTitle ?? "スキル") \(goal.passedCount) / \(goal.unit.count)")
        .accessibilityIdentifier("timeline-goal-reached")
        .onAppear {
            started = Date()
            withAnimation(.easeOut(duration: 0.3)) { appeared = true }
        }
        .task { await run() }
    }

    private func run() async {
        guard stage == 0 else { return }
        if reduceMotion {
            stage = 6
            return
        }
        let beats: [(at: Double, stage: Int)] = [
            (Beat.gather, 1), (Beat.fall, 2), (Beat.land, 3), (Beat.lines, 4), (Beat.next, 5), (Beat.end, 6),
        ]
        var last: Double = 0
        for beat in beats {
            try? await Task.sleep(for: .seconds((beat.at - last) * slow))
            guard !Task.isCancelled else { return }
            last = beat.at
            withAnimation(.easeInOut(duration: 0.4 * slow)) { stage = beat.stage }
        }
    }

    private func drop(_ id: String) -> TimelineSkillDrop? { goal.graph.drops.first { $0.id == id } }

    private var hasLanded: Bool { stage >= 3 }

    // MARK: 通った数

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(unitTitle ?? "スキルのつながり")
                    .font(Typography.sans(size: 15, weight: .bold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Text("\(hasLanded ? goal.passedCount : max(0, goal.passedCount - 1)) / \(goal.unit.count)")
                    .font(Typography.ordinal)
                    .foregroundStyle(Theme.tertiaryText)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            HStack(spacing: 4) {
                ForEach(goal.unit) { drop in
                    Capsule().fill(barColor(drop)).frame(height: 5)
                }
            }
        }
    }

    /// スキル 1 つの棒の色。定着は銅色、確かめ待ちは薄い銅色、まだ通っていないスキルは地の色。
    private func barColor(_ drop: TimelineSkillDrop) -> Color {
        if drop.id == goal.skillID, !hasLanded { return Theme.primaryText.opacity(0.13) }
        switch drop.state {
        case .settled: return Theme.accentColor
        case .waiting: return Theme.accentColor.opacity(0.5)
        case .open, .closed: return Theme.primaryText.opacity(0.13)
        }
    }

    // MARK: 線・くびれ・輪

    @ViewBuilder
    private func line(_ link: TimelineSkillDropLink, _ m: Metrics) -> some View {
        if let from: TimelineSkillDrop = drop(link.from), let to: TimelineSkillDrop = drop(link.to),
           !(from.state == .settled && to.state == .settled) {
            let shape: TimelineDropLine = TimelineDropLine(from: m.center(from), to: m.center(to), inset: m.size / 2 + 3)
            let dashed: StrokeStyle = StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 5])
            let solid: StrokeStyle = StrokeStyle(lineWidth: 2, lineCap: .round)
            if link.from == goal.skillID {
                // 通ったスキルから先への線: 粒が着いた後に、通ったスキルの側から実線が伸びる。
                ZStack {
                    shape.stroke(Theme.primaryText.opacity(0.14), style: dashed).opacity(stage >= 4 ? 0 : 1)
                    shape.trim(from: 0, to: stage >= 4 ? 1 : 0).stroke(Theme.accentColor.opacity(0.55), style: solid)
                }
                .animation(.easeInOut(duration: 0.5 * slow), value: stage)
            } else {
                let reached: Bool = from.state == .settled || from.state == .waiting
                shape.stroke(reached ? Theme.accentColor.opacity(0.55) : Theme.primaryText.opacity(0.14), style: reached ? solid : dashed)
            }
        }
    }

    /// 定着した粒どうしをつなぐ、ガラスのくびれ(知識グラフの画面と同じ)。
    @ViewBuilder
    private func neck(_ link: TimelineSkillDropLink, _ m: Metrics) -> some View {
        if let from: TimelineSkillDrop = drop(link.from), let to: TimelineSkillDrop = drop(link.to), from.state == .settled, to.state == .settled {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassEffect(.regular.tint(Theme.accentColor), in: TimelineDropNeck(from: m.center(from), to: m.center(to), width: 13))
        }
    }

    private nonisolated struct PulseValue: Sendable {
        var scale: CGFloat = 1
        var opacity: Double = 0
    }

    /// 粒が着いた時に、通ったスキルの粒から 1 回広がる輪。
    @ViewBuilder
    private func pulse(_ m: Metrics) -> some View {
        if let cleared: TimelineSkillDrop = drop(goal.skillID) {
            Circle()
                .strokeBorder(Theme.accentColor, lineWidth: 2)
                .frame(width: m.size + Self.ringGap * 2, height: m.size + Self.ringGap * 2)
                .keyframeAnimator(initialValue: PulseValue(), trigger: hasLanded && !reduceMotion) { view, value in
                    view.scaleEffect(value.scale).opacity(value.opacity)
                } keyframes: { _ in
                    KeyframeTrack(\.opacity) {
                        LinearKeyframe(0.8, duration: 0.02)
                        LinearKeyframe(0, duration: 0.7 * slow)
                    }
                    KeyframeTrack(\.scale) {
                        LinearKeyframe(1, duration: 0.02)
                        CubicKeyframe(1.9, duration: 0.7 * slow)
                    }
                }
                .position(m.center(cleared))
        }
    }

    /// 次の問題で新しく使うスキルの粒に付く輪(下の帯に出る輪と同じ形)。
    @ViewBuilder
    private func nextRing(_ m: Metrics) -> some View {
        if let id: String = goal.nextSkillID, let next: TimelineSkillDrop = drop(id) {
            Circle()
                .strokeBorder(Theme.accentColor, lineWidth: 2.5)
                .frame(width: m.size + Self.ringGap * 2, height: m.size + Self.ringGap * 2)
                .scaleEffect(stage >= 5 ? 1 : 1.3)
                .opacity(stage >= 5 ? 1 : 0)
                .animation(.spring(response: 0.45 * slow, dampingFraction: 0.7), value: stage)
                .position(m.center(next))
        }
    }

    // MARK: 粒

    @ViewBuilder
    private func bead(_ drop: TimelineSkillDrop, _ m: Metrics) -> some View {
        Group {
            if drop.id == goal.skillID {
                clearedSurface
            } else {
                surface(drop.state)
            }
        }
        .frame(width: m.size, height: m.size)
        .position(m.center(drop))
    }

    /// 通ったスキルの粒。着くまでは練習中(届く前の量の液体)、着いたら確かめ待ち。ガラスのビューは 1 つのまま、中身だけを替える
    /// (ガラスのビューを足し引きすると、近くのガラスへ形が飛んで見える)。
    private var clearedSurface: some View {
        ZStack {
            ZStack {
                TimelineDropWave(level: goal.fillBefore, amplitude: 2.2).fill(Theme.accentColor.opacity(TimelineDropSwatch.liquidOpacity)).clipShape(Circle())
                Circle().strokeBorder(Theme.accentColor.opacity(0.55), lineWidth: 1.5)
            }
            .opacity(hasLanded ? 0 : 1)
            Circle().strokeBorder(Theme.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                .opacity(hasLanded ? 1 : 0)
        }
        .glassEffect(.regular.tint(Theme.accentColor.opacity(hasLanded ? 0.35 : 0)), in: Circle())
    }

    @ViewBuilder
    private func surface(_ state: TimelineSkillDropState) -> some View {
        switch state {
        case .settled:
            Color.clear.glassEffect(.regular.tint(Theme.accentColor), in: Circle())
        case .waiting:
            Circle().strokeBorder(Theme.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                .glassEffect(.regular.tint(Theme.accentColor.opacity(0.35)), in: Circle())
        case .open(let level):
            ZStack {
                TimelineDropWave(level: level, amplitude: 2.2).fill(Theme.accentColor.opacity(TimelineDropSwatch.liquidOpacity)).clipShape(Circle())
                Circle().strokeBorder(Theme.accentColor.opacity(0.55), lineWidth: 1.5)
            }
            .glassEffect(.regular, in: Circle())
        case .closed:
            ZStack {
                Circle().fill(Theme.card.opacity(0.45))
                Circle().strokeBorder(Theme.primaryText.opacity(0.14), lineWidth: 1.5)
            }
        }
    }

    /// スキルの名前。`asCutout` が真の時は、線を切るための型(名前と同じ大きさの、塗った角丸)。
    private func label(_ drop: TimelineSkillDrop, _ m: Metrics, asCutout: Bool) -> some View {
        let point: CGPoint = m.center(drop)
        let strong: Bool = drop.id == goal.skillID || (drop.id == goal.nextSkillID && stage >= 5)
        let width: CGFloat = min(Self.labelWidth, m.column - 4)
        return Text(drop.name)
            .font(Typography.sans(size: 11, weight: strong ? .bold : .medium, relativeTo: .caption2))
            .foregroundStyle(strong ? Theme.primaryText : Theme.secondaryText)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .frame(maxWidth: width - 10)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(asCutout ? Color.black : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .frame(width: width, height: Self.labelHeight, alignment: .top)
            .position(x: point.x, y: point.y + m.size / 2 + Self.labelGap + Self.labelHeight / 2)
    }

    // MARK: 上の帯の点が、粒にまとまって落ちる

    /// 上の帯の点の中心(この画面の座標)。
    private func dotCenters(_ area: CGSize) -> [CGPoint] {
        let count: Int = goal.dots.count
        let middle: CGPoint = dotsFrame.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: area.width / 2, y: 6)
        return (0..<count).map { index in
            CGPoint(x: middle.x + (CGFloat(index) - CGFloat(count - 1) / 2) * Self.dotPitch, y: middle.y)
        }
    }

    /// × だった点(輪)。粒にはまとまらず、点が集まる時に消える。
    @ViewBuilder
    private func wrongDots(_ area: CGSize) -> some View {
        let centers: [CGPoint] = dotCenters(area)
        ForEach(Array(goal.dots.enumerated()), id: \.offset) { index, dot in
            if dot == .wrong {
                Circle()
                    .strokeBorder(Theme.accentColor.opacity(0.7), lineWidth: 1.5)
                    .frame(width: Self.dotSize, height: Self.dotSize)
                    .position(centers[index])
                    .opacity(stage >= 1 ? 0 : 1)
            }
        }
    }

    private static func ease(_ value: Double) -> Double {
        let t: Double = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    private static func mix(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    /// 時刻 `t`(秒)の、液体の丸(中心と半径)。○ だった点が真ん中へ集まって 1 つの粒になり、尾を引いて `target` へ落ちる。
    private func blobs(at t: Double, area: CGSize, target: CGPoint, size: CGFloat) -> [(center: CGPoint, radius: CGFloat)] {
        let centers: [CGPoint] = dotCenters(area)
        let starts: [CGPoint] = zip(centers, goal.dots).filter { $0.1 == .correct }.map(\.0)
        guard !starts.isEmpty, !centers.isEmpty else { return [] }
        let hub: CGPoint = centers[centers.count / 2]
        let dot: CGFloat = Self.dotSize / 2 + 0.6
        // まとまった粒の半径は、点の面積の合計と同じ面積の丸。
        let merged: CGFloat = Self.dotSize / 2 * CGFloat(Double(starts.count).squareRoot())
        if t < Beat.fall {
            let u: Double = Self.ease((t - Beat.gather) / (Beat.fall - Beat.gather))
            return starts.map { (center: Self.mix($0, hub, u), radius: dot + (merged - dot) * u) }
        }
        let raw: Double = (t - Beat.fall) / (Beat.land - Beat.fall)
        let grow: Double = Self.ease(raw)
        let head: CGFloat = merged + (size / 2 + 0.6 - merged) * grow
        // 尾: 少し遅れてついてくる小さい丸(落ちている間だけ、粒が縦に伸びて見える)。
        // 丸を細かく重ねて、縁がなめらかな 1 本の尾にする(6 個では、縁が団子のようにでこぼこして見えた)。
        let count: Int = 14
        return (0..<count).map { index in
            let part: Double = Double(index) / Double(count - 1)
            return (center: Self.mix(hub, target, Self.ease(raw - 0.18 * part)), radius: head * CGFloat(1 - 0.75 * part))
        }
    }

    /// 動く液体の濃さ。小さい点の液体が大きい粒に広がるので、落ちる間に、確かめ待ちの粒の薄い銅色まで薄まる。着いたら消える
    /// (その下で、粒が確かめ待ちに変わっている)。
    private func flightOpacity(_ t: Double) -> Double {
        // 着く時の濃さは、粒の液体より少し薄くする(粒の液体に重なるので、同じ濃さだと着いた瞬間だけ濃く見えて、その後で薄くなる)。
        let pale: Double = TimelineDropSwatch.liquidOpacity * 0.7
        if t < Beat.fall { return 1 }
        if t < Beat.land { return 1 - (1 - pale) * Self.ease((t - Beat.fall) / (Beat.land - Beat.fall)) }
        return pale * max(0, 1 - (t - Beat.land) / Beat.fade)
    }

    /// 上の帯の点から、通ったスキルの粒の場所まで動く液体。丸をぼかしてから濃い所だけを塗るので、近い丸どうしはつながって見える。
    @ViewBuilder
    private func flight(_ m: Metrics, area: CGSize) -> some View {
        if stage < 4, !reduceMotion, let cleared: TimelineSkillDrop = drop(goal.skillID) {
            // 点は上の帯(この画面より上)から出るので、描く面を上へ広げる。
            let lift: CGFloat = max(0, -(dotsFrame?.minY ?? 0)) + 24
            let target: CGPoint = m.center(cleared)
            TimelineView(.animation) { context in
                let t: Double = context.date.timeIntervalSince(started) / slow
                let shapes: [(center: CGPoint, radius: CGFloat)] = blobs(at: t, area: area, target: target, size: m.size)
                let color: Color = Theme.accentColor
                Canvas { canvas, _ in
                    canvas.addFilter(.alphaThreshold(min: 0.5, color: color))
                    canvas.addFilter(.blur(radius: 2))
                    canvas.drawLayer { layer in
                        for blob in shapes {
                            let box: CGRect = CGRect(x: blob.center.x - blob.radius, y: blob.center.y + lift - blob.radius,
                                                     width: blob.radius * 2, height: blob.radius * 2)
                            layer.fill(Path(ellipseIn: box), with: .color(.white))
                        }
                    }
                }
                .opacity(flightOpacity(t))
            }
            .frame(width: area.width, height: area.height + lift)
            .offset(y: -lift)
        }
    }
}
