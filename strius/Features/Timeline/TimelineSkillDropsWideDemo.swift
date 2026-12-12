import Foundation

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
