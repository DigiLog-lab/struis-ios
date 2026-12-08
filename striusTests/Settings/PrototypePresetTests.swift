import GRDB
import XCTest
@testable import strius

/// Ad Hoc セルフ UI テストプリセット(初期プリセット・サンプル投入・iCloud 無効化・モック採点)の単体テスト。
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

        // 本番 Bundle ID では初期プリセットが動かない。
        XCTAssertNil(PrototypePresetConfig.pendingInitialPreset(info: info, defaults: defaults, bundleIdentifier: releaseBundle))

        // Ad Hoc の初回起動では seeded を返す。
        XCTAssertEqual(PrototypePresetConfig.pendingInitialPreset(info: info, defaults: defaults, bundleIdentifier: previewBundle), .seeded)

        // 適用済みマーク後は同じビルド番号では再適用しない。
        PrototypePresetConfig.markInitialPresetApplied(preset: .seeded, info: info, defaults: defaults)
        XCTAssertNil(PrototypePresetConfig.pendingInitialPreset(info: info, defaults: defaults, bundleIdentifier: previewBundle))
        XCTAssertEqual(defaults.string(forKey: PrototypeMockGrading.defaultsKey), PrototypeMockGrading.wrongRedPen.rawValue)

        // 新しいビルド番号(43)になれば再度 1 回だけ適用する。
        var nextInfo = info
        nextInfo["CFBundleVersion"] = "43"
        XCTAssertEqual(PrototypePresetConfig.pendingInitialPreset(info: nextInfo, defaults: defaults, bundleIdentifier: previewBundle), .seeded)
    }

    func testSampleSeederPopulatesUnitsTimelineAndChat() async throws {
        let ledger = try Ledger.inMemory()
        try await PrototypeFixtureSeeder.seedSampleData(into: ledger)

        let counts = try await ledger.read { db in
            (
                units: try WorkbookUnitRecord.fetchCount(db),
                cards: try TimelineCardRecord.fetchCount(db),
                skills: try TimelineSkillRecord.fetchCount(db),
                threads: try ChatThreadRecord.fetchCount(db),
            )
        }
        XCTAssertEqual(counts.units, 3)
        XCTAssertEqual(counts.cards, 4)
        XCTAssertGreaterThanOrEqual(counts.skills, 3)
        XCTAssertEqual(counts.threads, 1)
    }

    @MainActor
    func testPrototypeLearnerDataDisablesICloudSync() {
        let data = LearnerData(runtime: nil, bundleIdentifier: previewBundle)
        XCTAssertTrue(data.isPrototype)
        XCTAssertFalse(data.iCloud.isSupported)
    }

    func testPrototypeTurnRunnerProxyReturnsRedPenJSONWhenWrongModeEnabled() async throws {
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
                text: "# 赤ペン\n{\"answer_key\":\"-5\"}",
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
        let data = Data(outcome.finalText.utf8)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["grade"] as? String, "wrong")
        let marks = try XCTUnwrap(object["marks"] as? [[String: Any]])
        XCTAssertEqual(marks.count, 1)
    }
}
