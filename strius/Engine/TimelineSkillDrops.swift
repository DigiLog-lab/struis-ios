import Foundation

/// 解いた後のカードに出す、知識グラフの粒。今のカードのスキルと、その前後 1 段だけを切り出す(全部は出さない)。
/// 粒の状態は答案の記録から毎回計算する(新しい列は持たない)。必要な正解数は見せず、進みは液体の量で見せる。
nonisolated enum TimelineSkillDropState: Equatable, Sendable {
    /// 定着した。
    case settled
    /// 確かめ待ち(先へ進んでよい、または「できると推定」)。後日の確認の 1 問で定着する。
    case waiting
    /// 練習中。進み(0〜1)。× では戻さない(これまでで一番進んだ所で止める)。
    case open(Double)
    /// まだ答案が無い。
    case closed
}

nonisolated struct TimelineSkillDrop: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    var state: TimelineSkillDropState
    /// 今のカードが使うスキルか。
    let isFocus: Bool
    /// 前提からの段(前提が無い粒が 0)。
    let layer: Int
    /// 同じ段の中での並び。
    let row: Int
}

nonisolated struct TimelineSkillDropLink: Identifiable, Equatable, Sendable {
    /// 前提の側。
    let from: String
    /// 使う側。
    let to: String
    var id: String { from + ">" + to }
}

nonisolated struct TimelineSkillDropGraph: Equatable, Sendable {
    var drops: [TimelineSkillDrop]
    var links: [TimelineSkillDropLink]
    /// 粒の下に出す 1 行(スキルの名前と、その後に続く文)。出すことが無ければ nil。
    var caption: Caption?

    nonisolated struct Caption: Equatable, Sendable {
        let name: String
        let tail: String
    }

    /// 解いた後のカードの列に出す粒の数の上限。
    static let limit: Int = 9
    /// 知識グラフの画面に出す粒の数の上限。
    static let wideLimit: Int = 40

    var layerCount: Int { (drops.map(\.layer).max() ?? 0) + 1 }
    var rowCount: Int { Dictionary(grouping: drops, by: \.layer).values.map(\.count).max() ?? 1 }

    /// 粒の下の 1 行。今のカードのスキルのうち、確かめ待ちになったもの(無ければ、あと少しのもの)について書く。
    static func caption(for drops: [TimelineSkillDrop]) -> Caption? {
        let focus: [TimelineSkillDrop] = drops.filter(\.isFocus)
        if let waiting: TimelineSkillDrop = focus.first(where: { $0.state == .waiting }) {
            return Caption(name: waiting.name, tail: "は今日の分が完了。後日の確認1問で定着。")
        }
        let nearly: TimelineSkillDrop? = focus.first { drop in
            if case .open(let value) = drop.state { return value >= 0.6 } else { return false }
        }
        return nearly.map { Caption(name: $0.name, tail: "、もう少し。") }
    }

    /// 練習中の粒の進み。直近5問の ○ の数を、これまでで一番多かった時の値で止める(× で減らさない)。
    static func fill(_ marks: [Bool]) -> Double {
        var best: Int = 0
        for end in marks.indices {
            best = max(best, marks[...end].suffix(TimelineRules.clearWindow).filter { $0 }.count)
        }
        // ○ がまだ無い(× だけ)時は、底が濡れる程度にする(始めたことだけが分かる)。
        guard best > 0 else { return 0.06 }
        return min(0.9, Double(best) / Double(TimelineRules.clearNeeded) * 0.9)
    }
}

extension TimelineMachine {
    /// そのカードの粒のグラフ。カードのスキルが知識グラフに無ければ nil。
    /// `wide` が偽なら、カードのスキルと前後 1 段(解いた後のカードの列)。真なら、カードのスキルと前提の線でつながるスキル全体
    /// (知識グラフの画面。近い順に上限まで)。
    func skillDropGraph(for card: TimelineCardRecord, wide: Bool = false) -> TimelineSkillDropGraph? {
        let active: [String: TimelineSkillRecord] = Dictionary(uniqueKeysWithValues: activeSkills.map { ($0.id, $0) })
        let focus: [String] = card.skills.filter { active[$0] != nil }
        guard !focus.isEmpty else { return nil }
        let allLinks: [TimelineSkillDropLink] = edges.values
            .filter { $0.relation == "prerequisite" && $0.skillId != $0.requiresSkillId && active[$0.skillId] != nil && active[$0.requiresSkillId] != nil }
            .map { TimelineSkillDropLink(from: $0.requiresSkillId, to: $0.skillId) }
            .sorted { $0.id < $1.id }
        func prerequisites(_ id: String) -> [String] { allLinks.filter { $0.to == id }.map(\.from) }
        func dependents(_ id: String) -> [String] { allLinks.filter { $0.from == id }.map(\.to) }

        let limit: Int = wide ? TimelineSkillDropGraph.wideLimit : TimelineSkillDropGraph.limit
        var chosen: [String] = []
        func add(_ ids: [String]) {
            for id in ids where !chosen.contains(id) && chosen.count < limit { chosen.append(id) }
        }
        add(focus)
        if wide {
            // 今のカードのスキルから、前提の線を両方向へ 1 段ずつ広げる(近い順に、上限まで)。
            var frontier: [String] = focus
            while !frontier.isEmpty, chosen.count < limit {
                let before: Int = chosen.count
                add(frontier.flatMap { dependents($0) + prerequisites($0) })
                frontier = Array(chosen[before...])
            }
        } else {
            // 今のカードのスキル → それを使う先 → その前提 → 先の前提、の順に、上限まで入れる。
            let next: [String] = focus.flatMap(dependents)
            add(next)
            add(focus.flatMap(prerequisites))
            add(next.flatMap(prerequisites))
        }
        let links: [TimelineSkillDropLink] = allLinks.filter { chosen.contains($0.from) && chosen.contains($0.to) }

        // 段: 切り出した中で、前提をたどった一番長い道の長さ。
        var layers: [String: Int] = [:]
        func layer(_ id: String, _ seen: Set<String>) -> Int {
            if let known: Int = layers[id] { return known }
            let parents: [String] = links.filter { $0.to == id && !seen.contains($0.from) }.map(\.from)
            let value: Int = (parents.map { layer($0, seen.union([id])) }.max() ?? -1) + 1
            layers[id] = value
            return value
        }
        for id in chosen { _ = layer(id, []) }

        // 段の中の並び: 前の段でつながっている粒の並びの平均が小さい順(線が交わりにくい)。
        var rows: [String: Int] = [:]
        for index in 0...(layers.values.max() ?? 0) {
            let members: [String] = chosen.filter { layers[$0] == index }
            func weight(_ id: String) -> Double {
                let parents: [Int] = links.filter { $0.to == id }.compactMap { rows[$0.from] }
                return parents.isEmpty ? Double(chosen.firstIndex(of: id) ?? 0) : Double(parents.reduce(0, +)) / Double(parents.count)
            }
            for (row, id) in members.sorted(by: { (weight($0), $0) < (weight($1), $1) }).enumerated() { rows[id] = row }
        }

        let marks: [String: [Bool]] = countedMarks.mapValues { $0.map(\.correct) }
        func state(_ skill: TimelineSkillRecord) -> TimelineSkillDropState {
            if skill.status == "mastered" { return .settled }
            let list: [Bool] = marks[skill.id] ?? []
            if TimelineRules.isCleared(list) || skill.status == "assumed" { return .waiting }
            return list.isEmpty ? .closed : .open(TimelineSkillDropGraph.fill(list))
        }
        let drops: [TimelineSkillDrop] = chosen.compactMap { id in
            guard let skill: TimelineSkillRecord = active[id] else { return nil }
            return TimelineSkillDrop(id: id, name: skill.name, state: state(skill), isFocus: focus.contains(id), layer: layers[id] ?? 0, row: rows[id] ?? 0)
        }
        return TimelineSkillDropGraph(drops: drops, links: links, caption: TimelineSkillDropGraph.caption(for: drops))
    }
}

/// 上の帯に出す「区切りまでの問題数」の点 1 つ。
nonisolated enum TimelineGoalDot: Equatable, Sendable {
    /// 解いて ○ だった。
    case correct
    /// 解いて × だった。
    case wrong
    /// これから解く分。
    case empty
}

extension TimelineRules {
    /// 「先へ進んでよい」になるまでに、最短であと何問か(この先が全部 ○ だった場合)。もう先へ進んでよいなら 0。
    static func remainingToClear(_ marks: [Bool]) -> Int {
        var list: [Bool] = marks
        var count: Int = 0
        while !isCleared(list), count < clearWindow {
            list.append(true)
            count += 1
        }
        return count
    }
}

extension TimelineMachine {
    /// そのカードの「区切りまでの問題数」。区切りは、カードのスキルが「先へ進んでよい」(直近5問中4問 ○)になる所。
    /// 点は 5 つ(判定の窓の大きさ)で、区切りの時に窓に残る答案(○ か ×)と、最短であと解く分(空)を左から並べる。
    /// カードのスキルが 2 つ以上ある時は、いちばん最近 ○× が付いたスキルで数える(採点は ○× を 1 つのスキルに付けるので、
    /// 解いた直後に点が動くのはそのスキル)。どれにもまだ ○× が無ければ、区切りが一番遠いスキルで数える。
    /// カードのスキルが知識グラフに無ければ nil。
    func goalDots(for card: TimelineCardRecord) -> [TimelineGoalDot]? {
        let focus: [TimelineSkillRecord] = card.skills.compactMap { skills[$0] }.filter(\.isActive)
        guard !focus.isEmpty else { return nil }
        let counted: [String: [CountedMark]] = countedMarks
        func remaining(_ skill: TimelineSkillRecord) -> Int {
            let list: [Bool] = (counted[skill.id] ?? []).map(\.correct)
            // 定着した点と、答案の無い「できると推定」の点は、もう区切りを越えている。
            let passed: Bool = skill.status == "mastered" || (skill.status == "assumed" && list.isEmpty)
            return passed ? 0 : TimelineRules.remainingToClear(list)
        }
        let latest: TimelineSkillRecord? = focus
            .compactMap { skill in (counted[skill.id]?.last?.at).map { (skill: skill, at: $0) } }
            .max { $0.at < $1.at }?.skill
        guard let chosen: TimelineSkillRecord = latest ?? focus.max(by: { remaining($0) < remaining($1) }) else { return nil }
        let left: Int = remaining(chosen)
        let done: Int = TimelineRules.clearWindow - left
        let kept: [Bool] = Array((counted[chosen.id] ?? []).map(\.correct).suffix(done))
        let padding: [TimelineGoalDot] = Array(repeating: TimelineGoalDot.correct, count: max(0, done - kept.count))
        let solved: [TimelineGoalDot] = kept.map { $0 ? TimelineGoalDot.correct : TimelineGoalDot.wrong }
        return padding + solved + Array(repeating: TimelineGoalDot.empty, count: left)
    }
}
