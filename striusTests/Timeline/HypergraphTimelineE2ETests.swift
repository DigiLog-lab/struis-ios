import CoreGraphics
import Foundation
import GRDB
import UIKit
import XCTest
@testable import strius

/// オンデバイス空間接地型 E-Hypergraph E2E アーキテクチャ (`HypergraphTurnRunner`) の通し実証テスト。
/// 外部API通信ゼロで「スマホ撮影風ラスター画像（影・ノート罫線・打ち消し線）」「途中式ミス partial 捕捉＋赤ペン座標」「単元システム全連携＋5枚＋図形逆合成」を検証する。
final class HypergraphTimelineE2ETests: XCTestCase {
    // MARK: - 1. ノート罫線・照明影・二重打ち消し線つきラスター画像の読み取りと途中式検証

    func testSmartphoneNotebookImageStripsRuledLinesAndStrikeThrough() throws {
        let url = try renderNotebookPhoto(
            filename: "notebook-strikethrough-\(UUID().uuidString).jpg",
            ruledLines: true,
            shadowGradient: true,
            rows: [
                .init(text: "= 2(x - 2)^2 + 5", struckOut: true),       // 書き損じて二重線で消した行（読んではいけない）
                .init(text: "= 2(x - 2)^2 - 5", struckOut: false),      // 書き直した正しい平方完成
                .init(text: "-5", struckOut: false),                     // 最終答え
            ]
        )
        defer { try? FileManager.default.removeItem(at: url) }

        let extraction = HypergraphVisionFrontend.extractAnswer(from: url)
        XCTAssertTrue(extraction.readable, "スマホ撮影風ノート画像が読めること: transcript=\(extraction.transcript)")
        XCTAssertFalse(extraction.struckOutRegions.isEmpty, "二重打ち消し線領域が分離検出されること")
        XCTAssertFalse(extraction.transcript.contains("+ 5") || extraction.transcript.contains("+5"),
                       "打ち消し線で消した誤式 `+ 5` が transcript に混入しないこと: \(extraction.transcript)")
        XCTAssertTrue(extraction.learnerAnswer.contains("-5"), "最終答え -5 が抽出されること: \(extraction.learnerAnswer)")

        let diag = HypergraphDerivationAnalyzer.analyze(
            problemMath: "y = 2x^2 - 8x + 3",
            answerKey: "-5",
            answerExpr: "-5",
            referenceSteps: ["y = 2(x^2 - 4x) + 3", "y = 2(x - 2)^2 - 5", "-5"],
            cardSkills: ["quad.vertex_form", "quad.range_extrema"],
            lines: extraction.lines
        )
        XCTAssertEqual(diag.grade, "correct")
    }

    // MARK: - 2. 最終答だけ合っている途中式ミス (`partial`) の捕捉＋赤ペンピクセル座標＋SVG生成

    func testTimelineTurnsCatchesIntermediateErrorAsPartialWithRedPenAndSVG() async throws {
        try StruisPaths.prepare()
        let captureName = "timeline-ink-partial-\(UUID().uuidString).png"
        let captureURL = StruisPaths.captures.appendingPathComponent(captureName)
        _ = try renderNotebookPhoto(
            destination: captureURL,
            ruledLines: false,
            shadowGradient: false,
            rows: [
                .init(text: "2(x - 2)^2 + 3", struckOut: false),        // 1行目: 定数項の引き忘れミス! (本来は -5)
                .init(text: "-5", struckOut: false),                     // 2行目: 答えだけ暗記または偶然合って -5 と書いた
            ]
        )
        defer { try? FileManager.default.removeItem(at: captureURL) }

        let ledger = try Ledger.inMemory()
        let card = TimelineCardRecord(
            id: "card-quad-1", batchId: "b1", position: 0, kind: "solve", level: 2,
            skills: ["quad.vertex_form"], typeName: "2次関数の最小値",
            prompt: "最小値を求めなさい。", math: "y = 2x^2 - 8x + 3", question: "",
            answerKey: "$-5$", answerExpr: "-5",
            checkpoints: ["平方完成"], commonMistakes: ["定数項ミス"], estimatedSeconds: 90,
            chain: nil, easierOf: nil, subunitId: nil, unitId: nil,
            payload: .object(["steps": .array([.string("2(x^2 - 4x) + 3"), .string("2(x - 2)^2 - 5"), .string("-5")])]),
            origin: "batch", status: "unused", createdAt: TimelineFixture.now, updatedAt: TimelineFixture.now
        )

        var attemptID = ""
        try await ledger.commit { db in
            var timeline = try TimelineMachine(loading: db)
            timeline.put("test.skill", TimelineFixture.skill("quad.vertex_form"))
            timeline.put("test.card", card)
            attemptID = timeline.recordCapture(cardID: card.id, capturePath: captureName, seconds: 25, assisted: false)
            return (timeline.events, ())
        }

        let composer = TurnComposer(assets: AssetCache())
        let runner = HypergraphTurnRunner()

        // Step A: `timelineAnswer` を実行。最終答 `-5` は `answerExpr` と一致するが、1行目の途中式ミスを検出するため
        // `answerOnlyNote` の○へ短絡せず `followUp.grading` へ回すことを確認！
        let tl1 = try await ledger.read { db in try TimelineMachine(loading: db) }
        let answerPlan = try await TimelineTurns.answer(composer: composer, planID: "plan-ans", attemptID: attemptID, timeline: tl1)
        let answerOutcome = try await runner.run(answerPlan) { _ in }
        var follow1 = TimelineTurns.FollowUp()
        try await ledger.commit { db in
            let res = try TimelineTurns.apply(kind: .timelineAnswer, targetID: attemptID, outcome: answerOutcome, model: "uhg-e2e-local", db: db)
            follow1 = res.followUp
            return (res.events, ())
        }
        XCTAssertEqual(follow1.grading, attemptID, "最終答が一致していても途中式に誤りがある場合は本採点へ回ること")

        // Step B: `timelineGrading` を実行。`partial` 判定・原因特定・赤ペン `marks` が台帳に記録されることを確認！
        let (wb2, tl2) = try await ledger.read { db in (try WorkbookMachine(loading: db), try TimelineMachine(loading: db)) }
        let gradingPlan = try await TimelineTurns.grading(composer: composer, planID: "plan-grd", attemptID: attemptID, workbook: wb2, timeline: tl2)
        let gradingOutcome = try await runner.run(gradingPlan) { _ in }
        try await ledger.commit { db in
            let res = try TimelineTurns.apply(kind: .timelineGrading, targetID: attemptID, outcome: gradingOutcome, model: "uhg-e2e-local", db: db)
            return (res.events, ())
        }

        let gradedAttempt = try await ledger.read { db in try TimelineMachine(loading: db).attempts[attemptID] }
        let unwrapped = try XCTUnwrap(gradedAttempt)
        XCTAssertEqual(unwrapped.grade, "partial", "途中式ミスが partial として正確に判定されること")
        XCTAssertFalse(unwrapped.marks.isEmpty, "赤ペン座標 marks が付与されること")
        if let mark = unwrapped.marks.first {
            // 1行目 (y ≈ 40..130) を囲んでおり、2行目 (y ≈ 160..) ではないこと
            XCTAssertLessThan(mark.y, 155, "赤ペンが最初に間違えた1行目のピクセル位置を指していること: \(mark)")
            let svg = HypergraphSVGRenderer.renderRedPenSVG(marks: unwrapped.marks, canvasSize: CGSize(width: 640, height: 300))
            XCTAssertTrue(svg.contains("<svg") && svg.contains("<path"), "赤ペンベジェ曲線SVGが直接出力できること")
        }
    }

    // MARK: - 3. 単元システム全連携（範囲表/大学シラバス写真読取 → 知識グラフ構築 → 5枚＋図形出題 → 採点）完全オフライン通し検証

    func testFullUnitSystemToTimelineLoopAcrossHighSchoolAndUniversityUnits() async throws {
        try StruisPaths.prepare()
        let runner = HypergraphTurnRunner()
        let composer = TurnComposer(assets: AssetCache())

        // A. 大学シラバス写真 (`read_material`) の画像認識テスト
        let syllabusURL = try renderDocumentPhoto(
            filename: "syllabus-\(UUID().uuidString).jpg",
            lines: [
                "線形代数Ⅱ シラバス 授業計画",
                "第1回 固有値と固有ベクトル",
                "第2回 行列の対角化",
                "第3回 ジョルダン標準形",
                "期末試験 1月26日",
            ]
        )
        defer { try? FileManager.default.removeItem(at: syllabusURL) }
        let meta = HypergraphVisionFrontend.extractMaterialMetadata(
            imageURLs: [syllabusURL], grade: "大学生・それ以外", catalogUnits: [], today: "2026-12-09"
        )
        XCTAssertEqual(meta["readable"] as? Bool, true)
        XCTAssertEqual(meta["kind"] as? String, "syllabus")
        XCTAssertGreaterThanOrEqual((meta["lectures"] as? [[String: Any]])?.count ?? 0, 2)

        // B. 複数分野の単元（高校2次関数・定積分と面積・三平方の図形・大学線形代数）を単元システムに作成し、
        //    知識グラフ分解 → 5枚＋図形出題 (`timelineBatch`) → `applyBatch` 一発合格（リトライ0回）を通し検証！
        let testTopics = ["2次関数", "微分と積分", "三平方の定理", "線形代数Ⅱ 固有値と対角化", "物理基礎 運動とエネルギー"]
        for topic in testTopics {
            let ledger = try Ledger.inMemory()
            // 1. 単元生成 (`workbookUnit`)
            let unitPlan = HypergraphConceptAtlas.synthesizeUnitPlan(requestText: topic)
            var createdUnitID = ""
            try await ledger.commit { db in
                var wb = try WorkbookMachine(loading: db)
                let uid = wb.newID()
                createdUnitID = uid
                let now = wb.now()
                wb.put("workbook.unit_created", WorkbookUnitRecord(
                    id: uid, title: unitPlan.unitTitle, outcome: "\(unitPlan.unitTitle)が解ける",
                    status: "active", position: 0, createdAt: now, updatedAt: now
                ))
                for (i, sub) in unitPlan.subunits.prefix(2).enumerated() {
                    wb.put("workbook.subunit_created", WorkbookSubunitRecord(
                        id: wb.newID(), unitId: uid, position: i, title: sub.title, outcome: sub.outcome,
                        stage: 3, status: "active", windowSize: sub.n, passThreshold: 0.8, scoringUnit: "1問ごとに正誤",
                        workedExampleProblemId: nil, ref: "", createdAt: now, updatedAt: now
                    ))
                }
                return (wb.events, ())
            }

            // 2. 知識グラフ分解 (`timelineGraph`: build -> step -> misconceptions) を完走させる
            var graphSteps = 0
            while graphSteps < 6 {
                let (wb, tl) = try await ledger.read { db in (try WorkbookMachine(loading: db), try TimelineMachine(loading: db)) }
                guard let req = TimelineGraphSchedule.next(timeline: tl, workbook: wb, units: [createdUnitID]) else { break }
                var graphBatchID: String?
                try await ledger.commit { db in
                    var machine = try TimelineMachine(loading: db)
                    let workbook = try WorkbookMachine(loading: db)
                    graphBatchID = TimelineTurns.insertGraphRequest(req, timeline: &machine, workbook: workbook, profile: nil)
                    return (machine.events, ())
                }
                guard let gID = graphBatchID else { break }
                var nextID: String? = gID
                while let currentGID = nextID {
                    let (wbSub, tlSub) = try await ledger.read { db in (try WorkbookMachine(loading: db), try TimelineMachine(loading: db)) }
                    let gPlan = try await TimelineTurns.graph(composer: composer, planID: "g-\(topic)-\(graphSteps)", batchID: currentGID, workbook: wbSub, timeline: tlSub)
                    let gOut = try await runner.run(gPlan) { _ in }
                    var follow = TimelineTurns.FollowUp()
                    try await ledger.commit { db in
                        let res = try TimelineTurns.apply(kind: .timelineGraph, targetID: currentGID, outcome: gOut, model: "uhg-e2e-local", db: db)
                        follow = res.followUp
                        return (res.events, ())
                    }
                    nextID = follow.nextGraph
                    graphSteps += 1
                }
            }

            // 3. `timelineBatch`（次の5枚＋速攻3問＋図形）の生成と厳格なバリデータ検査
            var batchID = ""
            try await ledger.commit { db in
                let wb = try WorkbookMachine(loading: db)
                var tl = try TimelineMachine(loading: db)
                var fields = TimelineTurns.progressRequest(workbook: wb, timeline: tl)
                fields["scope_unit_id"] = .string(createdUnitID)
                batchID = tl.insertBatchRequest(purpose: "cards", request: .object(fields), accuracy: nil, levelCap: nil)
                return (tl.events, ())
            }

            let (wbBatch, tlBatch) = try await ledger.read { db in (try WorkbookMachine(loading: db), try TimelineMachine(loading: db)) }
            XCTAssertFalse(tlBatch.activeSkills.isEmpty, "単元『\(topic)』のスキルグラフが構築されていること")

            let t0 = ContinuousClock.now
            let batchPlan = try await TimelineTurns.batch(composer: composer, planID: "b-\(topic)", batchID: batchID, workbook: wbBatch, timeline: tlBatch)
            let batchOutcome = try await runner.run(batchPlan) { _ in }
            let elapsed = t0.duration(to: ContinuousClock.now)

            var batchFollow = TimelineTurns.FollowUp()
            try await ledger.commit { db in
                let res = try TimelineTurns.apply(kind: .timelineBatch, targetID: batchID, outcome: batchOutcome, model: "uhg-e2e-local", db: db)
                batchFollow = res.followUp
                return (res.events, ())
            }

            XCTAssertFalse(batchFollow.retry, "単元『\(topic)』の5枚出題がリジェクト0・一発で applyBatch に合格すること")
            let finalTL = try await ledger.read { db in try TimelineMachine(loading: db) }
            let solveCards = finalTL.queue.filter { $0.kind == "solve" }
            XCTAssertEqual(solveCards.count, 5, "単元『\(topic)』で5枚のカードが台帳に入ること")

            // 図付きの単元では TimelineFigure の幾何誤差検査・SVG生成も確認
            for card in solveCards {
                if let figJSON = card.payload["figure"], let fig = TimelineFigure(figJSON) {
                    XCTAssertTrue(fig.defects.isEmpty, "TimelineFigure の角度4°・長さ4%検査に完全合格すること: \(fig.defects)")
                    let svg = HypergraphSVGRenderer.renderFigureSVG(fig)
                    XCTAssertTrue(svg.contains("<svg"), "TimelineFigure から SVG が生成できること")
                }
            }
            print("[UHG-E2E Benchmark] topic=\(topic) skills=\(finalTL.activeSkills.count) batchGen=\(elapsed)")
        }
    }

    // MARK: - テスト用ラスター画像レンダラ（実ピクセル描画・メタデータ埋め込み一切なし）

    private struct NotebookRow {
        var text: String
        var struckOut: Bool
    }

    @discardableResult
    private func renderNotebookPhoto(
        filename: String? = nil,
        destination: URL? = nil,
        ruledLines: Bool,
        shadowGradient: Bool,
        rows: [NotebookRow]
    ) throws -> URL {
        let width = 640
        let height = max(260, 80 + rows.count * 84)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            // 紙の背景（影グラデーションあり/なし）
            if shadowGradient {
                let colors = [
                    UIColor(red: 0.97, green: 0.97, blue: 0.95, alpha: 1).cgColor,
                    UIColor(red: 0.80, green: 0.81, blue: 0.79, alpha: 1).cgColor,
                ] as CFArray
                let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0])!
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: width, y: height), options: [])
            } else {
                UIColor.white.setFill()
                cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }

            // ノート横罫線
            if ruledLines {
                cg.setStrokeColor(UIColor(red: 0.68, green: 0.78, blue: 0.90, alpha: 0.85).cgColor)
                cg.setLineWidth(1.5)
                for y in stride(from: 44, to: height - 20, by: 42) {
                    cg.move(to: CGPoint(x: 16, y: y))
                    cg.addLine(to: CGPoint(x: width - 16, y: y))
                }
                cg.strokePath()
            }

            // 手書き数式行の描画
            let font = UIFont.monospacedSystemFont(ofSize: 34, weight: .medium)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor(white: 0.10, alpha: 1.0),
            ]
            for (i, row) in rows.enumerated() {
                let pt = CGPoint(x: 56, y: 48 + i * 82)
                let ns = row.text as NSString
                ns.draw(at: pt, withAttributes: attrs)
                if row.struckOut {
                    let size = ns.size(withAttributes: attrs)
                    cg.setStrokeColor(UIColor(white: 0.08, alpha: 1.0).cgColor)
                    cg.setLineWidth(3.0)
                    // 二重水平打ち消し線
                    let y1 = pt.y + size.height * 0.40
                    let y2 = pt.y + size.height * 0.62
                    cg.move(to: CGPoint(x: pt.x - 6, y: y1))
                    cg.addLine(to: CGPoint(x: pt.x + size.width + 8, y: y1))
                    cg.move(to: CGPoint(x: pt.x - 6, y: y2))
                    cg.addLine(to: CGPoint(x: pt.x + size.width + 8, y: y2))
                    cg.strokePath()
                }
            }
        }

        let outURL = destination ?? FileManager.default.temporaryDirectory.appendingPathComponent(filename ?? "note.jpg")
        if outURL.pathExtension.lowercased() == "png" {
            try XCTUnwrap(image.pngData()).write(to: outURL)
        } else {
            try XCTUnwrap(image.jpegData(compressionQuality: 0.90)).write(to: outURL)
        }
        return outURL
    }

    private func renderDocumentPhoto(filename: String, lines: [String]) throws -> URL {
        let width = 760
        let height = max(320, 80 + lines.count * 54)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { ctx in
            UIColor(white: 0.96, alpha: 1.0).setFill()
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 28, weight: .regular),
                .foregroundColor: UIColor.black,
            ]
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 44, y: 40 + i * 50), withAttributes: attrs)
            }
        }
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try XCTUnwrap(image.jpegData(compressionQuality: 0.92)).write(to: outURL)
        return outURL
    }
}
