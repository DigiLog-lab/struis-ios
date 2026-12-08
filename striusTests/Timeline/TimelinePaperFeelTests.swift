import CoreGraphics
import XCTest
@testable import strius

/// iPad の紙の手触りプロトタイプ(ドット方眼・赤ペン自動フォーカス・質問引き出し連動ズーム)の純粋ロジック検証。
final class TimelinePaperFeelTests: XCTestCase {

    // MARK: 1. ドット方眼

    func testDotGridShowsMinorLayerAtStandardZoom() {
        let layers = TimelinePaperGrid.layers(for: 1.0, dark: false)
        XCTAssertEqual(layers.count, 1)
        XCTAssertEqual(layers[0].spacing, TimelinePaperGrid.basePitch, accuracy: 0.01)
        XCTAssertGreaterThan(layers[0].opacity, 0.05)
        XCTAssertLessThan(layers[0].opacity, 0.2)
    }

    func testDotGridCrossfadesToMajorLayerWhenZoomedOut() {
        let zoomedOut = TimelinePaperGrid.layers(for: 0.25, dark: false)
        XCTAssertEqual(zoomedOut.count, 1)
        // 0.25 倍でも画面上 28pt 間隔の主グリッドに切り替わり、細かすぎてちらつかない。
        XCTAssertEqual(zoomedOut[0].spacing, TimelinePaperGrid.basePitch * TimelinePaperGrid.majorMultiplier * 0.25, accuracy: 0.01)

        let mid = TimelinePaperGrid.layers(for: 0.6, dark: true)
        XCTAssertEqual(mid.count, 2)
    }

    func testDotGridPhaseWrapsPositiveAndNegativeOffsets() {
        XCTAssertEqual(TimelinePaperGrid.phase(offset: 0, spacing: 28), 0, accuracy: 0.001)
        XCTAssertEqual(TimelinePaperGrid.phase(offset: 10, spacing: 28), 18, accuracy: 0.001)
        XCTAssertEqual(TimelinePaperGrid.phase(offset: -10, spacing: 28), 10, accuracy: 0.001)
        XCTAssertEqual(TimelinePaperGrid.phase(offset: 56, spacing: 28), 0, accuracy: 0.001)
        let p = TimelinePaperGrid.phase(offset: 1000, spacing: 28)
        XCTAssertGreaterThanOrEqual(p, 0)
        XCTAssertLessThan(p, 28)
    }

    // MARK: 2. 赤ペン自動フォーカス

    func testRedPenFocusDoesNotMoveWhenMarksAlreadyVisibleInSafeArea() {
        let safe = CGRect(x: 470, y: 72, width: 696, height: 720)
        let mark = TimelineRedPen.Placed(rect: CGRect(x: 640, y: 300, width: 160, height: 60), correction: "符号に注意")
        let target = TimelineRedPenFocus.targetViewport(
            marks: [mark],
            safeArea: safe,
            currentZoom: 1.0,
            currentOffset: .zero,
            minimumZoom: 0.25,
            maximumZoom: 3.0
        )
        XCTAssertNil(target, "すでに安全域内に十分見えている時は紙を動かさない")
    }

    func testRedPenFocusPansIntoSafeAreaWhenMarkIsBehindProblemPanel() {
        let safe = CGRect(x: 470, y: 72, width: 696, height: 720)
        // パネルの後ろ(x = 120)にある赤ペン。
        let mark = TimelineRedPen.Placed(rect: CGRect(x: 1200, y: 1400, width: 140, height: 50), correction: "2x")
        let target = TimelineRedPenFocus.targetViewport(
            marks: [mark],
            safeArea: safe,
            currentZoom: 1.0,
            currentOffset: CGPoint(x: 1050, y: 1100),
            minimumZoom: 0.25,
            maximumZoom: 3.0
        )
        let unwrapped = try? XCTUnwrap(target)
        XCTAssertNotNil(unwrapped)
        guard let unwrapped else { return }
        XCTAssertEqual(unwrapped.zoom, 1.0, accuracy: 0.01)
        // 移動後、赤ペンの中心が safeArea の中心付近に来る。
        let movedMidX = (mark.rect.midX + 20) * unwrapped.zoom - unwrapped.offset.x
        XCTAssertEqual(movedMidX, safe.midX, accuracy: 30)
    }

    func testRedPenFocusZoomsInWhenCanvasWasZoomedWayOut() {
        let safe = CGRect(x: 470, y: 72, width: 696, height: 720)
        let mark = TimelineRedPen.Placed(rect: CGRect(x: 2000, y: 1200, width: 120, height: 50), correction: "x = 3")
        let target = TimelineRedPenFocus.targetViewport(
            marks: [mark],
            safeArea: safe,
            currentZoom: 0.35,
            currentOffset: CGPoint(x: 0, y: 0),
            minimumZoom: 0.25,
            maximumZoom: 3.0
        )
        XCTAssertNotNil(target)
        XCTAssertEqual(target?.zoom ?? 0, 1.0, accuracy: 0.01)
    }

    // MARK: 4. 質問引き出し連動ズーム

    func testAskDrawerEffectiveWidthAvoidsDoubleShrinkAtHandoff() {
        // 引き始め(progress = 0) → 1194pt
        XCTAssertEqual(TimelineInkAskZoom.effectiveWidth(baseWidth: 1194, boundsWidth: 1194, drawerWidth: 380, progress: 0), 1194, accuracy: 0.1)
        // 途中(progress = 0.5) → 1004pt
        XCTAssertEqual(TimelineInkAskZoom.effectiveWidth(baseWidth: 1194, boundsWidth: 1194, drawerWidth: 380, progress: 0.5), 1004, accuracy: 0.1)
        // 開ききった直前(progress = 1.0, bounds はまだ 1194) → 814pt
        XCTAssertEqual(TimelineInkAskZoom.effectiveWidth(baseWidth: 1194, boundsWidth: 1194, drawerWidth: 380, progress: 1.0), 814, accuracy: 0.1)
        // AppRootView の padding が効いた後(progress = 1.0, bounds = 814) → 二重に縮まず 814pt のまま!
        XCTAssertEqual(TimelineInkAskZoom.effectiveWidth(baseWidth: 1194, boundsWidth: 814, drawerWidth: 380, progress: 1.0), 814, accuracy: 0.1)
    }

    func testAskDrawerZoomShrinksMonotonicallyAsDrawerOpens() {
        let home = CGPoint(x: 2000, y: 2000)
        // iPad 横向き右側に書いた答案(home.x + 500 ... home.x + 1100)。
        let inkBounds = CGRect(x: 2500, y: 2200, width: 600, height: 300)
        let z0 = TimelineInkAskZoom.zoom(for: inkBounds, home: home, effectiveWidth: 1194, boundsHeight: 834, minimumZoom: 0.25)
        let zHalf = TimelineInkAskZoom.zoom(for: inkBounds, home: home, effectiveWidth: 1004, boundsHeight: 834, minimumZoom: 0.25)
        let zFull = TimelineInkAskZoom.zoom(for: inkBounds, home: home, effectiveWidth: 814, boundsHeight: 834, minimumZoom: 0.25)
        XCTAssertEqual(z0, 1.0, accuracy: 0.001)
        XCTAssertLessThan(zHalf, z0)
        XCTAssertLessThan(zFull, zHalf)
        XCTAssertGreaterThan(zFull, 0.25)
    }

    func testAskDrawerZoomStaysOneForEmptyInk() {
        let z = TimelineInkAskZoom.zoom(for: .null, home: CGPoint(x: 2000, y: 2000), effectiveWidth: 814, boundsHeight: 834, minimumZoom: 0.25)
        XCTAssertEqual(z, 1.0, accuracy: 0.001)
    }
}
