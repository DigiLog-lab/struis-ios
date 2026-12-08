import SwiftUI
import UIKit

// iPad の「生成りの紙 × 銅の液体ガラス」の手触りプロトタイプ:
// 1. パン・ズームに連動する極薄ドット方眼(`TimelinePaperDotGrid`) — 紙の動きとガラスパネル越しの屈折を生む。
// 2. 提出時の銅色シマー(`TimelineInkScanOverlay`) と、赤ペン箇所への自動フォーカス(`TimelineRedPenFocus`)。
// 3. 「質問」のガラス引き出しに連動する紙のリアルタイム自動ズーム(`TimelineInkAskZoom`)。

// MARK: - 1. パン・ズーム連動ドット方眼

/// 紙のドット方眼の配置と、倍率に応じた濃淡の計算(純粋関数。テスト可能)。
nonisolated enum TimelinePaperGrid {
    /// 標準倍率(1.0)でのドット間隔(紙の pt)。数式を書きやすい約 5mm 相当。
    static let basePitch: CGFloat = 28
    /// 大きく引いた時に現れる主グリッドの倍率(4 マスごと = 112pt)。
    static let majorMultiplier: CGFloat = 4

    struct Layer: Equatable, Sendable {
        var spacing: CGFloat
        var radius: CGFloat
        var opacity: Double
    }

    /// 今の倍率 `zoom` で描くドット層(最大 2 層: 細・主)。縮小しても目がちらつかないよう滑らかに切り替える。
    static func layers(for zoom: CGFloat, dark: Bool) -> [Layer] {
        guard zoom > 0.05 else { return [] }
        let baseAlpha: Double = dark ? 0.15 : 0.11
        var result: [Layer] = []

        // 細ドット(28pt): 0.42〜0.78 倍のあいだで滑らかにフェードイン/アウト。
        let minorFade: Double = smoothstep(edge0: 0.42, edge1: 0.78, x: Double(zoom))
        if minorFade > 0.01 {
            let radius: CGFloat = min(1.8, max(0.85, 1.15 * zoom.squareRoot()))
            result.append(Layer(spacing: basePitch * zoom, radius: radius, opacity: baseAlpha * minorFade))
        }

        // 主ドット(112pt): 細ドットが薄くなる 0.78 倍以下で静かに立ち上がり、0.25 倍でも落ち着いた間隔(28pt)を保つ。
        let majorFade: Double = 1 - smoothstep(edge0: 0.42, edge1: 0.78, x: Double(zoom))
        if majorFade > 0.01 {
            let radius: CGFloat = min(2.0, max(1.05, 1.45 * zoom.squareRoot()))
            result.append(Layer(spacing: basePitch * majorMultiplier * zoom, radius: radius, opacity: baseAlpha * 1.15 * majorFade))
        }
        return result
    }

    /// 最初のドット位置(0 ..< spacing)。負のオフセットも常に正の余りに直す。
    static func phase(offset: CGFloat, spacing: CGFloat) -> CGFloat {
        guard spacing > 0 else { return 0 }
        let remainder: CGFloat = (-offset).truncatingRemainder(dividingBy: spacing)
        return remainder < 0 ? remainder + spacing : remainder
    }

    private static func smoothstep(edge0: Double, edge1: Double, x: Double) -> Double {
        let t: Double = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }
}

/// iPad の紙の背景に重ねる極薄ドット方眼。`TimelineInkViewport` に追従して 1:1 で動く。
/// 問題パネル(Liquid Glass)の後ろに置くことで、紙を動かした時にガラス越しにドットが屈折して流れる。
struct TimelinePaperDotGrid: View {
    let viewport: TimelineInkViewport
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let zoom: CGFloat = viewport.zoom
        let offset: CGPoint = viewport.offset
        let dark: Bool = scheme == .dark
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            let layers: [TimelinePaperGrid.Layer] = TimelinePaperGrid.layers(for: zoom, dark: dark)
            for layer in layers where layer.spacing >= 6 {
                let startX: CGFloat = TimelinePaperGrid.phase(offset: offset.x, spacing: layer.spacing)
                let startY: CGFloat = TimelinePaperGrid.phase(offset: offset.y, spacing: layer.spacing)
                let diameter: CGFloat = layer.radius * 2
                var path = Path()
                var y: CGFloat = startY
                while y <= size.height + layer.radius {
                    var x: CGFloat = startX
                    while x <= size.width + layer.radius {
                        path.addEllipse(in: CGRect(x: x - layer.radius, y: y - layer.radius, width: diameter, height: diameter))
                        x += layer.spacing
                    }
                    y += layer.spacing
                }
                context.fill(path, with: .color(Theme.primaryText.opacity(layer.opacity)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - 2A. 提出時の銅色シマー(1 回だけ穏やかに通す)

/// 答案を送った直後に、書いた線の範囲を銅色の光が 1 回だけ左から右へ通る(「動きは 1 つずつ」を守る)。
struct TimelineInkScanOverlay: View {
    let scanID: Int
    let paperBounds: CGRect?
    let viewport: TimelineInkViewport
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var progress: CGFloat = 0
    @State private var isActive: Bool = false

    var body: some View {
        Group {
            if isActive, !reduceMotion, let paperBounds, !paperBounds.isNull, !paperBounds.isEmpty {
                let rect: CGRect = viewport.viewRect(paperBounds.insetBy(dx: -36, dy: -28))
                let bandWidth: CGFloat = max(84, min(140, rect.width * 0.34))
                let travel: CGFloat = rect.width + bandWidth
                let x: CGFloat = -bandWidth + travel * progress
                let peak: Double = scheme == .dark ? 0.24 : 0.18
                let edgeAlpha: Double = scheme == .dark ? 0.55 : 0.42
                let envelope: Double = sin(Double(min(1, max(0, progress))) * .pi)

                ZStack(alignment: .leading) {
                    LinearGradient(
                        colors: [
                            Theme.accentColor.opacity(0),
                            Theme.accentColor.opacity(peak * 0.45),
                            Theme.accentColor.opacity(peak),
                            Theme.accentColor.opacity(edgeAlpha)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: bandWidth, height: rect.height)
                    .offset(x: x)
                }
                .frame(width: max(1, rect.width), height: max(1, rect.height), alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .opacity(envelope)
                .position(x: rect.midX, y: rect.midY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: scanID) { _, newID in
            guard newID > 0, !reduceMotion, let paperBounds, !paperBounds.isNull, !paperBounds.isEmpty else { return }
            isActive = true
            progress = 0
            withAnimation(.easeInOut(duration: 0.92)) {
                progress = 1
            } completion: {
                isActive = false
                progress = 0
            }
        }
    }
}

// MARK: - 2C. 赤ペン箇所への自動フォーカス

/// 結果が出た時、赤ペンが画面外や問題パネルの後ろに隠れていれば、見やすい位置へ寄せる目標を算出する。
nonisolated enum TimelineRedPenFocus {
    struct ViewportTarget: Equatable, Sendable {
        var zoom: CGFloat
        var offset: CGPoint
    }

    /// 赤ペン全体がすでに `safeArea` 内に十分見えている時は nil を返し、不要に紙を動かさない。
    static func targetViewport(
        marks: [TimelineRedPen.Placed],
        safeArea: CGRect,
        currentZoom: CGFloat,
        currentOffset: CGPoint,
        minimumZoom: CGFloat,
        maximumZoom: CGFloat
    ) -> ViewportTarget? {
        guard !marks.isEmpty, safeArea.width > 40, safeArea.height > 40, currentZoom > 0 else { return nil }
        let rawUnion: CGRect = marks.reduce(CGRect.null) { $0.union($1.rect) }
        guard !rawUnion.isNull else { return nil }

        // 楕円の余白と、その下に並ぶ赤ペンの訂正テキスト分を見込む。
        let padded: CGRect = CGRect(
            x: rawUnion.minX - 40,
            y: rawUnion.minY - 44,
            width: max(120, rawUnion.width + 120),
            height: max(120, rawUnion.height + 140)
        )

        let visibleRect: CGRect = CGRect(
            x: padded.minX * currentZoom - currentOffset.x,
            y: padded.minY * currentZoom - currentOffset.y,
            width: padded.width * currentZoom,
            height: padded.height * currentZoom
        )

        // すでに安全な余白の中に収まり、極端に小さくもなければそのままにする。
        if safeArea.contains(visibleRect), currentZoom >= 0.72 {
            return nil
        }

        let fitZoom: CGFloat = min(safeArea.width / padded.width, safeArea.height / padded.height)
        let preferredMax: CGFloat = min(1.0, maximumZoom)
        let targetZoom: CGFloat = max(minimumZoom, min(preferredMax, fitZoom))
        let targetOffset: CGPoint = CGPoint(
            x: max(0, padded.midX * targetZoom - safeArea.midX),
            y: max(0, padded.midY * targetZoom - safeArea.midY)
        )
        return ViewportTarget(zoom: targetZoom, offset: targetOffset)
    }
}

// MARK: - 4. 「質問」引き出し連動の紙ズーム計算

/// iPad で右から「質問」を引き出す進み(0〜1)に合わせて、紙がリアルタイムに縮んで道を譲る計算。
nonisolated enum TimelineInkAskZoom {
    /// 引き出しの進み `progress` と実際のビュー幅 `boundsWidth` から、紙が使える実効幅を返す。
    /// 開ききった瞬間に `AppRootView` の trailing padding が入っても二重に縮まないよう `min` を取る。
    static func effectiveWidth(baseWidth: CGFloat, boundsWidth: CGFloat, drawerWidth: CGFloat, progress: CGFloat) -> CGFloat {
        let clamped: CGFloat = min(1, max(0, progress))
        let base: CGFloat = max(baseWidth, boundsWidth)
        let predicted: CGFloat = base - drawerWidth * clamped
        return max(120, min(boundsWidth, predicted))
    }

    /// 書いた線 `inkBounds` が `effectiveWidth × boundsHeight` に収まる倍率を返す(最大 1.0)。
    static func zoom(
        for inkBounds: CGRect,
        home: CGPoint,
        effectiveWidth: CGFloat,
        boundsHeight: CGFloat,
        minimumZoom: CGFloat,
        edge: CGFloat = 32
    ) -> CGFloat {
        guard !inkBounds.isNull, !inkBounds.isEmpty, effectiveWidth > 0, boundsHeight > 0 else { return 1 }
        let needed: CGFloat = min(
            1,
            effectiveWidth / max(1, inkBounds.maxX - home.x + edge),
            boundsHeight / max(1, inkBounds.maxY - home.y + edge)
        )
        return max(minimumZoom, needed)
    }
}
