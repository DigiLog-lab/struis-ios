import SwiftUI

/// 予告は出題が決まった後で作る。出題順は変更せず、不意打ちの解法や答えは見せない。
nonisolated struct TimelineGoalIntro: Equatable {
    let unit: String?
    let name: String
    let explanation: String

    init?(goal: TimelineGoalReached, card: TimelineCardRecord?, step: TimelineStepUp?, machine: TimelineMachine, unit: String?) {
        guard let card, machine.isFreshForPage(card.id), card.origin != "review",
              machine.surpriseSkill(of: card) == nil else { return nil }
        let candidates = card.skills.compactMap { machine.skills[$0] }.filter {
            $0.isActive && $0.id != goal.skillID && $0.status == "practicing"
        }
        let skill: TimelineSkillRecord?
        if let step, step.cardID == card.id {
            skill = candidates.first { $0.id == step.skillID }
        } else {
            // 次のページの先頭が別の練習なら、その問題のスキルが一つに絞れる時だけ予告する。
            let cleared = machine.clearedSkills
            let fresh = candidates.filter { !cleared.contains($0.id) }
            skill = fresh.count == 1 ? fresh.first : nil
        }
        guard let skill else { return nil }
        let title = MathPlainText.preview(skill.name)
        guard !title.isEmpty else { return nil }
        self.name = title
        self.unit = unit
        let previous = MathPlainText.preview(goal.skillName)
        let buildsOnGoal = card.skills.contains(goal.skillID) || goal.graph.links.contains { $0.from == goal.skillID && $0.to == skill.id }
        if buildsOnGoal, previous == "頂点の座標", title == "最小値",
           unit?.contains("二次関数") == true || TimelineExpression.vertex(of: card.math) != nil {
            explanation = "次は、頂点の座標を使って\n二次関数の最小値を求めます。"
        } else if buildsOnGoal, !previous.isEmpty, previous.count <= 11, title.count <= 12 {
            explanation = "次は、\(previous)を使って\n\(title)に取り組みます。"
        } else {
            let question = MathPlainText.preview(card.question.isEmpty ? card.prompt : card.question)
            if !question.isEmpty && question.count <= 24 && !question.contains("\\") {
                explanation = "次の問題\n" + question
            } else {
                explanation = "次の問題では、\n「\(title)」を練習します。"
            }
        }
    }
}

/// 直前に解いた式。二次関数のときだけ実際の頂点と開く向きから点の出発位置を決める。
nonisolated struct TimelineGoalFormula {
    let text: String
    let opensUp: Bool?
    let coordinates: String?

    init?(_ math: String) {
        let plain = MathPlainText.preview(math.contains("$") ? math : "\\(" + math + "\\)")
        guard !plain.isEmpty, plain.count <= 32, !plain.contains("\\") else { return nil }
        text = plain
        guard let vertex = TimelineExpression.vertex(of: math), vertex.x.isFinite, vertex.y.isFinite,
              let f = try? TimelineExpression.parse(math), let variable = f.variables.first,
              let side = f.evaluate([variable: vertex.x + 1]), side.isFinite, side != vertex.y else {
            opensUp = nil
            coordinates = nil
            return
        }
        opensUp = side > vertex.y
        // 近似値を正確な座標として書かない。整数で短く表示できるものだけ添える。
        let values = [vertex.x, vertex.y]
        if values.allSatisfy({ abs($0) < 1000 && abs($0 - $0.rounded()) < 1e-8 }) {
            coordinates = "(\(Int(vertex.x.rounded())), \(Int(vertex.y.rounded())))"
        } else {
            coordinates = nil
        }
    }

    var dotY: CGFloat { opensUp == false ? 9 : 52 }
}

struct TimelineGoalCurve: View {
    let formula: TimelineGoalFormula
    let drawn: Bool
    let showsPoint: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text(formula.text)
                .font(.system(size: 17, design: .serif)).frame(height: 20)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let up = formula.opensUp {
                Path { path in
                    let edge: CGFloat = up ? 9 : 52
                    path.move(to: CGPoint(x: 0, y: edge))
                    path.addQuadCurve(to: CGPoint(x: 136, y: edge),
                                      control: CGPoint(x: 68, y: 2 * formula.dotY - edge))
                }
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(Theme.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .frame(width: 136, height: 60)
                .overlay {
                    if let coordinates = formula.coordinates {
                        Text(coordinates).font(Typography.caption)
                            .opacity(showsPoint ? 1 : 0)
                            .offset(x: 48, y: up ? 28 : -28)
                    }
                }
            }
        }
        .foregroundStyle(Theme.secondaryText)
    }
}

/// ズーム後も同じ線をガラスの後ろに残す。両端だけ薄くし、屈折はシステムに任せる。
struct TimelineGoalSkillLink: View {
    let tip: CGPoint
    let expanded: Bool
    let drawn: Bool

    var body: some View {
        let copper = Theme.accentColor
        let end = copper.opacity(expanded ? 0 : 0.8)
        let middle = copper.opacity(expanded ? 0.48 : 0.8)
        Path { path in
            path.move(to: .zero)
            path.addCurve(to: CGPoint(x: 40, y: 29),
                          control1: CGPoint(x: 20, y: 17), control2: CGPoint(x: 40, y: 4))
        }
        .trim(from: 0, to: drawn ? 1 : 0)
        .stroke(LinearGradient(colors: [end, middle, end], startPoint: .topLeading, endPoint: .bottomTrailing),
                style: StrokeStyle(lineWidth: expanded ? 1 : 1.7, lineCap: .round))
        .frame(width: 40, height: 29)
        .scaleEffect(expanded ? 4 : 1, anchor: .bottomTrailing)
        .position(x: tip.x - 20, y: tip.y - 14.5)
    }
}
