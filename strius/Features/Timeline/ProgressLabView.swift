#if DEBUG
import SwiftUI

// 進みの表示の見本(検討の材料。本番の画面からは開けない)。
// `-progress-lab -progress-lab-page A` で開く(A〜G)。どの案も同じ3つの場面を描く:
//   1. 解いている途中  2. × で止まり、次の小単元が開いた  3. 今日の分が済み、明日の確認を待っている
// 決まりは共通: 必要な正解数は見せない。× でゲージは戻さず止める。定着は翌日の確認で決まる。小単元は同時に2つまで開く。

/// 小単元 1 つの状態。
enum ProgressLabState: Equatable {
    /// 定着した。
    case settled
    /// 今日の分は済んだ。明日の確認 1 問で定着。
    case tomorrow
    /// 開いている(進み 0〜1)。
    case open(Double)
    /// まだ開いていない。
    case closed

    var isOpen: Bool { if case .open = self { return true } else { return false } }
    var fraction: Double { if case .open(let value) = self { return value } else { return 0 } }
}

struct ProgressLabSubunit: Identifiable {
    let id: Int
    let name: String
    let state: ProgressLabState
}

/// 1 行の文の区切り(`strong` は小単元の名前など、太く見せる所)。
struct ProgressLabPhrase {
    let text: String
    let strong: Bool
}

struct ProgressLabScene: Identifiable {
    let id: Int
    let caption: String
    let phrases: [ProgressLabPhrase]
    let subunits: [ProgressLabSubunit]

    static let unitTitle: String = "静電気力と電場"
    private static let names: [String] = ["電荷と帯電", "クーロンの法則", "力の重ね合わせ", "電場の定義", "電気力線"]

    private static func make(_ id: Int, _ caption: String, _ states: [ProgressLabState], _ phrases: [ProgressLabPhrase]) -> ProgressLabScene {
        let subunits: [ProgressLabSubunit] = states.enumerated().map { index, state in
            ProgressLabSubunit(id: index, name: names[index], state: state)
        }
        return ProgressLabScene(id: id, caption: caption, phrases: phrases, subunits: subunits)
    }

    static let all: [ProgressLabScene] = [
        make(0, "解いている途中", [.settled, .settled, .open(0.62), .closed, .closed],
             [ProgressLabPhrase(text: "力の重ね合わせ", strong: true), ProgressLabPhrase(text: "、もう少し。", strong: false)]),
        make(1, "× で止まり、次の小単元が開いた", [.settled, .settled, .open(0.62), .open(0.28), .closed],
             [ProgressLabPhrase(text: "力の重ね合わせ", strong: true), ProgressLabPhrase(text: "は一旦置いて、", strong: false),
              ProgressLabPhrase(text: "電場の定義", strong: true), ProgressLabPhrase(text: "へ。", strong: false)]),
        make(2, "今日の分が済んだ", [.settled, .settled, .tomorrow, .open(0.28), .closed],
             [ProgressLabPhrase(text: "力の重ね合わせ", strong: true), ProgressLabPhrase(text: "は今日の分が完了。明日の1問で定着。", strong: false)]),
    ]

    var settledCount: Int { subunits.filter { $0.state == .settled }.count }

    func line(size: CGFloat) -> AttributedString {
        var result: AttributedString = AttributedString()
        for phrase in phrases {
            // 小単元の名前の途中では改行しない(文字の間に WORD JOINER)。
            let text: String = phrase.strong ? phrase.text.map { String($0) }.joined(separator: "\u{2060}") : phrase.text
            var part: AttributedString = AttributedString(text)
            part.font = Typography.sans(size: size, weight: phrase.strong ? .bold : .medium)
            part.foregroundColor = phrase.strong ? Theme.primaryText : Theme.secondaryText
            result.append(part)
        }
        return result
    }
}

struct ProgressLabView: View {
    private let page: String = (UserDefaults.standard.string(forKey: "progress-lab-page") ?? "A").uppercased()

    private var title: String {
        switch page {
        case "B": "B しずく"
        case "C": "C 画面の端のレール"
        case "D": "D 輪"
        case "E": "E 地層"
        case "F": "F 文だけ"
        case "G": "G カードの縁"
        default: "A 帯"
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Theme.ground.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("進みの表示の見本").font(Typography.eyebrow).foregroundStyle(Theme.tertiaryText)
                    Text(title).font(Typography.title).foregroundStyle(Theme.primaryText)
                }
                if page == "C" {
                    ProgressLabRailPage()
                } else {
                    ForEach(ProgressLabScene.all) { scene in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(scene.caption).font(Typography.caption).foregroundStyle(Theme.secondaryText)
                            card(scene)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
    }

    @ViewBuilder
    private func card(_ scene: ProgressLabScene) -> some View {
        switch page {
        case "B": ProgressLabCard { unitTitle; ProgressLabDrops(scene: scene); line(scene) }
        case "D": ProgressLabCard { ProgressLabRing(scene: scene) }
        case "E": ProgressLabCard { unitTitle; ProgressLabStrata(scene: scene) }
        case "F": ProgressLabCard { ProgressLabWords(scene: scene) }
        case "G": ProgressLabEdgeCard(scene: scene)
        default: ProgressLabCard { unitTitle; ProgressLabBand(scene: scene); line(scene) }
        }
    }

    private var unitTitle: some View {
        Text(ProgressLabScene.unitTitle).font(Typography.sans(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText)
    }

    private func line(_ scene: ProgressLabScene) -> some View {
        Text(scene.line(size: 15)).fixedSize(horizontal: false, vertical: true)
    }
}

/// 解いた後に出るカード(今の `timeline-reveal` と同じ地と角丸)。
private struct ProgressLabCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

private let progressLabTrack: Color = Theme.primaryText.opacity(0.10)

// MARK: - A 帯

/// 小単元を 5 つの区切りにした 1 本の帯。定着は塗り、明日の確認待ちは薄い塗りと点線、開いている所は中で伸びる。
private struct ProgressLabBand: View {
    let scene: ProgressLabScene

    var body: some View {
        HStack(spacing: 5) {
            ForEach(scene.subunits) { subunit in
                segment(subunit.state).frame(height: subunit.state.isOpen ? 14 : 10)
            }
        }
        .frame(height: 14)
    }

    @ViewBuilder
    private func segment(_ state: ProgressLabState) -> some View {
        switch state {
        case .settled:
            Capsule().fill(Theme.accentColor)
        case .tomorrow:
            Capsule().fill(Theme.accentColor.opacity(0.28))
                .overlay { Capsule().strokeBorder(Theme.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])) }
        case .open(let fraction):
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(progressLabTrack)
                    Capsule().fill(Theme.accentColor).frame(width: max(proxy.size.height, proxy.size.width * fraction))
                }
            }
        case .closed:
            Capsule().fill(progressLabTrack)
        }
    }
}

// MARK: - B しずく

/// 小単元ごとの器に、銅色の液体が溜まる。定着した器は Liquid Glass の粒になり、隣どうしが溶け合って 1 つの塊になる。
private struct ProgressLabDrops: View {
    let scene: ProgressLabScene
    private let size: CGFloat = 46

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(scene.subunits) { subunit in
                    vessel(subunit.state).frame(width: size, height: size)
                }
            }
        }
        .frame(height: size)
    }

    @ViewBuilder
    private func vessel(_ state: ProgressLabState) -> some View {
        switch state {
        case .settled:
            Color.clear.glassEffect(.regular.tint(Theme.accentColor), in: Circle())
        case .tomorrow:
            ZStack {
                Circle().fill(Theme.accentColor.opacity(0.30))
                Circle().strokeBorder(Theme.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
            }
        case .open(let fraction):
            ZStack {
                Circle().fill(Theme.card)
                ProgressLabWave(level: fraction, amplitude: 2.2).fill(Theme.accentColor).clipShape(Circle())
                Circle().strokeBorder(Theme.accentColor.opacity(0.55), lineWidth: 1.5)
            }
        case .closed:
            Circle().strokeBorder(progressLabTrack, lineWidth: 1.5)
        }
    }
}

/// 下から `level`(0〜1)まで満ちた液体。水面はゆるい波。
private struct ProgressLabWave: Shape {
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

// MARK: - C 画面の端のレール

/// カードには何も足さず、画面の右端に細いレールを常に出す。小単元が 2 つ開いた時は、レールが 2 本に分かれる。
private struct ProgressLabRailPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(ProgressLabScene.all) { scene in
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressLabRailScreen(scene: scene).frame(height: 330)
                        Text(scene.caption).font(Typography.micro).foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("問題の画面の右端に常に出す案。上から下へ進み、太い所が定着、点線が明日の確認待ち、丸が今いる所。")
                .font(Typography.caption).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ProgressLabRailScreen: View {
    let scene: ProgressLabScene

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Theme.Radius.cardLarge, style: .continuous).fill(Theme.card)
            RoundedRectangle(cornerRadius: Theme.Radius.cardLarge, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1)
            // 問題文の代わりの線。
            VStack(alignment: .leading, spacing: 8) {
                ForEach([0.78, 0.62, 0.70, 0.40], id: \.self) { width in
                    GeometryReader { proxy in
                        Capsule().fill(progressLabTrack).frame(width: (proxy.size.width - 26) * width)
                    }
                    .frame(height: 7)
                }
            }
            .padding(.leading, 12).padding(.top, 22)
            Canvas { canvas, size in draw(&canvas, size: size) }
        }
    }

    private func draw(_ canvas: inout GraphicsContext, size: CGSize) {
        let accent: GraphicsContext.Shading = .color(Theme.accentColor)
        let track: GraphicsContext.Shading = .color(progressLabTrack)
        let x: CGFloat = size.width - 13
        let top: CGFloat = 22
        let bottom: CGFloat = size.height - 22
        let count: Int = scene.subunits.count
        let step: CGFloat = (bottom - top) / CGFloat(count)
        let round: StrokeStyle = StrokeStyle(lineWidth: 3, lineCap: .round)
        let twoOpen: Bool = scene.subunits.filter { $0.state.isOpen }.count == 2

        func line(_ fromY: CGFloat, _ toY: CGFloat, at lineX: CGFloat, _ shading: GraphicsContext.Shading, _ style: StrokeStyle) {
            var path: Path = Path()
            path.move(to: CGPoint(x: lineX, y: fromY))
            path.addLine(to: CGPoint(x: lineX, y: toY))
            canvas.stroke(path, with: shading, style: style)
        }

        var firstOpenEnd: CGPoint?
        for (index, subunit) in scene.subunits.enumerated() {
            let startY: CGFloat = top + step * CGFloat(index) + 4
            let endY: CGFloat = top + step * CGFloat(index + 1) - 4
            switch subunit.state {
            case .settled:
                line(startY, endY, at: x, accent, StrokeStyle(lineWidth: 5, lineCap: .round))
            case .tomorrow:
                line(startY, endY, at: x, accent, StrokeStyle(lineWidth: 3, lineCap: .round, dash: [1, 7]))
            case .open(let fraction):
                // 2 つ目に開いた小単元は、左へ分かれた線にする。
                let branch: Bool = twoOpen && firstOpenEnd != nil
                let lineX: CGFloat = branch ? x - 12 : x
                let reach: CGFloat = startY + (endY - startY) * fraction
                line(startY, endY, at: lineX, track, round)
                line(startY, reach, at: lineX, accent, round)
                if branch, let from = firstOpenEnd {
                    var curve: Path = Path()
                    curve.move(to: from)
                    curve.addCurve(to: CGPoint(x: lineX, y: startY), control1: CGPoint(x: from.x - 14, y: from.y + 6),
                                   control2: CGPoint(x: lineX, y: startY - 22))
                    canvas.stroke(curve, with: accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                let bead: CGRect = CGRect(x: lineX - 5.5, y: reach - 5.5, width: 11, height: 11)
                canvas.fill(Path(ellipseIn: bead.insetBy(dx: -2.5, dy: -2.5)), with: .color(Theme.card))
                if branch || !twoOpen {
                    canvas.fill(Path(ellipseIn: bead), with: accent)
                } else {
                    // 止まっている方は、中を抜いた丸。
                    canvas.stroke(Path(ellipseIn: bead.insetBy(dx: 1, dy: 1)), with: accent, lineWidth: 2)
                }
                if firstOpenEnd == nil { firstOpenEnd = CGPoint(x: lineX, y: reach) }
            case .closed:
                line(startY, endY, at: x, track, round)
            }
        }
    }
}

// MARK: - D 輪

/// 単元を 1 つの輪にし、小単元を 5 つの弧にする。順番ではなく「全体のうちどれだけ埋まったか」で見せる。
private struct ProgressLabRing: View {
    let scene: ProgressLabScene

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            ZStack {
                ForEach(scene.subunits) { subunit in arc(subunit) }
                Text("\(scene.settledCount) / \(scene.subunits.count)")
                    .font(Typography.sans(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(Theme.primaryText)
            }
            .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 6) {
                Text(ProgressLabScene.unitTitle).font(Typography.sans(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText)
                Text(scene.line(size: 15)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func arc(_ subunit: ProgressLabSubunit) -> some View {
        let count: Double = Double(scene.subunits.count)
        let gap: Double = 0.022
        let from: Double = Double(subunit.id) / count + gap
        let to: Double = Double(subunit.id + 1) / count - gap
        let solid: StrokeStyle = StrokeStyle(lineWidth: 9, lineCap: .round)
        ZStack {
            switch subunit.state {
            case .settled:
                Circle().trim(from: from, to: to).stroke(Theme.accentColor, style: solid)
            case .tomorrow:
                Circle().trim(from: from, to: to).stroke(Theme.accentColor.opacity(0.22), style: solid)
                Circle().trim(from: from, to: to).stroke(Theme.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [1, 6]))
            case .open(let fraction):
                Circle().trim(from: from, to: to).stroke(progressLabTrack, style: solid)
                Circle().trim(from: from, to: from + (to - from) * fraction).stroke(Theme.accentColor, style: solid)
            case .closed:
                Circle().trim(from: from, to: to).stroke(progressLabTrack, style: solid)
            }
        }
        .rotationEffect(Angle.degrees(-90))
        .padding(5)
    }
}

// MARK: - E 地層

/// 小単元を下から積む。定着した層は濃く、明日の確認待ちの層は斜線(乾くのを待つ)、開いている層は左から満ちる。
private struct ProgressLabStrata: View {
    let scene: ProgressLabScene

    var body: some View {
        VStack(spacing: 3) {
            ForEach(scene.subunits.reversed()) { subunit in layer(subunit) }
        }
    }

    private func layer(_ subunit: ProgressLabSubunit) -> some View {
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return ZStack(alignment: .leading) {
            switch subunit.state {
            case .settled:
                shape.fill(Theme.accentColor)
            case .tomorrow:
                shape.fill(Theme.accentColor.opacity(0.24))
                ProgressLabHatch().stroke(Theme.accentColor.opacity(0.55), lineWidth: 1).clipShape(shape)
            case .open(let fraction):
                shape.fill(progressLabTrack)
                GeometryReader { proxy in
                    shape.fill(Theme.accentColor.opacity(0.55)).frame(width: proxy.size.width * fraction)
                }
            case .closed:
                shape.fill(progressLabTrack.opacity(0.6))
            }
            HStack {
                Text(subunit.name).font(Typography.sans(size: 12, weight: subunit.state == .closed ? .medium : .bold))
                Spacer()
                if subunit.state == .tomorrow { Text("明日").font(Typography.sans(size: 11, weight: .bold)) }
            }
            .foregroundStyle(subunit.state == .settled ? Theme.onAccent : (subunit.state == .closed ? Theme.tertiaryText : Theme.primaryText))
            .padding(.horizontal, 10)
        }
        .frame(height: 24)
    }
}

/// 斜めの線の地。
private struct ProgressLabHatch: Shape {
    func path(in rect: CGRect) -> Path {
        var path: Path = Path()
        var x: CGFloat = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 7
        }
        return path
    }
}

// MARK: - F 文だけ

/// 図を置かず、文だけで伝える。
private struct ProgressLabWords: View {
    let scene: ProgressLabScene

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(scene.line(size: 20)).fixedSize(horizontal: false, vertical: true)
            Text("\(ProgressLabScene.unitTitle)・\(scene.subunits.count)つのうち\(scene.settledCount)つが定着")
                .font(Typography.sans(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText)
        }
    }
}

// MARK: - G カードの縁

/// カードの縁そのものをゲージにする。縁を 5 つに分け、定着した分だけ縁が濃くなる。カードの中は文だけ。
private struct ProgressLabEdgeCard: View {
    let scene: ProgressLabScene

    var body: some View {
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        let outline: ProgressLabOutline = ProgressLabOutline(radius: Theme.Radius.card)
        VStack(alignment: .leading, spacing: 8) {
            Text(ProgressLabScene.unitTitle).font(Typography.sans(size: 13, weight: .medium)).foregroundStyle(Theme.secondaryText)
            Text(scene.line(size: 15)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentColor.opacity(0.10), in: shape)
        .overlay {
            ZStack {
                ForEach(scene.subunits) { subunit in edge(subunit, shape: outline) }
            }
        }
    }

    @ViewBuilder
    private func edge(_ subunit: ProgressLabSubunit, shape: ProgressLabOutline) -> some View {
        let count: Double = Double(scene.subunits.count)
        let gap: Double = 0.012
        let from: Double = Double(subunit.id) / count + gap
        let to: Double = Double(subunit.id + 1) / count - gap
        let solid: StrokeStyle = StrokeStyle(lineWidth: 4, lineCap: .round)
        switch subunit.state {
        case .settled:
            shape.trim(from: from, to: to).stroke(Theme.accentColor, style: solid)
        case .tomorrow:
            shape.trim(from: from, to: to).stroke(Theme.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [1, 7]))
        case .open(let fraction):
            shape.trim(from: from, to: to).stroke(progressLabTrack, style: solid)
            shape.trim(from: from, to: from + (to - from) * fraction).stroke(Theme.accentColor, style: solid)
        case .closed:
            shape.trim(from: from, to: to).stroke(progressLabTrack, style: solid)
        }
    }
}

/// 角の丸い四角の縁。左上の角のすぐ右から始まり、時計回りに 1 周する(`trim` の 0 が左上になる)。
private struct ProgressLabOutline: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r: CGFloat = min(radius, min(rect.width, rect.height) / 2)
        var path: Path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: Angle.degrees(-90), endAngle: Angle.degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: Angle.degrees(0), endAngle: Angle.degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: Angle.degrees(90), endAngle: Angle.degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: Angle.degrees(180), endAngle: Angle.degrees(270), clockwise: false)
        return path
    }
}
#endif
