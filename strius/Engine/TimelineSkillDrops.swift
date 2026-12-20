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
    /// 定着した後の復習(不意打ち)で ○ になった回数。定着した粒の色の濃さに使う(× でも減らさない)。
    var reviews: Int = 0
    /// ツリーのラベルだけで使う元の数式。短い見出し・読み上げには name を使う。
    var mathLabel: String? = nil
}

/// 粒と区切りの玉の、液体の量と色の濃さ(2026-12-14 に持ち主が決めた)。
/// - 量: 練習中は 0 → 半分、先へ進んでよい(確かめ待ち)で半分、定着(日を空けた不意打ちで ○)で満ちる。前は先へ進んでよいで
///   満ちていて、5 問ほど解いただけで満ちて見えるのが違和感だった。
/// - 色: 進み(`progress`、0〜1)にまっすぐ比例して濃くする。練習中 0 → 0.4、先へ進んでよい 0.4、定着 0.7、定着の後の復習
///   (3・7・21 日後の不意打ち)で ○ になるたびに 0.1 ずつ進む(3 回で 1.0、一番濃い銅色)。× では戻さない。
nonisolated enum TimelineSkillFill {
    /// 先へ進んでよい(確かめ待ち)の量。
    static let clearedLevel: Double = 0.5
    /// 進みの目安: 先へ進んでよい・定着・復習の ○ 1 回分。
    static let clearedProgress: Double = 0.4
    static let settledProgress: Double = 0.7
    static let reviewStep: Double = 0.1
    /// 色の濃さの幅(進み 0 の薄さ〜進み 1 の濃さ)。
    static let lightestOpacity: Double = 0.3
    /// 練習中の粒の見本など、決まった薄さが要る所に使う(先へ進んでよいの色)。
    static var practiceOpacity: Double { opacity(progress: clearedProgress) }

    /// 粒の液体の量(0〜1)。
    static func level(_ state: TimelineSkillDropState) -> Double {
        switch state {
        case .settled: 1
        case .waiting: clearedLevel
        case .open(let progress): min(1, max(0, progress)) * clearedLevel
        case .closed: 0
        }
    }

    /// 進み(0〜1)。
    static func progress(_ state: TimelineSkillDropState, reviews: Int = 0) -> Double {
        switch state {
        case .settled: min(1, settledProgress + Double(max(0, reviews)) * reviewStep)
        case .waiting: clearedProgress
        case .open(let value): min(1, max(0, value)) * clearedProgress
        case .closed: 0
        }
    }

    /// 進みに比例した液体の濃さ。
    static func opacity(progress: Double) -> Double {
        lightestOpacity + (1 - lightestOpacity) * min(1, max(0, progress))
    }

    static func opacity(_ state: TimelineSkillDropState, reviews: Int = 0) -> Double {
        opacity(progress: progress(state, reviews: reviews))
    }

    /// 区切りの玉の、液体の量(満ちた時を 1 とした割合)から決まる進み。半分までは先へ進んでよいまで、半分から上は定着まで。
    static func progress(fraction: Double) -> Double {
        let f: Double = min(1, max(0, fraction))
        return f <= clearedLevel ? f / clearedLevel * clearedProgress
            : clearedProgress + (f - clearedLevel) / (1 - clearedLevel) * (settledProgress - clearedProgress)
    }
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

    /// 出題対象そのものが直接の前提のときだけ、線を逆向きにたどる。
    func reviewTarget(after skillID: String, next: String?) -> TimelineSkillDrop? {
        guard let next, next != skillID, links.contains(where: { $0.to == skillID && $0.from == next }) else { return nil }
        return drops.first { $0.id == next }
    }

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
            let mathLabel = MathPlainText.skillLabelSource(skill.name)
            // 名前の LaTeX は記法が見えないよう、読める文字にして name に持つ(見出し・読み上げ用)。ツリーのラベルは mathLabel で数式として描く。
            return TimelineSkillDrop(id: id, name: MathPlainText.preview(mathLabel), state: state(skill),
                                     isFocus: focus.contains(id), layer: layers[id] ?? 0, row: rows[id] ?? 0,
                                     reviews: skill.status == "mastered" ? reviewsPassed(id) : 0,
                                     mathLabel: mathLabel)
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
    /// そのカードのスキルの、直近 5 問の ○×。区切りの判定は「先へ進んでよい」(直近5問中4問 ○)のまま。
    /// 点は 5 つで、古い順に左から出す。5 問に足りない分は右を空にする。どのスキルの点を出すかは、下の順。
    /// カードのスキルが 2 つ以上ある時に、どのスキルで数えるか:
    ///   - 答えた直後(`attemptID` がその答案): その答案で ○× が付いたスキル(解いた直後に点が動くのはそのスキル。区切りに
    ///     届いた時は、点が全部埋まる)。
    ///   - 解いている間: まだ区切りに届いていないスキルのうち、いちばん最近 ○× が付いたもの。どれにもまだ ○× が無ければ、
    ///     区切りが一番遠いもの。全部届いていれば、点は全部埋まる。
    /// カードのスキルが知識グラフに無ければ nil。
    func goalDots(for card: TimelineCardRecord, answeredBy attemptID: String? = nil) -> [TimelineGoalDot]? {
        let focus: [TimelineSkillRecord] = card.skills.compactMap { skills[$0] }.filter(\.isActive)
        guard !focus.isEmpty else { return nil }
        let counted: [String: [CountedMark]] = countedMarks
        func remaining(_ skill: TimelineSkillRecord) -> Int {
            let list: [Bool] = (counted[skill.id] ?? []).map(\.correct)
            // 定着した点と、答案の無い「できると推定」の点は、もう区切りを越えている。
            let passed: Bool = skill.status == "mastered" || (skill.status == "assumed" && list.isEmpty)
            return passed ? 0 : TimelineRules.remainingToClear(list)
        }
        func latest(_ candidates: [TimelineSkillRecord]) -> TimelineSkillRecord? {
            candidates
                .compactMap { skill in (counted[skill.id]?.last?.at).map { (skill: skill, at: $0) } }
                .max { $0.at < $1.at }?.skill
        }
        // その答案で ○× が付いたスキル。2 つ以上ある時は、その答案で区切りに届いたスキルを先にする(区切りの結果の画面は
        // 届いたスキルの名前と数字を出すので、点もそのスキルのものにする。別のスキルの点だと、玉がほとんど空のままになる)。
        func reachedGoal(_ skill: TimelineSkillRecord, by id: String) -> Bool {
            guard let marks: [CountedMark] = counted[skill.id], marks.last?.attemptID == id else { return false }
            let list: [Bool] = marks.map(\.correct)
            return TimelineRules.isCleared(list) && !TimelineRules.isCleared(Array(list.dropLast()))
        }
        let marked: TimelineSkillRecord? = attemptID.flatMap { id in
            focus.first { reachedGoal($0, by: id) } ?? focus.first { counted[$0.id]?.last?.attemptID == id }
        }
        let ahead: [TimelineSkillRecord] = focus.filter { remaining($0) > 0 }
        guard let chosen: TimelineSkillRecord = marked ?? latest(ahead) ?? ahead.max(by: { remaining($0) < remaining($1) }) ?? focus.first else { return nil }
        let left: Int = remaining(chosen)
        // 点は、選んだスキルの直近 5 問の ○× を古い順に左から出す(2026-12-09)。「あと何問」で埋め直すと、
        // × が 1 つ付いただけで点が減って、区切りが戻ったように見える。判定(remainingToClear・isCleared)は変えない。
        let recent: [Bool] = Array((counted[chosen.id] ?? []).map(\.correct).suffix(TimelineRules.clearWindow))
        // 定着した点と、答案の無い「できると推定」は、直近の ○× が無い。空の 5 つにはせず、全部 ○ に見せる。
        if recent.isEmpty, left == 0 {
            return Array(repeating: TimelineGoalDot.correct, count: TimelineRules.clearWindow)
        }
        let solved: [TimelineGoalDot] = recent.map { $0 ? TimelineGoalDot.correct : TimelineGoalDot.wrong }
        return solved + Array(repeating: TimelineGoalDot.empty, count: TimelineRules.clearWindow - solved.count)
    }
}

// MARK: - 区切りの直後の次の 1 枚(2026-12-02)

/// 区切り(スキルが「先へ進んでよい」になった)の直後に出す 1 枚。
nonisolated struct TimelineStepUp: Equatable, Sendable {
    /// 次に出すカード。
    let cardID: String
    /// そのカードで新しく使うスキル(通ったスキルの先にある、まだ通っていないスキル)。
    let skillID: String
    /// 手元から外すカード(通ったスキルだけを使う、同じ形の繰り返し)。
    let discardIDs: [String]
}

extension TimelineRules {
    /// 区切りの直後の 1 枚を、手元のカードから選ぶ(AI は呼ばない)。通ったばかりのスキルを使い、まだ通っていないスキルが
    /// 新しく要る問題にする。順に:
    ///   1. 通ったスキルを前提にするスキル(知識グラフの線の先)を使うカード
    ///   2. 通ったスキルと、まだ通っていない別のスキルを一緒に使う、今のカードより段が上のカード
    /// どちらも手元に無ければ nil(今まで通りの順で出す)。
    /// - Parameters:
    ///   - cleared: この答案で通ったスキル。
    ///   - queue: 手元の未使用のカード(出す順)。
    ///   - requires: スキル → その前提のスキル。
    ///   - passed: もう通っているスキル(先へ進んでよい・できると推定・定着。`cleared` を含む)。
    static func stepUp(
        cleared: [String], after card: TimelineCardRecord, queue: [TimelineCardRecord], requires: [String: Set<String>], passed: Set<String>
    ) -> TimelineStepUp? {
        guard !cleared.isEmpty else { return nil }
        let done: Set<String> = Set(cleared)
        let rest: [TimelineCardRecord] = queue.filter { $0.id != card.id }
        func ahead(_ candidate: TimelineCardRecord) -> String? {
            candidate.skills.first { skill in !passed.contains(skill) && !(requires[skill] ?? []).isDisjoint(with: done) }
        }
        func together(_ candidate: TimelineCardRecord) -> String? {
            guard candidate.level > card.level, !done.isDisjoint(with: candidate.skills) else { return nil }
            return candidate.skills.first { !passed.contains($0) }
        }
        var chosen: (card: TimelineCardRecord, skill: String)?
        for pick in [ahead, together] where chosen == nil {
            for candidate in rest {
                if let skill: String = pick(candidate) {
                    chosen = (card: candidate, skill: skill)
                    break
                }
            }
        }
        guard let chosen else { return nil }
        // 通ったスキルだけを使うカードは、もう粘らせない(ゴールと不意打ちのカードは残す)。
        let discard: [String] = rest
            .filter { $0.id != chosen.card.id && !$0.skills.isEmpty && done.isSuperset(of: $0.skills) && !isProtected($0) }
            .map(\.id)
        return TimelineStepUp(cardID: chosen.card.id, skillID: chosen.skill, discardIDs: discard)
    }
}

/// 区切りが近いスキルと、その次に要るスキル(5枚を頼む時の材料 `step_ahead`)。
nonisolated struct TimelineStepAhead: Equatable, Sendable {
    /// 最短であと 1〜2 問で「先へ進んでよい」になるスキル。
    let skillID: String
    /// そのスキルが通った後に、新しく要るスキル(まだ通っていないもの)。
    let nextSkillIDs: [String]
}

extension TimelineRules {
    /// 区切りの直後の次の 1 枚を出すか。既定で出す(`-timeline-step-up NO` で、出さない今までの出し方に戻せる)。
    static var isStepUpEnabled: Bool {
        UserDefaults.standard.object(forKey: "timeline-step-up") == nil ? true : UserDefaults.standard.bool(forKey: "timeline-step-up")
    }
    /// 「区切りが近い」とみなす、最短の残りの問題数。
    static let stepAheadWithin: Int = 2
}

extension TimelineMachine {
    /// 区切りが近いスキル(最短であと `TimelineRules.stepAheadWithin` 問以内)と、その次に要るスキル。区切りの直後に出す 1 枚を、
    /// 5枚の中に先に用意してもらうために、5枚を頼む時の材料に入れる(AI を呼ぶ回数は増やさない)。
    /// 次に要るスキルは、順に:
    ///   1. 知識グラフでそのスキルを前提にしているスキル(線の先)
    ///   2. 線の先のスキルが、ほかに前提にしているスキル(同じ先へ向かう、まだ通っていない隣のスキル)
    /// 小単元のゴールの点(`goal.`)は入れない(ゴールは `goal_ready` で、前提が全部通ってから出す)。
    /// 近い順に 2 つまで。次に要るスキルが無いスキルは出さない。
    func stepAhead(inScope: (String) -> Bool = { _ in true }) -> [TimelineStepAhead] {
        let counted: [String: [CountedMark]] = countedMarks
        let active: Set<String> = Set(activeSkills.map(\.id))
        let settled: [String] = skills.values.filter { $0.status == "mastered" || $0.status == "assumed" }.map(\.id)
        let passed: Set<String> = clearedSkills.union(settled)
        let links: [TimelineSkillEdgeRecord] = edges.values.filter {
            $0.relation == "prerequisite" && $0.skillId != $0.requiresSkillId && active.contains($0.skillId) && active.contains($0.requiresSkillId)
        }
        func isNew(_ id: String) -> Bool { !passed.contains(id) && !id.hasPrefix("goal.") && inScope(id) }
        var rows: [(left: Int, row: TimelineStepAhead)] = []
        for id in active.sorted() where !passed.contains(id) && !id.hasPrefix("goal.") && inScope(id) {
            let marks: [Bool] = (counted[id] ?? []).map(\.correct)
            guard !marks.isEmpty else { continue }
            let left: Int = TimelineRules.remainingToClear(marks)
            guard left > 0, left <= TimelineRules.stepAheadWithin else { continue }
            let dependents: [String] = links.filter { $0.requiresSkillId == id }.map(\.skillId).sorted()
            let together: [String] = dependents.flatMap { dependent in links.filter { $0.skillId == dependent }.map(\.requiresSkillId).sorted() }
            var next: [String] = []
            for candidate in dependents + together where candidate != id && isNew(candidate) && !next.contains(candidate) { next.append(candidate) }
            guard !next.isEmpty else { continue }
            rows.append((left: left, row: TimelineStepAhead(skillID: id, nextSkillIDs: Array(next.prefix(3)))))
        }
        return rows.sorted { ($0.left, $0.row.skillID) < ($1.left, $1.row.skillID) }.prefix(2).map(\.row)
    }
}

// MARK: - 区切りの画面(2026-12-03)

/// 区切りに届いた直後に出す、結果の画面(`TimelineGoalResultScreen`)の材料。数字は全部、答案の記録から出す。
nonisolated struct TimelineGoalReached: Equatable, Sendable, Identifiable {
    /// 何に届いたか。先へ進んでよい(玉は半分まで)か、定着(半分から満ちる)か。
    enum Kind: Equatable, Sendable {
        case cleared
        case settled
    }

    var kind: Kind = .cleared
    /// 区切りに届いたスキル。
    let skillID: String
    let skillName: String
    /// 上の帯に出ていた点(区切りの判定に使った答案。○ か ×)。
    let dots: [TimelineGoalDot]
    /// そのスキルで解いた問題の数(正答率に数える答案)。
    let solvedCount: Int
    /// その問題にかかった時間の合計(秒)。
    let seconds: Double
    /// その問題を解いた日の数。
    let dayCount: Int
    /// 区切りに届いた後の、前提の線でつながるスキル全体(段の順)。単元の進みの棒に使う。
    let unit: [TimelineSkillDrop]
    /// 結果の画面の最初に出す知識グラフ。今の答案の「前」の状態で、区切りに届いたスキルの粒だけに輪を付ける
    /// (この粒へ寄って、玉にする)。
    let graph: TimelineSkillDropGraph

    /// ページの途中で区切りに届いたときも、その問題の式と単元を使う。
    var cardID: String? = nil

    var id: String { skillID + (kind == .settled ? ":settled" : "") }
    /// 通ったスキルの数(定着・確かめ待ち)。
    var passedCount: Int { unit.filter { $0.state == .settled || $0.state == .waiting }.count }
}

extension TimelineMachine {
    /// その答案でカードのスキルが区切りに届いていれば、結果の画面の材料。届いていなければ nil。
    func goalReached(by attemptID: String, card: TimelineCardRecord) -> TimelineGoalReached? {
        if let settled = settledReached(by: attemptID, card: card) { return settled }
        let counted = countedMarks
        guard let skillID = skillsCleared(by: attemptID, counted: counted).first(where: { card.skills.contains($0) }),
              let skill = skills[skillID], skill.isActive, let marks = counted[skillID],
              let index = marks.firstIndex(where: { $0.attemptID == attemptID }),
              let wide = skillDropGraph(for: card, wide: true) else { return nil }
        // 点とズーム前の液量は区切りに届いた問題の時点。数字にはページの残りの問題も含める。
        let dots: [TimelineGoalDot] = marks[...index].suffix(TimelineRules.clearWindow).map { $0.correct ? .correct : .wrong }
        let seconds: Double = marks.reduce(0) { $0 + (attempts[$1.attemptID]?.seconds ?? 0) }
        let before = marks[..<index].map(\.correct)
        let stateBefore: TimelineSkillDropState = before.isEmpty ? TimelineSkillDropState.closed : TimelineSkillDropState.open(TimelineSkillDropGraph.fill(before))
        let dropsBefore: [TimelineSkillDrop] = wide.drops.map { drop in
            TimelineSkillDrop(id: drop.id, name: drop.name, state: drop.id == skillID ? stateBefore : drop.state,
                              isFocus: drop.id == skillID, layer: drop.layer, row: drop.row, mathLabel: drop.mathLabel)
        }
        return TimelineGoalReached(
            skillID: skillID, skillName: skill.name, dots: dots, solvedCount: marks.count, seconds: seconds,
            dayCount: Set(marks.map(\.day)).count, unit: wide.drops.sorted { ($0.layer, $0.row) < ($1.layer, $1.row) },
            graph: TimelineSkillDropGraph(drops: dropsBefore, links: wide.links, caption: nil), cardID: card.id
        )
    }
}

extension TimelineMachine {
    /// その答案(不意打ち)でスキルが定着したか。定着していれば、結果の画面の材料(玉は半分から満ちる。落ちる点は今の答案の 1 つ)。
    func settledReached(by attemptID: String, card: TimelineCardRecord) -> TimelineGoalReached? {
        guard let skillID: String = surpriseSkill(of: card), let skill: TimelineSkillRecord = skills[skillID], skill.status == "mastered",
              settledAttemptID(skillID) == attemptID,
              let wide: TimelineSkillDropGraph = skillDropGraph(for: card, wide: true) else { return nil }
        let marks: [CountedMark] = countedMarks[skillID] ?? []
        let seconds: Double = marks.reduce(0) { $0 + (attempts[$1.attemptID]?.seconds ?? 0) }
        // 今の答案の前は確かめ待ち(半分)。
        let dropsBefore: [TimelineSkillDrop] = wide.drops.map { drop in
            TimelineSkillDrop(id: drop.id, name: drop.name, state: drop.id == skillID ? .waiting : drop.state,
                              isFocus: drop.id == skillID, layer: drop.layer, row: drop.row, reviews: drop.reviews,
                              mathLabel: drop.mathLabel)
        }
        return TimelineGoalReached(
            kind: .settled, skillID: skillID, skillName: skill.name, dots: [.correct], solvedCount: marks.count, seconds: seconds,
            dayCount: Set(marks.map(\.day)).count, unit: wide.drops.sorted { ($0.layer, $0.row) < ($1.layer, $1.row) },
            graph: TimelineSkillDropGraph(drops: dropsBefore, links: wide.links, caption: nil), cardID: card.id
        )
    }

    /// そのスキルを定着にした答案(定着の記録の答案)。前の版の決まりで定着した点は nil。
    func settledAttemptID(_ skillID: String) -> String? {
        changes.values
            .filter { $0.kind == "mastered" && $0.detail["skill_id"]?.stringValue == skillID }
            .min { $0.createdAt < $1.createdAt }?
            .attemptIds.first
    }

    /// 定着した後の復習(不意打ち)で ○ になった回数(× でも減らさない)。前の版の決まりで定着した点は、その時の回数から数える。
    func reviewsPassed(_ skillID: String) -> Int {
        guard skills[skillID]?.status == "mastered" else { return 0 }
        let settledAt: String? = settledAttemptID(skillID).flatMap { attempts[$0]?.createdAt }
        let base: Int = settledAt == nil ? (legacyMastery(of: skillID)?.reviewCount ?? 0) : 0
        let later: Int = attempts.values.filter { attempt in
            guard let card = cards[attempt.cardId], surpriseSkill(of: card) == skillID, attempt.verdict == "correct" || attempt.verdict == "wrong" else { return false }
            if let settledAt, attempt.createdAt <= settledAt { return false }
            let mark: Bool = attempt.skillMarks?[skillID].map { $0 == "correct" } ?? (attempt.verdict == "correct")
            return Self.surpriseCorrect(markCorrect: mark, attempt: attempt)
        }.count
        return base + later
    }

    /// その答案で「先へ進んでよい」になったスキル(その答案の前は、まだなっていなかったもの)。
    func skillsCleared(by attemptID: String, counted: [String: [CountedMark]]? = nil) -> [String] {
        let page = attempts[attemptID]?.pageId
        return (counted ?? countedMarks).compactMap { id, marks -> String? in
            // iPhone はページをまとめて採点する。同じページの後続の答案があっても、
            // この問題で区切りに届き、ページの最後まで条件を満たしていれば対象にする。
            guard let last = marks.last,
                  last.attemptID == attemptID || (page != nil && attempts[last.attemptID]?.pageId == page),
                  let index = marks.lastIndex(where: { $0.attemptID == attemptID }),
                  TimelineRules.isCleared(marks.suffix(TimelineRules.clearWindow).map(\.correct)) else { return nil }
            let window = marks[...index].suffix(TimelineRules.clearWindow + 1).map(\.correct)
            return TimelineRules.isCleared(window) && !TimelineRules.isCleared(Array(window.dropLast())) ? id : nil
        }.sorted()
    }

    /// 区切りの直後の 1 枚(その答案でスキルが通っていなければ nil)。
    func stepUp(after card: TimelineCardRecord, attemptID: String) -> TimelineStepUp? {
        let cleared: [String] = skillsCleared(by: attemptID)
        guard !cleared.isEmpty else { return nil }
        var requires: [String: Set<String>] = [:]
        for edge in edges.values where edge.relation == "prerequisite" { requires[edge.skillId, default: []].insert(edge.requiresSkillId) }
        let settled: [String] = skills.values.filter { $0.status == "mastered" || $0.status == "assumed" }.map(\.id)
        let passed: Set<String> = clearedSkills.union(settled).union(cleared)
        return TimelineRules.stepUp(cleared: cleared, after: card, queue: queue, requires: requires, passed: passed)
    }

    #if DEBUG
    /// 画面の確かめ用: きのう解いた答案の ○×(古い順)をスキルに付ける(区切りの直前の状態を作る)。答案は `cardID` のカードに付ける。
    mutating func seedMarks(skillID: String, marks: [Bool], cardID: String) {
        let yesterday: Date = Date().addingTimeInterval(-86_400)
        for (index, correct) in marks.enumerated() {
            let at: String = LedgerClock.iso(yesterday.addingTimeInterval(Double(index)))
            let verdict: String = correct ? "correct" : "wrong"
            put("timeline.attempt_recorded", TimelineAttemptRecord(
                id: newID(), cardId: cardID, capturePath: nil, verdict: verdict, checkpointResults: .emptyArray, errors: .emptyArray,
                learnerAnswer: "", cause: "unknown", seconds: 30, firstTry: index == 0, assisted: false, skipReason: nil, keySuspect: false,
                countsForAccuracy: true, feedback: "", createdAt: at, gradedAt: at, grade: verdict, skillMarks: [skillID: verdict]
            ))
        }
    }
    #endif
}
