import SwiftUI

#if DEBUG
// 試作(2026-12-11、持ち主に見せる見本。まだ本番の画面には使わない): スキルの玉は空から始まって溜まっていき、一度溜めた分は減らさない。
// 満杯になった後の進み(確かめ待ち → 定着 → 定着後の復習)は、液体の色の濃さで表す。
// - `-orb-sample`: 段階を全部並べた見本(上が完了カードの大きな玉、下がスキルマップの粒)。
// - `-orb-sample-play`: 大きな玉 1 つが、空から満杯、満杯から濃くなるまでを順に動かす(録画用)。

/// 玉の 1 段階。`level` は液体の量(0〜1)、`depth` は満杯の後の濃さ(0〜3)。
struct TimelineOrbStage: Identifiable {
    let id: Int
    let title: String
    let detail: String
    let level: Double
    let depth: Int

    static let all: [TimelineOrbStage] = [
        TimelineOrbStage(id: 0, title: "まだ", detail: "答案なし", level: 0, depth: 0),
        TimelineOrbStage(id: 1, title: "○ 1問", detail: "1/4", level: 0.25, depth: 0),
        TimelineOrbStage(id: 2, title: "○ 2問", detail: "× では減らない", level: 0.5, depth: 0),
        TimelineOrbStage(id: 3, title: "○ 3問", detail: "3/4", level: 0.75, depth: 0),
        TimelineOrbStage(id: 4, title: "満杯", detail: "確かめ待ち", level: 1, depth: 0),
        TimelineOrbStage(id: 5, title: "定着", detail: "後日の1問 ○", level: 1, depth: 1),
        TimelineOrbStage(id: 6, title: "復習 ○ 2回", detail: "もっと濃く", level: 1, depth: 2),
        TimelineOrbStage(id: 7, title: "復習 ○ 4回〜", detail: "いちばん濃い", level: 1, depth: 3),
    ]
}

enum TimelineOrbSample {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-orb-sample") || isPlay }
    static var isPlay: Bool { ProcessInfo.processInfo.arguments.contains("-orb-sample-play") }

    /// 濃さ 0〜3 の液体の色。0 は今の練習中の液体と同じ薄い銅色、1 は今の定着の銅色、2・3 はそれより濃い銅色。
    static func color(depth: Int) -> Color {
        switch depth {
        case 0: return Theme.accentColor.opacity(TimelineDropSwatch.liquidOpacity)
        case 1: return Theme.accentColor
        case 2: return dynamic(light: (0.600, 0.341, 0.153), dark: (0.784, 0.443, 0.204))
        default: return dynamic(light: (0.478, 0.239, 0.094), dark: (0.706, 0.329, 0.125))
        }
    }

    private static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(uiColor: UIColor { trait in
            let c: (Double, Double, Double) = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

/// 完了カードの大きな玉(本物と同じく、液体を Liquid Glass の後ろに置く)。
struct TimelineOrbSampleBall: View {
    let level: Double
    let depth: Int
    let size: CGFloat

    var body: some View {
        ZStack {
            TimelineGoalLiquid(level: level, amplitude: level < 1 ? 3 : 0)
                .fill(TimelineOrbSample.color(depth: depth))
                .clipShape(Circle())
            Color.clear.glassEffect(Glass.clear, in: Circle())
        }
        .frame(width: size, height: size)
    }
}

/// スキルマップの粒(本物の知識グラフの粒と同じ作り)。
struct TimelineOrbSampleBead: View {
    let level: Double
    let depth: Int
    var size: CGFloat = 50

    var body: some View {
        Group {
            if level <= 0 {
                ZStack {
                    Circle().fill(Theme.card.opacity(0.45))
                    Circle().strokeBorder(Theme.primaryText.opacity(0.14), lineWidth: 1.5)
                }
            } else {
                ZStack {
                    TimelineDropWave(level: level, amplitude: level < 1 ? 2.2 : 0).fill(TimelineOrbSample.color(depth: depth)).clipShape(Circle())
                    Circle().strokeBorder(Theme.accentColor.opacity(level < 1 ? 0.55 : 0.8), lineWidth: 1.5)
                }
                .glassEffect(.regular, in: Circle())
            }
        }
        .frame(width: size, height: size)
    }
}

struct TimelineOrbSampleScreen: View {
    var body: some View {
        if TimelineOrbSample.isPlay { TimelineOrbSamplePlay() } else { grid }
    }

    private var grid: some View {
        GeometryReader { proxy in
            let columns: Int = proxy.size.width > 700 ? 4 : 2
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("試作・スキルの玉").font(Typography.caption).foregroundStyle(Theme.secondaryText)
                        Text("空から溜まり、満杯の後は濃さで進む")
                            .font(Typography.sans(size: 22, weight: .bold)).foregroundStyle(Theme.primaryText)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 10) {
                        ForEach(TimelineOrbStage.all) { stage in cell(stage) }
                    }
                    mapRow
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
        .background(Theme.ground.ignoresSafeArea())
    }

    private func cell(_ stage: TimelineOrbStage) -> some View {
        HStack(spacing: 12) {
            TimelineOrbSampleBall(level: stage.level, depth: stage.depth, size: 76)
            VStack(alignment: .leading, spacing: 6) {
                TimelineOrbSampleBead(level: stage.level, depth: stage.depth, size: 30)
                Text(stage.title).font(Typography.sans(size: 14, weight: .bold)).foregroundStyle(Theme.primaryText).lineLimit(1).minimumScaleFactor(0.7)
                Text(stage.detail).font(Typography.micro).foregroundStyle(Theme.secondaryText).lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Theme.card.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// スキルマップの粒を、知識グラフと同じ大きさ(50pt)で 1 列に並べたもの。
    private var mapRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("スキルマップの粒(実寸)").font(Typography.caption).foregroundStyle(Theme.secondaryText)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(TimelineOrbStage.all) { stage in
                        VStack(spacing: 6) {
                            TimelineOrbSampleBead(level: stage.level, depth: stage.depth)
                            Text(stage.title).font(Typography.sans(size: 11, weight: .medium)).foregroundStyle(Theme.secondaryText).lineLimit(1)
                        }
                        .frame(width: 64)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

/// 大きな玉 1 つを、段階の順に動かす(録画用)。
struct TimelineOrbSamplePlay: View {
    @State private var index: Int = 0
    private var stage: TimelineOrbStage { TimelineOrbStage.all[index] }

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            TimelineOrbSampleBall(level: stage.level, depth: stage.depth, size: 160)
            VStack(spacing: 4) {
                Text(stage.title).font(Typography.sans(size: 24, weight: .bold)).foregroundStyle(Theme.primaryText)
                Text(stage.detail).font(Typography.caption).foregroundStyle(Theme.secondaryText)
            }
            .id(index)
            .transition(.opacity)
            HStack(spacing: 10) {
                ForEach(TimelineOrbStage.all) { item in
                    TimelineOrbSampleBead(level: item.id <= index ? item.level : 0, depth: item.id <= index ? item.depth : 0, size: 28)
                        .opacity(item.id == index ? 1 : 0.6)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(Theme.ground.ignoresSafeArea())
        .task {
            try? await Task.sleep(for: .seconds(3))
            for next in 1..<TimelineOrbStage.all.count {
                withAnimation(.spring(response: 1.0, dampingFraction: 0.7)) { index = next }
                try? await Task.sleep(for: .seconds(1.8))
            }
        }
    }
}
#endif
