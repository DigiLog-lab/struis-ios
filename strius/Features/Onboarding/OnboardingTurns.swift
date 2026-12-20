import Foundation
import OSLog

nonisolated private let onboardingTurnLog = Logger(subsystem: "com.digiloglab.strius", category: "onboarding-turns")

/// お試しの見本(#40)。中1〜高3 の数学を 3 問ずつ、問題文・正答・採点の観点をアプリに埋め込む。
nonisolated struct TrialProblem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var grade: String
    var unit: String
    var prompt: String
    var math: String
    var answer: String
    var rubric: [String]
    /// 計画の「確認の1問」の見出し(「線形代数・内積とノルム」)。お試しの見本には無い。
    var customLabel: String? = nil

    /// 「中3 数学・二次方程式」。
    var label: String { customLabel ?? "\(grade) 数学・\(unit)" }

    private struct File: Decodable { var problems: [TrialProblem] }

    static let all: [TrialProblem] = {
        guard let url = BundledAssets.main.root?.appendingPathComponent("onboarding_trial_problems.json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.problems
    }()

    static func problems(grade: String, in all: [TrialProblem] = TrialProblem.all) -> [TrialProblem] {
        all.filter { $0.grade == grade }
    }

    /// 大学生・それ以外が選んだ分野の見本。一覧に無い分野(書いた分野)は空(その場で作る)。
    static func problems(field: String, in all: [TrialProblem] = TrialProblem.all) -> [TrialProblem] {
        if field == OnboardingCatalog.highSchoolTrialField {
            return all.filter { (problem: TrialProblem) -> Bool in OnboardingCatalog.highSchoolTrialGrades.contains(problem.grade) }
        }
        guard OnboardingCatalog.universityTrialFields.contains(field) else { return [] }
        return all.filter { (problem: TrialProblem) -> Bool in problem.grade == OnboardingCatalog.universityProblemGrade && problem.unit == field }
    }

    /// 同じ学年の次の見本(「別の問題にする」)。解いた問題の次から順に回す。
    static func next(after current: TrialProblem?, grade: String, solved: Set<String>, in all: [TrialProblem] = TrialProblem.all) -> TrialProblem? {
        next(after: current, pool: problems(grade: grade, in: all), solved: solved)
    }

    /// `pool` の次の問題。解いた問題の次から順に回す。
    static func next(after current: TrialProblem?, pool: [TrialProblem], solved: Set<String>) -> TrialProblem? {
        guard !pool.isEmpty else { return nil }
        let start = current.flatMap { current in pool.firstIndex { $0.id == current.id } }.map { $0 + 1 } ?? 0
        let ordered = (0..<pool.count).map { pool[(start + $0) % pool.count] }
        return ordered.first { !solved.contains($0.id) && $0.id != current?.id } ?? ordered.first { $0.id != current?.id } ?? pool.first
    }
}

/// お試しの1問の採点の結果。
nonisolated struct TrialVerdict: Codable, Hashable, Sendable {
    var readable: Bool
    /// correct | partial | wrong
    var grade: String
    var learnerAnswer: String
    var comment: String
    var solution: String

    var isCorrect: Bool { grade == "correct" }

    enum CodingKeys: String, CodingKey {
        case readable, grade, comment, solution
        case learnerAnswer = "learner_answer"
    }
}

/// 解いたお試しの1問(端末に残す。計画づくりに渡す)。
nonisolated struct TrialRecord: Codable, Hashable, Sendable {
    var problemID: String
    var label: String
    var correct: Bool
    var learnerAnswer: String
    var comment: String
}

/// 計画づくりの結果(計画の画面に出し、「はじめる」で単元にする)。
nonisolated struct OnboardingPlanDraft: Codable, Hashable, Sendable {
    nonisolated struct Subunit: Codable, Hashable, Sendable {
        var title: String
        var outcome: String
        var n: Int
        var scoringUnit: String
        var note: String
        /// 小単元の名前の横に出すページや授業の回(「p.66〜69」「第4回」。#132。前の版の下書きには無い)。
        var ref: String?
        /// 「確認の1問だけ」にした時に出す、この小単元が分かっているかを確かめる1問(前の版の下書きには無い)。
        var check: FirstProblem?

        enum CodingKeys: String, CodingKey {
            case title, outcome, n, note, ref, check
            case scoringUnit = "scoring_unit"
        }
    }

    nonisolated struct FirstProblem: Codable, Hashable, Sendable {
        var prompt: String
        var math: String
        var answerKey: String

        var isUsable: Bool {
            !(prompt + math).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !answerKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        enum CodingKeys: String, CodingKey {
            case prompt, math
            case answerKey = "answer_key"
        }
    }

    var unitTitle: String
    var outcome: String
    var heading: String
    var lead: String
    var subunits: [Subunit]
    var firstProblem: FirstProblem?
    var unitPlans: [OnboardingPlanDraft]?

    enum CodingKeys: String, CodingKey {
        case outcome, heading, lead, subunits, unitPlans
        case unitTitle = "unit_title"
        case firstProblem = "first_problem"
    }

    func unitTitle(forSubunit index: Int) -> String {
        guard let plans = unitPlans, plans.count == 2 else { return unitTitle }
        return plans[index < plans[0].subunits.count ? 0 : 1].unitTitle
    }

    /// 2件の下書きでは、表示・確認用の通し番号と保存先が一致することも確かめる。
    func matchesSelection(_ units: [String]) -> Bool {
        guard let plans = unitPlans else { return units.count < 2 }
        guard units.count == 2, units[0] != units[1], plans.map(\.unitTitle) == units,
              plans.flatMap(\.subunits) == subunits else { return false }
        return plans.allSatisfy { plan in
            plan.unitPlans == nil && (1...6).contains(plan.subunits.count)
                && plan.firstProblem?.isUsable == true
                && plan.subunits.allSatisfy { $0.check?.isUsable == true }
        }
    }

    /// 見出しが無い時の既定(「二次方程式を6つに分けて進めます」)。
    var displayHeading: String {
        let trimmed = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "\(unitTitle)を\(subunits.count)つに分けて進めます" : trimmed
    }

    /// お試しの結果をどう反映したかが、どこにも書かれていない(モデルが書き落とした)。
    var mentionsTrial: Bool {
        lead.contains("お試し") || subunits.contains { $0.note.contains("お試し") }
    }
}

/// 撮った範囲表・教科書・シラバス・スライドから読み取った範囲(#132)。書いていない値は空。
nonisolated struct MaterialReading: Codable, Hashable, Sendable {
    nonisolated struct Lecture: Codable, Hashable, Sendable {
        var number: Int
        var title: String
    }

    var readable: Bool
    /// range_sheet | textbook | syllabus | slides | quiz | other
    var kind: String
    var subject: String
    var unit: String
    var course: String
    var pages: String
    var workbookPages: String
    /// 「2026-11-27」。
    var testDate: String
    var lectures: [Lecture]
    /// スライド・小テストにある回のうち一番大きいもの(シラバスだけなら 0)。
    var latestLecture: Int
    var words: [String]

    enum CodingKeys: String, CodingKey {
        case readable, kind, subject, unit, course, pages, lectures, words
        case workbookPages = "workbook_pages"
        case testDate = "test_date"
        case latestLecture = "latest_lecture"
    }

    /// 大学の授業として読めたか(授業名か回の一覧がある)。
    var isCourse: Bool { !course.isEmpty || !lectures.isEmpty }
}

/// 単元を作った後に撮り足した資料の割り当て(#132)。ページや回を今の小単元に付け、大学の授業なら進んだ回の小単元を足す。
nonisolated struct MaterialAttachment: Codable, Hashable, Sendable {
    nonisolated struct Assignment: Codable, Hashable, Sendable {
        var subunitID: String
        var ref: String

        enum CodingKeys: String, CodingKey {
            case ref
            case subunitID = "subunit_id"
        }
    }

    nonisolated struct NewSubunit: Codable, Hashable, Sendable {
        var title: String
        var outcome: String
        var n: Int
        var scoringUnit: String
        var ref: String

        enum CodingKeys: String, CodingKey {
            case title, outcome, n, ref
            case scoringUnit = "scoring_unit"
        }
    }

    var readable: Bool
    var assignments: [Assignment]
    var newSubunits: [NewSubunit]

    enum CodingKeys: String, CodingKey {
        case readable, assignments
        case newSubunits = "new_subunits"
    }
}

/// オンボーディングのモデルのターン(お試しの採点・最初の計画)。同梱のプロンプトとスキーマで、1 回の構造化ターンにする。
/// 採点はタイムラインの採点と同じ役(Sonnet 5.5)、計画は上位モデル(`timeline_graph` の役、Opus 5.5)。
nonisolated enum OnboardingTurns {
    static let gradingTimeLimit: Duration = .seconds(90)
    static let planTimeLimit: Duration = .seconds(240)

    nonisolated enum Failure: Error, LocalizedError {
        case failed(String)
        case malformed

        var errorDescription: String? {
            switch self {
            case .failed(let message): message
            case .malformed: "AI の返事を読み取れませんでした。もう一度試してください。"
            }
        }
    }

    static func turnText(materials: LedgerJSON) -> String {
        "# 今回の材料\n\n" + TurnComposer.dump(materials)
    }

    private static func thread(assets: AssetCache, planID: String, instructions: String, role: String) async throws -> TurnPlan.ThreadSpec {
        let model = await assets.model(role)
        return TurnPlan.ThreadSpec(
            codexThreadID: nil, mode: .start, cwd: TurnPlan.guestWorkspace(id: planID), model: model.model, effort: model.effort,
            ephemeral: true, baseInstructions: try await assets.ref(instructions), developerInstructions: nil,
            developerText: "Answer only with one JSON object matching the supplied output schema.",
            injectDeveloperOnResume: false, config: TurnComposer.structuredConfig(effort: model.effort), lastTurnID: nil,
            provider: model.provider
        )
    }

    /// お試しの採点。`imagePath` は `StruisPaths.captures` の中の答案(紙の写真か、書く面の手書き)。
    static func gradingPlan(assets: AssetCache, planID: String, problem: TrialProblem, imagePath: String) async throws -> TurnPlan {
        let request: LedgerJSON = .object([
            "task": .string("grade_trial"), "problem_id": .string(problem.id), "grade": .string(problem.grade), "unit": .string(problem.unit),
            "problem": .string(problem.prompt), "math": .string(problem.math), "answer": .string(problem.answer),
            "rubric": .array(problem.rubric.map(LedgerJSON.string)),
        ])
        let ext = (imagePath as NSString).pathExtension.isEmpty ? "jpg" : (imagePath as NSString).pathExtension
        let image = TurnPlan.ImageRef(path: "tutor_desk/inbox/trial/\(planID).\(ext)", hostPath: StruisPaths.captures.appendingPathComponent(imagePath).path,
                                      maxDimension: TimelineCaptureImage.requestMaxDimension)
        return TurnPlan(
            id: planID, kind: .onboardingGrading, round: 1,
            thread: try await thread(assets: assets, planID: planID, instructions: "prompt:onboarding_grading_instructions", role: TimelineModels.role),
            turn: TurnPlan.TurnSpec(text: turnText(materials: request), images: [image],
                                    outputSchema: try await assets.json("schema:onboarding_grading"), sandboxPolicy: "dangerFullAccess"),
            workspace: TimelineTurns.workspace, delegation: nil, collect: [], limits: .structured
        )
    }

    /// 最初の計画。`imagePaths` は `StruisPaths.captures` の中の撮ったページ・資料(8 枚まで)。
    /// `setup`: 利用枠に数えない「初回の準備」の種類(オンボーディングは計画づくり、ホームの「単元を作る」は単元づくり)。
    static func planPlan(assets: AssetCache, planID: String, request: LedgerJSON, imagePaths: [String], setup: UsageSetup = .plan) async throws -> TurnPlan {
        let images = imagePaths.prefix(8).enumerated().map { index, path in
            let ext = (path as NSString).pathExtension.isEmpty ? "jpg" : (path as NSString).pathExtension
            return TurnPlan.ImageRef(path: "tutor_desk/inbox/materials/page-\(index + 1).\(ext)", hostPath: StruisPaths.captures.appendingPathComponent(path).path,
                                     maxDimension: 2048)
        }
        var plan: TurnPlan = TurnPlan(
            id: planID, kind: .onboardingPlan, round: 1,
            thread: try await thread(assets: assets, planID: planID, instructions: "prompt:onboarding_plan_instructions", role: TimelineModels.graphRole),
            turn: TurnPlan.TurnSpec(text: turnText(materials: request), images: Array(images),
                                    outputSchema: try await assets.json("schema:onboarding_plan"), sandboxPolicy: "dangerFullAccess"),
            workspace: TimelineTurns.workspace, delegation: nil, collect: [], limits: .structured
        )
        if request["units"]?.arrayValue?.count == 2, let schema = plan.turn?.outputSchema {
            plan.thread.developerText = """
            Return one JSON object with first and second. Apply the plan instructions independently
            to units[0] and units[1] in that order. Use each exact unit name as unit_title.
            Each plan must have its own subunits, checks and first problem. Write in Japanese.
            """
            plan.turn?.outputSchema = .object([
                "type": .string("object"), "additionalProperties": .bool(false),
                "properties": .object(["first": schema, "second": schema]),
                "required": .array([.string("first"), .string("second")])
            ])
        }
        plan.setup = setup
        return plan
    }

    /// 範囲の読み取り(#132)。`imagePaths` は `StruisPaths.captures` の中の撮った写真(8 枚まで)。採点と同じ役(Sonnet 5.5)の 1 回の構造化ターン。
    /// 利用枠では計画づくりと同じ新しい作業として数える(`UsageRequest.of`)。
    static func readingPlan(assets: AssetCache, planID: String, request: LedgerJSON, imagePaths: [String]) async throws -> TurnPlan {
        let images = imagePaths.prefix(8).enumerated().map { index, path in
            let ext = (path as NSString).pathExtension.isEmpty ? "jpg" : (path as NSString).pathExtension
            return TurnPlan.ImageRef(path: "tutor_desk/inbox/materials/read-\(index + 1).\(ext)", hostPath: StruisPaths.captures.appendingPathComponent(path).path,
                                     maxDimension: 2048)
        }
        return TurnPlan(
            // 種類は計画づくりと同じ「新しい作業」(採点の続きとして利用枠の猶予を使わない)。モデルは採点と同じ役。
            id: planID, kind: .onboardingPlan, round: 1,
            thread: try await thread(assets: assets, planID: planID, instructions: "prompt:material_read_instructions", role: TimelineModels.role),
            turn: TurnPlan.TurnSpec(text: turnText(materials: request), images: Array(images),
                                    outputSchema: try await assets.json("schema:material_read"), sandboxPolicy: "dangerFullAccess"),
            workspace: TimelineTurns.workspace, delegation: nil, collect: [], limits: .structured
        )
    }

    /// 大学生・それ以外のお試しの3問をつくる(撮った授業の読み取りか、書いた分野の名前から)。画像は送らない。
    /// 読み取りと同じ役のモデルで、新しい作業として数える(プランが無くてもお試しの残りがあれば通る)。
    static func trialMakingPlan(assets: AssetCache, planID: String, request: LedgerJSON) async throws -> TurnPlan {
        TurnPlan(
            id: planID, kind: .onboardingPlan, round: 1,
            thread: try await thread(assets: assets, planID: planID, instructions: "prompt:onboarding_trial_make_instructions", role: TimelineModels.role),
            turn: TurnPlan.TurnSpec(text: turnText(materials: request), images: [],
                                    outputSchema: try await assets.json("schema:onboarding_trial_make"), sandboxPolicy: "dangerFullAccess"),
            workspace: TimelineTurns.workspace, delegation: nil, collect: [], limits: .structured
        )
    }

    /// つくった3問を読む。作れなかった時は空、使える問題が3問に満たない時は nil(読めなかった扱いで、つくり直してもらう)。
    /// 3問に満たないと、解いた問題をもう一度出してお試しの数を使わせてしまう。`grade` は問題の学年の欄(「大学生・それ以外」)。
    static func parseTrialProblems(_ text: String, grade: String, idPrefix: String = UUID().uuidString.prefix(8).lowercased()) -> [TrialProblem]? {
        struct Made: Decodable {
            struct Problem: Decodable {
                var label: String
                var unit: String
                var prompt: String
                var math: String
                var answer: String
                var rubric: [String]
            }
            var makeable: Bool
            var problems: [Problem]
        }
        guard let data: Data = JSONExtraction.object(in: text), let made: Made = try? JSONDecoder().decode(Made.self, from: data) else { return nil }
        guard made.makeable else { return [] }
        let trimmed: (String) -> String = { (text: String) -> String in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let usable: [Made.Problem] = made.problems.filter { (problem: Made.Problem) -> Bool in !trimmed(problem.prompt).isEmpty && !trimmed(problem.answer).isEmpty }
        guard usable.count >= OnboardingRecords.trialLimit else { return nil }
        return usable.prefix(3).enumerated().map { (index: Int, problem: Made.Problem) -> TrialProblem in
            let label: String = trimmed(problem.label)
            return TrialProblem(id: "made-\(idPrefix)-\(index + 1)", grade: grade, unit: trimmed(problem.unit), prompt: trimmed(problem.prompt),
                                math: trimmed(problem.math), answer: trimmed(problem.answer), rubric: problem.rubric.map(trimmed).filter { !$0.isEmpty },
                                customLabel: label.isEmpty ? nil : String(label.prefix(30)))
        }
    }

    /// 撮り足した資料の割り当て(#132)。読み取りと同じ役のモデルで、新しい作業として数える。
    static func attachPlan(assets: AssetCache, planID: String, request: LedgerJSON, imagePaths: [String]) async throws -> TurnPlan {
        let images = imagePaths.prefix(8).enumerated().map { index, path in
            let ext = (path as NSString).pathExtension.isEmpty ? "jpg" : (path as NSString).pathExtension
            return TurnPlan.ImageRef(path: "tutor_desk/inbox/materials/attach-\(index + 1).\(ext)", hostPath: StruisPaths.captures.appendingPathComponent(path).path,
                                     maxDimension: 2048)
        }
        return TurnPlan(
            id: planID, kind: .onboardingPlan, round: 1,
            thread: try await thread(assets: assets, planID: planID, instructions: "prompt:material_attach_instructions", role: TimelineModels.role),
            turn: TurnPlan.TurnSpec(text: turnText(materials: request), images: Array(images),
                                    outputSchema: try await assets.json("schema:material_attach"), sandboxPolicy: "dangerFullAccess"),
            workspace: TimelineTurns.workspace, delegation: nil, collect: [], limits: .structured
        )
    }

    /// 割り当ての返事を読む。知らない小単元への割り当てと、中高の単元に足そうとした小単元は捨てる。
    static func parseAttachment(_ text: String, subunitIDs: Set<String>, isCourse: Bool) -> MaterialAttachment? {
        guard let data = JSONExtraction.object(in: text), var attachment = try? JSONDecoder().decode(MaterialAttachment.self, from: data) else { return nil }
        attachment.assignments = attachment.assignments.compactMap { assignment in
            let ref = assignment.ref.trimmingCharacters(in: .whitespacesAndNewlines)
            guard subunitIDs.contains(assignment.subunitID), !ref.isEmpty else { return nil }
            return MaterialAttachment.Assignment(subunitID: assignment.subunitID, ref: ref)
        }
        attachment.newSubunits = isCourse ? attachment.newSubunits.filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(6).map { subunit in
            var subunit = subunit
            subunit.n = min(10, max(3, subunit.n))
            return subunit
        } : []
        return attachment
    }

    static func parseReading(_ text: String) -> MaterialReading? {
        guard let data = JSONExtraction.object(in: text), var reading = try? JSONDecoder().decode(MaterialReading.self, from: data) else { return nil }
        reading.lectures = reading.lectures.filter { $0.number > 0 }.sorted { $0.number < $1.number }
        return reading
    }

    static func parseVerdict(_ text: String) -> TrialVerdict? {
        guard let data = JSONExtraction.object(in: text) else { return nil }
        return try? JSONDecoder().decode(TrialVerdict.self, from: data)
    }

    static func parsePlan(_ text: String, units: [String] = []) -> OnboardingPlanDraft? {
        guard let data = JSONExtraction.object(in: text) else { return nil }
        if units.isEmpty {
            guard let draft = try? JSONDecoder().decode(OnboardingPlanDraft.self, from: data) else { return nil }
            return validated(draft)
        }
        guard units.count == 2, units[0] != units[1],
              let pair = try? JSONDecoder().decode([String: OnboardingPlanDraft].self, from: data),
              pair.count == 2, let first = pair["first"].flatMap(validated), let second = pair["second"].flatMap(validated),
              [first.unitTitle, second.unitTitle] == units else { return nil }
        var combined = first
        combined.unitPlans = [first, second]
        combined.unitTitle = units.joined(separator: "・")
        combined.heading = combined.unitTitle
        combined.lead = [first.lead, second.lead].filter { !$0.isEmpty }.joined(separator: "\n")
        combined.subunits += second.subunits
        return combined.matchesSelection(units) ? combined : nil
    }

    private static func validated(_ plan: OnboardingPlanDraft) -> OnboardingPlanDraft? {
        var draft = plan
        draft.unitPlans = nil
        draft.subunits = draft.subunits.filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(6).map { subunit in
            var subunit = subunit
            subunit.n = min(10, max(3, subunit.n))
            subunit.ref = subunit.ref.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20)) }.flatMap { $0.isEmpty ? nil : $0 }
            return subunit
        }
        guard !draft.unitTitle.isEmpty, !draft.subunits.isEmpty else { return nil }
        if let first = draft.firstProblem, first.prompt.trimmingCharacters(in: .whitespaces).isEmpty, first.math.isEmpty { draft.firstProblem = nil }
        for index in draft.subunits.indices {
            if let check = draft.subunits[index].check, check.prompt.trimmingCharacters(in: .whitespaces).isEmpty, check.math.isEmpty { draft.subunits[index].check = nil }
        }
        return draft
    }

    /// 1 回の構造化ターンを、ほかのターンと同じ枠を取って走らせる。時間の上限を超えたら止めて失敗にする。
    static func run(_ plan: TurnPlan, turns: TurnCoordinator, runner: any TurnRunning, limit: Duration) async throws -> String {
        let acquired = await turns.acquire(kind: plan.kind, turnID: plan.id)
        defer {
            WorkspaceStager.cleanup(plan: plan)
            Task { await turns.release(turnID: plan.id, kind: plan.kind, acquired: acquired) }
        }
        guard acquired else { throw Failure.failed("AI を始められませんでした。もう一度試してください。") }
        let outcome: TurnOutcome = try await withThrowingTaskGroup(of: TurnOutcome?.self) { group in
            group.addTask { try await runner.run(plan) { _ in } }
            group.addTask {
                try await Task.sleep(for: limit)
                await runner.interrupt(planID: plan.id)
                return nil
            }
            defer { group.cancelAll() }
            while let next = try await group.next() {
                if let next { return next }
                throw Failure.failed("AI の返事が止まりました。もう一度試してください。")
            }
            throw Failure.malformed
        }
        guard outcome.status == .completed else {
            onboardingTurnLog.error("onboarding turn \(plan.kind.rawValue, privacy: .public) ended \(String(describing: outcome.status), privacy: .public): \(outcome.errorDetail ?? outcome.error ?? "", privacy: .public)")
            throw Failure.failed(outcome.error ?? "AI が返事を作れませんでした。もう一度試してください。")
        }
        return outcome.finalText
    }
}

/// 返事の本文から JSON のオブジェクトを取り出す(前後に文字やコードの囲みがあっても読む)。
nonisolated enum JSONExtraction {
    static func object(in text: String) -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) is [String: Any] { return data }
        guard let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start < end else { return nil }
        let slice = String(trimmed[start...end])
        guard let data = slice.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { return nil }
        return data
    }
}
