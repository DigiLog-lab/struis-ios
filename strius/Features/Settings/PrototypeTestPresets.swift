#if DEBUG || STRUIS_INTERNAL
import Foundation
import GRDB
import SwiftUI

/// Ad Hoc プロトタイプ用のセルフ UI テスト初期状態。
/// 本番(App Store)ビルドには `#if DEBUG || STRUIS_INTERNAL` でコード自体を入れない。
nonisolated enum PrototypePreset: String, CaseIterable, Identifiable, Sendable {
    /// 初回(オンボーディング未完了・台帳は空)。
    case onboarding
    /// オンボーディング済み・データ空(単元ゼロのガイド状態)。
    case empty
    /// オンボーディング済み・サンプルデータあり(単元・タイムライン問題・知識グラフ・会話)。
    case seeded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .onboarding: "初回（オンボーディングから）"
        case .empty: "オンボーディング済み・データ空"
        case .seeded: "オンボーディング済み・サンプルあり"
        }
    }

    var detail: String {
        switch self {
        case .onboarding: "台帳とオンボーディング記録を空にして、最初の画面から始めます。"
        case .empty: "オンボーディングを完了扱いにし、単元がまだ無い状態から始めます。"
        case .seeded: "単元3つ・タイムラインの問題・知識グラフ・会話を入れて始めます。"
        }
    }

    var showsOnboarding: Bool { self == .onboarding }
}

/// Ad Hoc プロトタイプ用のモック採点モード(実 AI を待たずに採点・赤ペン・区切り結果を確認する)。
nonisolated enum PrototypeMockGrading: String, CaseIterable, Identifiable, Sendable {
    case off
    case correct
    case wrongRedPen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "実 AI"
        case .correct: "モック ○"
        case .wrongRedPen: "モック ×赤ペン"
        }
    }

    static let defaultsKey = "struis.prototype.mockGrading.v1"

    static var current: PrototypeMockGrading {
        get {
            guard PrototypePresetConfig.isPrototypeRuntime() else { return .off }
            return UserDefaults.standard.string(forKey: defaultsKey).flatMap(PrototypeMockGrading.init(rawValue:)) ?? .off
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }
}

/// ビルド時(Info.plist)とアプリ内の試作プリセット設定。
nonisolated enum PrototypePresetConfig {
    static let infoPresetKey = "StruisPrototypePreset"
    static let infoMockGradingKey = "StruisPrototypeMockGrading"
    static let appliedBuildKey = "struis.prototype.appliedBuildPreset.v1"
    static let appliedBuildMockKey = "struis.prototype.appliedBuildMockGrading.v1"

    /// Ad Hoc プロトタイプの Bundle ID(`.preview`)で動いているか。
    static func isPrototypeRuntime(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> Bool {
        InternalBuild.isPrototype(bundleIdentifier: bundleIdentifier)
    }

    /// ビルド時に `Info.plist` へ埋め込まれた初期プリセット。未指定または不正な値は nil。
    static func configuredPreset(info: [String: Any]? = Bundle.main.infoDictionary) -> PrototypePreset? {
        guard let raw = info?[infoPresetKey] as? String, !raw.isEmpty, raw != "none" else { return nil }
        return PrototypePreset(rawValue: raw)
    }

    /// ビルド時に `Info.plist` へ埋め込まれた初期モック採点モード(`off` の明示も受け取り、前のビルドのモック設定を戻せるようにする)。
    static func configuredMockGrading(info: [String: Any]? = Bundle.main.infoDictionary) -> PrototypeMockGrading? {
        guard let raw = info?[infoMockGradingKey] as? String, !raw.isEmpty else { return nil }
        return PrototypeMockGrading(rawValue: raw)
    }

    /// 同じビルド番号につき初回起動の 1 回だけ適用する初期プリセットを返す。
    static func pendingInitialPreset(
        info: [String: Any]? = Bundle.main.infoDictionary,
        defaults: UserDefaults = .standard,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> PrototypePreset? {
        guard isPrototypeRuntime(bundleIdentifier: bundleIdentifier),
              let preset = configuredPreset(info: info) else { return nil }
        let stamp = buildStamp(info: info, value: preset.rawValue)
        guard defaults.string(forKey: appliedBuildKey) != stamp else { return nil }
        return preset
    }

    static func markInitialPresetApplied(
        preset: PrototypePreset,
        info: [String: Any]? = Bundle.main.infoDictionary,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(buildStamp(info: info, value: preset.rawValue), forKey: appliedBuildKey)
    }

    /// 同じビルド番号につき初回起動の 1 回だけ適用する初期モック採点モードを返す(`preset=none` でも独立して効く)。
    static func pendingInitialMockGrading(
        info: [String: Any]? = Bundle.main.infoDictionary,
        defaults: UserDefaults = .standard,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> PrototypeMockGrading? {
        guard isPrototypeRuntime(bundleIdentifier: bundleIdentifier),
              let mock = configuredMockGrading(info: info) else { return nil }
        let stamp = buildStamp(info: info, value: mock.rawValue)
        guard defaults.string(forKey: appliedBuildMockKey) != stamp else { return nil }
        return mock
    }

    static func markInitialMockGradingApplied(
        mock: PrototypeMockGrading,
        info: [String: Any]? = Bundle.main.infoDictionary,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(buildStamp(info: info, value: mock.rawValue), forKey: appliedBuildMockKey)
        defaults.set(mock.rawValue, forKey: PrototypeMockGrading.defaultsKey)
    }

    private static func buildStamp(info: [String: Any]?, value: String) -> String {
        let version = info?["CFBundleVersion"] as? String ?? "0"
        return "\(version):\(value)"
    }
}

/// Ad Hoc プロトタイプの「サンプルあり」で台帳へ投入する固定データ。
nonisolated enum PrototypeFixtureSeeder {
    static let chatThreadID = "20000000-0000-0000-0000-000000000099"

    /// iCloud へ一切触れずにローカルの台帳だけを安全に空にする(`eraseLearningRecords` は消去ジャーナルを要するためローカルで開閉する)。
    static func eraseLedgerLocally(_ ledger: Ledger) async throws {
        let marker = LearningErasure.Marker.new()
        try await ledger.beginErasure(marker, remote: false)
        try await ledger.eraseLearningRecords()
        try await ledger.finishErasure()
    }

    static func seedSampleData(into ledger: Ledger) async throws {
        try await ledger.commit { db in
            var machine = try WorkbookMachine(loading: db)
            var ids = ["proto-unit-1", "proto-sub-1", "proto-sub-2", "proto-sub-3"]
            machine.newID = { ids.isEmpty ? LedgerID.make() : ids.removeFirst() }
            let quadUnitID = machine.createUnit(
                title: "二次関数",
                outcome: "二次関数の基本問題が自力で解ける",
                source: "consult",
                subunits: [
                    WorkbookMachine.SubunitSpec(title: "頂点の座標が求められる", outcome: "平方完成で頂点を求める", n: 5, scoringUnit: "1問ごとに正誤"),
                    WorkbookMachine.SubunitSpec(title: "グラフの平行移動がわかる", outcome: "移動後の式を書ける", n: 5, scoringUnit: "1問ごとに正誤"),
                    WorkbookMachine.SubunitSpec(title: "最大値・最小値が求められる", outcome: "定義域つきで最大最小を求める", n: 6, scoringUnit: "1問ごとに正誤"),
                ],
                overview: .object(["unit_title": .string("二次関数"), "outcome": .string("二次関数の基本問題が自力で解ける")]),
                firstStage: 3
            )
            let diffUnitID = machine.createUnit(
                title: "微分法",
                outcome: "いろいろな関数を微分できる",
                source: "consult",
                subunits: [
                    WorkbookMachine.SubunitSpec(title: "導関数の計算", outcome: "積・商の微分ができる", n: 5, scoringUnit: "1問ごとに正誤"),
                    WorkbookMachine.SubunitSpec(title: "合成関数の微分", outcome: "合成関数を微分できる", n: 5, scoringUnit: "1問ごとに正誤"),
                    WorkbookMachine.SubunitSpec(title: "接線と法線", outcome: "接線の方程式を求められる", n: 5, scoringUnit: "1問ごとに正誤"),
                ],
                overview: .object(["unit_title": .string("微分法"), "outcome": .string("いろいろな関数を微分できる")]),
                firstStage: 3
            )
            _ = machine.createUnit(
                title: "力学",
                outcome: "等加速度運動と運動方程式の基本問題が解ける",
                source: "consult",
                subunits: [
                    WorkbookMachine.SubunitSpec(title: "等加速度直線運動", outcome: "速さと位置を求められる", n: 5, scoringUnit: "1問ごとに正誤"),
                    WorkbookMachine.SubunitSpec(title: "運動方程式", outcome: "運動方程式を立てて加速度を求められる", n: 5, scoringUnit: "1問ごとに正誤"),
                ],
                overview: .object(["unit_title": .string("力学"), "outcome": .string("等加速度運動と運動方程式の基本問題が解ける")]),
                firstStage: 3
            )

            TimelineScope.unitID = nil
            let at = LedgerClock.now()
            var timeline = try TimelineMachine(loading: db)
            timeline.put("prototype", TimelineSkillRecord(
                id: "quad.complete_square", name: "平方完成", kind: "procedure", unitId: quadUnitID,
                status: "mastered", correctDates: ["2026-12-01", "2026-12-03", "2026-12-05"],
                masteryThreshold: 3, attempts: 4, lastCorrectAt: at, nextReviewAt: nil, reviewCount: 1,
                replacedBy: [], source: "initial", createdAt: at, updatedAt: at
            ))
            timeline.put("prototype", TimelineSkillRecord(
                id: "quad.range_extrema", name: "定義域つき最大最小", kind: "procedure", unitId: quadUnitID,
                status: "practicing", correctDates: ["2026-12-06"],
                masteryThreshold: 3, attempts: 2, lastCorrectAt: at, nextReviewAt: nil, reviewCount: 0,
                replacedBy: [], source: "initial", createdAt: at, updatedAt: at
            ))
            timeline.put("prototype", TimelineSkillRecord(
                id: "diff.power_rule", name: "導関数の基本", kind: "procedure", unitId: diffUnitID,
                status: "practicing", correctDates: [],
                masteryThreshold: 3, attempts: 0, lastCorrectAt: nil, nextReviewAt: nil, reviewCount: 0,
                replacedBy: [], source: "initial", createdAt: at, updatedAt: at
            ))
            timeline.put("prototype", TimelineSkillEdgeRecord(
                id: "quad.complete_square->quad.range_extrema",
                skillId: "quad.range_extrema", requiresSkillId: "quad.complete_square",
                relation: "prerequisite", source: "initial", note: "", createdAt: at
            ))

            timeline.put("prototype", TimelineCardRecord(
                id: "proto-card-1", batchId: "proto-batch", position: 0, kind: "solve", level: 2,
                skills: ["quad.range_extrema"], typeName: "計算",
                prompt: "次の関数の最大値と最小値を求めなさい。",
                math: "y = 2x^2 - 8x + 3 \\quad (0 \\le x \\le 3)",
                question: "最大値と最小値は？",
                answerKey: "最大値 3 (x = 0)、最小値 -5 (x = 2)", answerExpr: "",
                checkpoints: ["平方完成して頂点 (2, -5) を出す", "定義域の端 x = 0, 3 と比べる"],
                commonMistakes: ["頂点だけで答えて端点を忘れる"],
                estimatedSeconds: 90, chain: nil, easierOf: nil,
                subunitId: "proto-sub-3", unitId: quadUnitID,
                payload: .emptyObject, origin: "batch", status: "shown", createdAt: at, updatedAt: at
            ))
            timeline.put("prototype", TimelineCardRecord(
                id: "proto-card-2", batchId: "proto-batch", position: 1, kind: "solve", level: 2,
                skills: ["quad.range_extrema"], typeName: "計算",
                prompt: "$x$ 軸上の原点 $O$ に $q_1 = +2.0 \\times 10^{-9}\\,\\mathrm{C}$、\n$x = 3\\,\\mathrm{m}$ の点 $P$ に $q_2 = +4.0 \\times 10^{-9}\\,\\mathrm{C}$ の点電荷を置きます。\n$x = 1\\,\\mathrm{m}$ の点の電場の $x$ 成分を求めなさい。",
                math: "", question: "",
                answerKey: "9.0 N/C", answerExpr: "",
                checkpoints: ["各電荷の向きを符号で表す", "距離の 2 乗で割って和をとる"],
                commonMistakes: ["2 つの電場の向きを同じにして足す"],
                estimatedSeconds: 90, chain: nil, easierOf: nil,
                subunitId: nil, unitId: quadUnitID,
                payload: .emptyObject, origin: "batch", status: "unused", createdAt: at, updatedAt: at
            ))
            let reasonProblem = "点 $A$ に $q_A = +2.0 \\times 10^{-9}\\,\\mathrm{C}$、\n点 $B$ に $q_B = -3.0 \\times 10^{-9}\\,\\mathrm{C}$ があります。\n2 点の電荷の間にはたらく力について、次の問いに答えなさい。"
            let reasonOptions: [LedgerJSON] = [
                "どちらも正の電荷で、同じ向きに力が働くから",
                "異符号の電荷は引き合うから",
                "正の電荷の方が大きさが大きいから",
                "距離が近いと電荷は反発するから",
            ].map(LedgerJSON.string)
            timeline.put("prototype", TimelineCardRecord(
                id: "proto-card-3", batchId: "proto-batch", position: 2, kind: "reason", level: 2,
                skills: ["quad.complete_square"], typeName: "理由を選ぶ",
                prompt: "この 2 つの電荷の間にはたらく力が引力になるのはなぜですか。",
                math: "", question: "", answerKey: "", answerExpr: "",
                checkpoints: [], commonMistakes: [], estimatedSeconds: 40, chain: nil, easierOf: nil,
                subunitId: nil, unitId: quadUnitID,
                payload: .object([
                    "problem": .string(reasonProblem),
                    "question": .string("この 2 つの電荷の間にはたらく力が引力になるのはなぜですか。"),
                    "options": .array(reasonOptions),
                    "answer_index": .number(1),
                ]),
                origin: "batch", status: "unused", createdAt: at, updatedAt: at
            ))
            timeline.put("prototype", TimelineCardRecord(
                id: "proto-card-4", batchId: "proto-batch", position: 3, kind: "solve", level: 2,
                skills: ["diff.power_rule"], typeName: "計算",
                prompt: "次の関数を微分しなさい。",
                math: "f(x) = x^3 - 3x^2 + 2x - 5",
                question: "$f'(x)$ を求めなさい。",
                answerKey: "3x^2 - 6x + 2", answerExpr: "",
                checkpoints: ["各項を次数ごとに微分する"],
                commonMistakes: ["定数項 -5 を残す"],
                estimatedSeconds: 60, chain: nil, easierOf: nil,
                subunitId: nil, unitId: diffUnitID,
                payload: .emptyObject, origin: "batch", status: "unused", createdAt: at, updatedAt: at
            ))

            var chatEvents: [LedgerEvent] = []
            let base = Date().addingTimeInterval(-600)
            let (thread, created) = ChatRepository.createThread(id: chatThreadID, title: "二次関数の途中式")
            chatEvents.append(created)
            let lines: [(String, String, String)] = [
                ("20000000-0000-0000-0000-000000000201", "assistant", "二次関数の途中式ですね。平方完成で頂点を出してから、定義域の端と比べると整理しやすいです。"),
                ("20000000-0000-0000-0000-000000000202", "user", "端の値の比べ方がまだ不安です。"),
                ("20000000-0000-0000-0000-000000000203", "assistant", "軸 $x = 2$ からどれだけ離れているかを見ると、最大値を取る端がすぐ分かります。"),
            ]
            for (index, line) in lines.enumerated() {
                let ts = LedgerClock.iso(base.addingTimeInterval(Double(index) * 60))
                let row = MessageRecord(
                    id: line.0, threadId: chatThreadID, role: line.1, status: "completed", plainText: line.2,
                    blocks: .array([.object(["kind": .string("text"), "payload": .object(["text": .string(line.2)])])]),
                    metadata: .object([:]), createdAt: ts, completedAt: ts
                )
                chatEvents.append(.upsert("message.created", row))
            }
            var touched = thread
            touched.latestPreview = lines.last?.2
            touched.lastMessageAt = LedgerClock.iso(base.addingTimeInterval(Double(lines.count) * 60))
            chatEvents.append(.upsert("thread.touched", touched))

            return (machine.events + timeline.events + chatEvents, ())
        }
    }
}

/// Ad Hoc プロトタイプ用の TurnRunning ラッパ。
/// モック採点がオフの時は 100% 実 AI(`live`)へ通し、オンの時だけタイムラインの採点系ターンを即座に模擬応答する。
actor PrototypeTurnRunnerProxy: TurnRunning {
    private let live: any TurnRunning
    private let modeProvider: @Sendable () -> PrototypeMockGrading
    private var counter = 0

    init(live: any TurnRunning, modeProvider: @escaping @Sendable () -> PrototypeMockGrading = { PrototypeMockGrading.current }) {
        self.live = live
        self.modeProvider = modeProvider
    }

    func run(_ plan: TurnPlan, progress: @escaping @Sendable (TurnProgressEvent) -> Void) async throws -> TurnOutcome {
        let mode = modeProvider()
        guard mode != .off else {
            return try await live.run(plan, progress: progress)
        }
        switch plan.kind {
        case .timelineAnswer:
            return mockOutcome(plan: plan, request: [:], json: ["readable": false, "learner_answer": ""])
        case .timelineReview:
            return mockOutcome(plan: plan, request: [:], json: ["skill_results": [], "notes": ""])
        case .timelinePageRead:
            // ページの読み取り: どの番号も読めなかったことにして、下のいつもの採点のモックに回す。
            try? await Task.sleep(for: .milliseconds(650))
            let request = Self.requestObject(from: plan)
            let numbers: [Int] = ((request["problems"] as? [[String: Any]]) ?? []).compactMap { ($0["number"] as? NSNumber)?.intValue }
            return mockOutcome(plan: plan, request: request, json: [
                "page_readable": true,
                "answers": numbers.map { ["number": $0, "readable": false, "learner_answer": "", "transcript": "", "route": "unknown"] },
            ])
        case .timelineGrading:
            // 提出シマーや採点カプセルの手触りを確認できるよう、ごく短い待ちを挟む。
            try? await Task.sleep(for: .milliseconds(650))
            let request = Self.requestObject(from: plan)
            let isWrong = mode == .wrongRedPen
            let hasRedPenPrompt = (plan.turn?.text ?? "").contains("# 赤ペン")
            let key = request["answer_key"] as? String ?? "最大値 3、最小値 -5"
            // `skill_ids` は省略し、`TimelineMachine.applyGrading` がカードのスキルへ進捗を付けられるようにする。
            let payload: [String: Any] = [
                "readable": true,
                "grade": isWrong ? "wrong" : "correct",
                "learner_answer": isWrong ? "-3" : key,
                "transcript": isWrong ? "y = 2(x - 2)^2 - 5\n最小値 -3" : key,
                "notes": isWrong ? "定義域の端点の確認が抜けています。" : "",
                "comment": isWrong ? "頂点の計算は合っていますが、定義域の端点の確認が抜けています。" : "",
                "key_suspect": false,
                "marks": isWrong && hasRedPenPrompt ? [["x": 0, "y": 0, "width": 400, "height": 200, "correction": "$-5$（$x = 2$ で最小）"]] : [],
            ]
            return mockOutcome(plan: plan, request: request, json: payload)
        default:
            return try await live.run(plan, progress: progress)
        }
    }

    func interrupt(planID: String) async { await live.interrupt(planID: planID) }
    func warmUp() async { await live.warmUp() }
    func forgetThreads(_ ids: Set<String>) async throws { try await live.forgetThreads(ids) }
    func resumes(threadID: String?) async -> Bool { await live.resumes(threadID: threadID) }

    private func mockOutcome(plan: TurnPlan, request: [String: Any], json: [String: Any]) -> TurnOutcome {
        counter += 1
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
        let text = String(decoding: data, as: UTF8.self)
        let threadID = plan.thread.codexThreadID ?? "thr_proto_\(UUID().uuidString.prefix(12).lowercased())"
        var execution: [String: LedgerJSON] = [
            "execution_id": .string(UUID().uuidString),
            "task_type": .string(plan.kind.rawValue),
            "status": .string("completed"),
            "requested_model": .string(plan.thread.model),
            "billing_source": .string("prototype_mock"),
        ]
        // `TimelineTurns.viewedCapture` を満たすよう、赤ペン対象ターンでは attempt_id の閲覧記録を付ける。
        if plan.kind == .timelineGrading, (plan.turn?.text ?? "").contains("# 赤ペン"),
           let attemptID = request["attempt_id"] as? String {
            execution["capture_views"] = .array([.object(["attempt_id": .string(attemptID)])])
        }
        return TurnOutcome(
            planID: plan.id, round: plan.round, status: .completed, codexThreadID: threadID,
            codexTurnID: "turn_proto_\(counter)", finalText: text,
            executions: [.object(execution)], rateLimits: nil, files: [], error: nil, elapsedMs: 650
        )
    }

    private static func requestObject(from plan: TurnPlan) -> [String: Any] {
        guard let text = plan.turn?.text,
              let start = text.range(of: "{"),
              let end = text.range(of: "}", options: .backwards),
              start.lowerBound < end.upperBound,
              let data = String(text[start.lowerBound..<end.upperBound]).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }
}

/// 設定「開発者向け」とオンボーディング画面の「試作」シートで使うセルフ UI テスト切替 UI。
struct PrototypeTestSection: View {
    @Environment(LearnerData.self) private var learnerData
    var onApplied: (() -> Void)? = nil
    @State private var mockGrading: PrototypeMockGrading = PrototypeMockGrading.current
    @State private var applying: PrototypePreset?
    @State private var statusText: String?

    var body: some View {
        SettingsSection(
            header: "試作テスト状態（セルフ UI テスト）",
            footer: "Ad Hoc ビルドでは iCloud 同期が無効です。状態を切り替えても本番・TestFlight の学習データには影響しません。"
        ) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("採点モード")
                        .font(Typography.body)
                        .foregroundStyle(Theme.primaryText)
                    Spacer(minLength: 12)
                    Picker("採点モード", selection: $mockGrading) {
                        ForEach(PrototypeMockGrading.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 240)
                    .accessibilityIdentifier("prototype-mock-grading")
                    .onChange(of: mockGrading) { _, next in
                        PrototypeMockGrading.current = next
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                ForEach(PrototypePreset.allCases) { preset in
                    SettingsDivider()
                    Button {
                        apply(preset)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.title)
                                    .font(Typography.bodyCompact)
                                    .foregroundStyle(Theme.primaryText)
                                Text(preset.detail)
                                    .font(Typography.caption)
                                    .foregroundStyle(Theme.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            if applying == preset {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("切り替え")
                                    .font(Typography.caption)
                                    .foregroundStyle(Theme.accentColor)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(applying != nil)
                    .accessibilityIdentifier("prototype-preset-\(preset.rawValue)")
                }

                if let statusText {
                    SettingsDivider()
                    Text(statusText)
                        .font(Typography.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    private func apply(_ preset: PrototypePreset) {
        applying = preset
        statusText = nil
        Task {
            do {
                try await learnerData.applyPrototypePreset(preset)
                statusText = "「\(preset.title)」に切り替えました。"
                applying = nil
                onApplied?()
            } catch {
                statusText = "切り替えに失敗しました: \(error.localizedDescription)"
                applying = nil
            }
        }
    }
}

/// オンボーディング画面からでも開ける試作状態切替シート(Ad Hoc のみ表示)。
struct PrototypeTestSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsScreen(title: "試作テスト状態") {
                PrototypeTestSection {
                    dismiss()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }
}
#endif
