import GRDB
import XCTest
@testable import strius

/// Ad Hoc セルフ UI テストプリセット(初期プリセット・初期採点モード・サンプル投入・消去・iCloud 無効化・モック採点)の単体テスト。
final class PrototypePresetTests: XCTestCase {
    private let previewBundle = "com.digiloglab.strius.preview.s01"
    private let releaseBundle = "com.digiloglab.strius"

    func testPendingInitialPresetAppliesOncePerBuildVersionOnPrototypeOnly() throws {
        let suite = "PrototypePresetTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let info: [String: Any] = [
            "CFBundleVersion": "42",
            PrototypePresetConfig.infoPresetKey: "seeded",
            PrototypePresetConfig.infoMockGradingKey: "wrongRedPen",
        ]

        // 本番 Bundle ID では初期プリセットも初期採点モードも動かない。
        XCTAssertNil(PrototypePresetConfig.pendingInitialPreset(info: info, defaults: defaults, bundleIdentifier: releaseBundle))
        XCTAssertNil(PrototypePresetConfig.pendingInitialMockGrading(info: info, defaults: defaults, bundleIdentifier: releaseBundle))

        // Ad Hoc の初回起動では seeded を返す。
        XCTAssertEqual(PrototypePresetConfig.pendingInitialPreset(info: info, defaults: defaults, bundleIdentifier: previewBundle), .seeded)
        XCTAssertEqual(PrototypePresetConfig.pendingInitialMockGrading(info: info, defaults: defaults, bundleIdentifier: previewBundle), .wrongRedPen)

        // 適用済みマーク後は同じビルド番号では再適用しない。
        PrototypePresetConfig.markInitialPresetApplied(preset: .seeded, info: info, defaults: defaults)
        PrototypePresetConfig.markInitialMockGradingApplied(mock: .wrongRedPen, info: info, defaults: defaults)
        XCTAssertNil(PrototypePresetConfig.pendingInitialPreset(info: info, defaults: defaults, bundleIdentifier: previewBundle))
        XCTAssertNil(PrototypePresetConfig.pendingInitialMockGrading(info: info, defaults: defaults, bundleIdentifier: previewBundle))
        XCTAssertEqual(defaults.string(forKey: PrototypeMockGrading.defaultsKey), PrototypeMockGrading.wrongRedPen.rawValue)

        // 新しいビルド番号(43)になれば再度 1 回だけ適用する。
        var nextInfo = info
        nextInfo["CFBundleVersion"] = "43"
        XCTAssertEqual(PrototypePresetConfig.pendingInitialPreset(info: nextInfo, defaults: defaults, bundleIdentifier: previewBundle), .seeded)
        XCTAssertEqual(PrototypePresetConfig.pendingInitialMockGrading(info: nextInfo, defaults: defaults, bundleIdentifier: previewBundle), .wrongRedPen)
    }

    func testPendingInitialMockGradingAppliesIndependentlyWithoutDataPreset() throws {
        let suite = "PrototypePresetTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let info: [String: Any] = [
            "CFBundleVersion": "50",
            PrototypePresetConfig.infoMockGradingKey: "correct",
        ]
        XCTAssertNil(PrototypePresetConfig.pendingInitialPreset(info: info, defaults: defaults, bundleIdentifier: previewBundle))
        XCTAssertEqual(PrototypePresetConfig.pendingInitialMockGrading(info: info, defaults: defaults, bundleIdentifier: previewBundle), .correct)
        PrototypePresetConfig.markInitialMockGradingApplied(mock: .correct, info: info, defaults: defaults)
        XCTAssertNil(PrototypePresetConfig.pendingInitialMockGrading(info: info, defaults: defaults, bundleIdentifier: previewBundle))
        XCTAssertEqual(defaults.string(forKey: PrototypeMockGrading.defaultsKey), PrototypeMockGrading.correct.rawValue)

        // 次のビルドで明示的に off が指定されたら実 AI に戻せる。
        let nextInfo: [String: Any] = [
            "CFBundleVersion": "51",
            PrototypePresetConfig.infoMockGradingKey: "off",
        ]
        XCTAssertEqual(PrototypePresetConfig.pendingInitialMockGrading(info: nextInfo, defaults: defaults, bundleIdentifier: previewBundle), .off)
        PrototypePresetConfig.markInitialMockGradingApplied(mock: .off, info: nextInfo, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: PrototypeMockGrading.defaultsKey), PrototypeMockGrading.off.rawValue)
    }

    func testSampleSeederPopulatesUnitsTimelineAndChat() async throws {
        let ledger = try Ledger.inMemory()
        try await PrototypeFixtureSeeder.seedSampleData(into: ledger)

        let counts = try await ledger.read { db in
            (
                units: try WorkbookUnitRecord.fetchCount(db),
                cards: try TimelineCardRecord.fetchCount(db),
                skills: try TimelineSkillRecord.fetchCount(db),
                threads: try ChatThreadRecord.fetchCount(db)
            )
        }
        XCTAssertEqual(counts.units, 3)
        XCTAssertEqual(counts.cards, 4)
        XCTAssertGreaterThanOrEqual(counts.skills, 3)
        XCTAssertEqual(counts.threads, 1)
    }

    @MainActor
    func testPrototypeLearnerDataDisablesICloudSyncAndLocalEraseClearsSeededData() async throws {
        let data = LearnerData(runtime: nil, bundleIdentifier: previewBundle)
        XCTAssertTrue(data.isPrototype)
        XCTAssertFalse(data.iCloud.isSupported)

        let ledger = try Ledger.inMemory()
        try await PrototypeFixtureSeeder.seedSampleData(into: ledger)
        let seededUnits = try await ledger.read { db in try WorkbookUnitRecord.fetchCount(db) }
        XCTAssertEqual(seededUnits, 3)

        // seeded → empty の消去で、既存の単元・カード・会話が確実に空になる。
        try await PrototypeFixtureSeeder.eraseLedgerLocally(ledger)
        let afterEmpty = try await ledger.read { db in
            (
                units: try WorkbookUnitRecord.fetchCount(db),
                cards: try TimelineCardRecord.fetchCount(db),
                threads: try ChatThreadRecord.fetchCount(db)
            )
        }
        XCTAssertEqual(afterEmpty.units, 0)
        XCTAssertEqual(afterEmpty.cards, 0)
        XCTAssertEqual(afterEmpty.threads, 0)
    }

    func testPrototypeTurnRunnerProxyReturnsRedPenWithCaptureEvidenceAndOmitsEmptySkillIDs() async throws {
        let live = MockTurnRunner()
        let proxy = PrototypeTurnRunnerProxy(live: live, modeProvider: { .wrongRedPen })
        let plan = TurnPlan(
            id: "plan-1",
            kind: .timelineGrading,
            round: 1,
            thread: TurnPlan.ThreadSpec(
                codexThreadID: nil,
                mode: .start,
                cwd: ".",
                model: "claude-sonnet-4-6",
                effort: "low",
                ephemeral: true,
                baseInstructions: TurnPlan.AssetRef(asset: "base_instructions.md", sha256: "test"),
                developerInstructions: nil,
                developerText: nil,
                injectDeveloperOnResume: false,
                config: .emptyObject,
                lastTurnID: nil
            ),
            turn: TurnPlan.TurnSpec(
                text: "# 赤ペン\n{\"attempt_id\":\"att-1\",\"answer_key\":\"-5\"}",
                images: [],
                outputSchema: nil,
                sandboxPolicy: "read-only"
            ),
            workspace: TurnPlan.WorkspaceSpec(files: [], dirs: []),
            delegation: nil,
            collect: [],
            limits: .structured
        )
        let outcome = try await proxy.run(plan) { _ in }
        XCTAssertEqual(outcome.status, .completed)
        XCTAssertTrue(TimelineTurns.viewedCapture(outcome.executions, attemptID: "att-1"))
        let data = Data(outcome.finalText.utf8)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["grade"] as? String, "wrong")
        XCTAssertNil(object["skill_ids"], "空配列を返すとカードのスキルへ進捗が付かなくなるため省略する")
        let marks = try XCTUnwrap(object["marks"] as? [[String: Any]])
        XCTAssertEqual(marks.count, 1)
    }
}
