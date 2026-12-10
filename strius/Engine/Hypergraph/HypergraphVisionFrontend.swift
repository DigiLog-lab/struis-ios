import CoreGraphics
import Foundation
import ImageIO
import Vision

/// 完全画像入力の2D空間構造フロントエンド。
/// スマホ撮影の紙ノート写真（照明ムラ・横罫線・二重打ち消し線つき）と画面手書き画像 (`timeline-ink-*`) の両方を
/// 単一のパイプラインで前処理・構造抽出し、ピクセル座標接地済みの数式ラティスまたは教材文書構造へ変換する。
nonisolated enum HypergraphVisionFrontend {
    struct AnswerImageExtraction: Sendable {
        var readable: Bool
        var imageSize: CGSize
        var lines: [RecognizedMathLine]
        var struckOutRegions: [CGRect]
        var transcript: String
        var learnerAnswer: String
    }

    struct CleanedCanvas {
        var cgImage: CGImage
        var width: Int
        var height: Int
        var inkMask: [UInt8]          // 1 = 有効なインク, 0 = 背景または除去済み罫線・打ち消し線
        var struckRegions: [CGRect]   // ピクセル座標 (左上原点)
        var inkPixelCount: Int
    }

    // MARK: - 画像ロード（EXIF向き正規化つき）

    static func loadCGImage(from url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    // MARK: - Stage 1: 照明ムラ補正・ノート横罫線除去・打ち消し線（取消領域）分離

    static func preprocessNotebookImage(_ source: CGImage) -> CleanedCanvas? {
        let width = source.width
        let height = source.height
        guard width >= 16, height >= 16 else { return nil }
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))

        // グレースケール輝度抽出
        var gray = [UInt8](repeating: 255, count: width * height)
        for i in 0..<(width * height) {
            let r = Int(rgba[i * 4])
            let g = Int(rgba[i * 4 + 1])
            let b = Int(rgba[i * 4 + 2])
            gray[i] = UInt8((r * 77 + g * 150 + b * 29) >> 8)
        }

        // タイル単位の局所背景輝度推定（スマホ撮影時の影・照明グラデーション除去）
        let tile = max(24, min(width, height) / 16)
        let gw = (width + tile - 1) / tile
        let gh = (height + tile - 1) / tile
        var bgGrid = [UInt8](repeating: 240, count: gw * gh)
        for ty in 0..<gh {
            for tx in 0..<gw {
                let x0 = tx * tile, x1 = min(width, x0 + tile)
                let y0 = ty * tile, y1 = min(height, y0 + tile)
                var hist = [Int](repeating: 0, count: 256)
                var count = 0
                var y = y0
                while y < y1 {
                    var x = x0
                    while x < x1 {
                        hist[Int(gray[y * width + x])] += 1
                        count += 1
                        x += 2
                    }
                    y += 2
                }
                // 上位80%タイル輝度を紙地とみなす
                let target = Int(Double(count) * 0.80)
                var acc = 0
                var bgVal = 240
                for v in 0..<256 {
                    acc += hist[v]
                    if acc >= target { bgVal = v; break }
                }
                bgGrid[ty * gw + tx] = UInt8(max(80, bgVal))
            }
        }

        // 適応二値化で前景インクマスク生成（淡い水色/グレー罫線も薄いコントラストとして分離）
        var ink = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let ty = min(gh - 1, y / tile)
            for x in 0..<width {
                let tx = min(gw - 1, x / tile)
                let bg = Int(bgGrid[ty * gw + tx])
                let lum = Int(gray[y * width + x])
                // 赤・青の薄いノート罫線や影に強いコントラスト閾値
                let delta = bg - lum
                let threshold = max(26, bg / 6)
                if delta >= threshold {
                    ink[y * width + x] = 1
                }
            }
        }

        // 横罫線除去：画面幅の 52% 以上にわたって連続・準連続する細い水平線（厚さ <= 4px）を検出し、
        // 上下に文字ストロークが貫通していない画素だけを消去する。
        var ruledRows = [Bool](repeating: false, count: height)
        for y in 2..<(height - 2) {
            var rowInk = 0
            for x in 0..<width where ink[y * width + x] == 1 { rowInk += 1 }
            if Double(rowInk) >= Double(width) * 0.52 {
                ruledRows[y] = true
            }
        }
        for y in 3..<(height - 3) where ruledRows[y] {
            // 厚すぎる帯（> 6px）は罫線ではないので保護
            let bandThickness = ((-3)...3).filter { ruledRows[y + $0] }.count
            guard bandThickness <= 5 else { continue }
            for x in 0..<width where ink[y * width + x] == 1 {
                let hasAbove = ink[(y - 3) * width + x] == 1 || ink[(y - 4 >= 0 ? y - 4 : 0) * width + x] == 1
                let hasBelow = ink[(y + 3) * width + x] == 1 || ink[(y + 4 < height ? y + 4 : height - 1) * width + x] == 1
                if !(hasAbove && hasBelow) {
                    ink[y * width + x] = 0
                }
            }
        }

        // 打ち消し線（二重水平取り消し線 / 塗り潰し取消領域）の検出とマスク分離
        let struckRegions = detectStrikeThroughRegions(ink: &ink, width: width, height: height)

        // クリーン白地＋高コントラスト黒インク画像を再合成（Vision認識精度を最大化）
        var outRGBA = [UInt8](repeating: 255, count: width * height * 4)
        var totalInk = 0
        for i in 0..<(width * height) {
            if ink[i] == 1 {
                totalInk += 1
                outRGBA[i * 4] = 15
                outRGBA[i * 4 + 1] = 18
                outRGBA[i * 4 + 2] = 24
                outRGBA[i * 4 + 3] = 255
            }
        }
        guard let outCtx = CGContext(
            data: &outRGBA, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cleanedImage = outCtx.makeImage() else { return nil }

        return CleanedCanvas(
            cgImage: cleanedImage, width: width, height: height,
            inkMask: ink, struckRegions: struckRegions, inkPixelCount: totalInk
        )
    }

    /// 行バンド内で文字群の中央部を横断する二重打ち消し線（または太い横抹消線）を検出し消去する。
    private static func detectStrikeThroughRegions(ink: inout [UInt8], width: Int, height: Int) -> [CGRect] {
        // まず行方向プロジェクションで行バンドを抽出
        var rowCounts = [Int](repeating: 0, count: height)
        for y in 0..<height {
            var c = 0
            for x in 0..<width where ink[y * width + x] == 1 { c += 1 }
            rowCounts[y] = c
        }
        var rowBands: [(y0: Int, y1: Int)] = []
        var inBand = false
        var startY = 0
        for y in 0..<height {
            if rowCounts[y] >= 3 {
                if !inBand { inBand = true; startY = y }
            } else if inBand {
                if y - startY >= 10 { rowBands.append((startY, y - 1)) }
                inBand = false
            }
        }
        if inBand && height - startY >= 10 { rowBands.append((startY, height - 1)) }

        var struck: [CGRect] = []
        for band in rowBands {
            let bh = band.y1 - band.y0 + 1
            guard bh >= 14 else { continue }
            // 横方向の列クラスタ（単語/式ブロック）に分割
            var colHasInk = [Bool](repeating: false, count: width)
            for x in 0..<width {
                for y in band.y0...band.y1 where ink[y * width + x] == 1 {
                    colHasInk[x] = true
                    break
                }
            }
            var spans: [(x0: Int, x1: Int)] = []
            var curStart: Int? = nil
            var gap = 0
            let maxGap = max(8, bh / 2)
            for x in 0..<width {
                if colHasInk[x] {
                    if curStart == nil { curStart = x }
                    gap = 0
                } else if let s = curStart {
                    gap += 1
                    if gap > maxGap {
                        let endX = x - gap
                        if endX - s >= 28 { spans.append((s, endX)) }
                        curStart = nil
                    }
                }
            }
            if let s = curStart, width - 1 - gap - s >= 28 {
                spans.append((s, width - 1 - gap))
            }

            for sp in spans {
                let sw = sp.x1 - sp.x0 + 1
                // このスパン内の実際のインク上下端を計測
                var actualY0 = band.y1, actualY1 = band.y0
                for y in band.y0...band.y1 {
                    for x in sp.x0...sp.x1 where ink[y * width + x] == 1 {
                        if y < actualY0 { actualY0 = y }
                        if y > actualY1 { actualY1 = y }
                    }
                }
                let sh = actualY1 - actualY0 + 1
                guard sh >= 14, sw >= max(36, sh) else { continue }

                // 中央帯 (20%..80%) において、スパン幅の 72% 以上を埋める水平横線ピーク（二重打ち消し線＝離散した2本の極大、
                // または単一でも上下に多数の文字縦画を貫通する抹消線）を検出する。分数線との誤認を防ぐため：
                // 「二重平行横線（離れた2つの高密度水平行があり、その上下外側に文字端が存在）」または「3回以上上下貫通する連続抹消線」を条件とする。
                let midY0 = actualY0 + Int(Double(sh) * 0.18)
                let midY1 = actualY0 + Int(Double(sh) * 0.82)
                guard midY1 > midY0 + 3 else { continue }

                var denseRows: [Int] = []
                for y in midY0...midY1 {
                    var cnt = 0
                    for x in sp.x0...sp.x1 where ink[y * width + x] == 1 { cnt += 1 }
                    if Double(cnt) >= Double(sw) * 0.74 {
                        denseRows.append(y)
                    }
                }
                guard !denseRows.isEmpty else { continue }

                // 連続する行を1本の横線クラスタにまとめる
                var lineClusters: [(Int, Int)] = []
                var c0 = denseRows[0], c1 = denseRows[0]
                for y in denseRows.dropFirst() {
                    if y <= c1 + 2 { c1 = y }
                    else { lineClusters.append((c0, c1)); c0 = y; c1 = y }
                }
                lineClusters.append((c0, c1))

                // 分数との違い：分数は横線の「真上」と「真下」に分離した分子・分母があり、横線を縦に貫通するストロークがほぼゼロ。
                // 打ち消し線は文字の上から線を引くため、横線の直上(y-2)と直下(y+2)の両方にインクがある「貫通列」が多数存在する！
                var maxCrossings = 0
                for cl in lineClusters {
                    var crossings = 0
                    let aboveY = max(actualY0, cl.0 - 3)
                    let belowY = min(actualY1, cl.1 + 3)
                    for x in sp.x0...sp.x1 {
                        if ink[aboveY * width + x] == 1 && ink[belowY * width + x] == 1 {
                            crossings += 1
                        }
                    }
                    if crossings > maxCrossings { maxCrossings = crossings }
                }

                let isDoubleStrike = lineClusters.count >= 2 && maxCrossings >= max(4, sw / 18)
                let isHeavySingleStrike = lineClusters.count == 1 && maxCrossings >= max(8, sw / 8)
                if isDoubleStrike || isHeavySingleStrike {
                    let rect = CGRect(x: sp.x0, y: actualY0, width: sw, height: sh)
                    struck.append(rect)
                    for y in actualY0...actualY1 {
                        for x in sp.x0...sp.x1 {
                            ink[y * width + x] = 0
                        }
                    }
                }
            }
        }
        return struck
    }

    // MARK: - Stage 2: 2D数式・行ラティス抽出（答案画像読み取り）

    static func extractAnswer(from imageURL: URL) -> AnswerImageExtraction {
        guard let source = loadCGImage(from: imageURL),
              let canvas = preprocessNotebookImage(source) else {
            return AnswerImageExtraction(readable: false, imageSize: .zero, lines: [], struckOutRegions: [], transcript: "", learnerAnswer: "")
        }
        return extractAnswer(from: canvas)
    }

    static func extractAnswer(from canvas: CleanedCanvas) -> AnswerImageExtraction {
        let size = CGSize(width: canvas.width, height: canvas.height)
        // 白紙判定（有効インク画素が極端に少ない）
        if canvas.inkPixelCount < 25 {
            return AnswerImageExtraction(readable: false, imageSize: size, lines: [], struckOutRegions: canvas.struckRegions, transcript: "", learnerAnswer: "")
        }

        let observations = recognizeTextObservations(in: canvas.cgImage, languageCorrection: false)
        guard !observations.isEmpty else {
            return AnswerImageExtraction(readable: false, imageSize: size, lines: [], struckOutRegions: canvas.struckRegions, transcript: "", learnerAnswer: "")
        }

        // Vision座標（左下原点 0..1）→ 画像ピクセル座標（左上原点）へ変換
        struct RawBox {
            var text: String
            var alts: [String]
            var confidence: Double
            var rect: CGRect
            var tokens: [TokenSpan]
        }

        var boxes: [RawBox] = []
        for obs in observations {
            let candidates = obs.topCandidates(3)
            guard let top = candidates.first else { continue }
            let raw = normalizeMathOCR(top.string)
            guard !raw.isEmpty else { continue }
            let rect = pixelRect(fromNormalized: obs.boundingBox, width: canvas.width, height: canvas.height)
            // 打ち消し線領域と50%以上重なる残存ボックスは除外
            let struckOverlap = canvas.struckRegions.contains { sr in
                let inter = sr.intersection(rect)
                return !inter.isNull && (inter.width * inter.height) >= 0.5 * (rect.width * rect.height)
            }
            if struckOverlap { continue }

            let alts = candidates.dropFirst().map { normalizeMathOCR($0.string) }.filter { !$0.isEmpty && $0 != raw }
            let tokens = extractTokenSpans(from: top, fullText: raw, fullRect: rect, width: canvas.width, height: canvas.height)
            boxes.append(RawBox(text: raw, alts: alts, confidence: Double(top.confidence), rect: rect, tokens: tokens))
        }

        guard !boxes.isEmpty else {
            return AnswerImageExtraction(readable: false, imageSize: size, lines: [], struckOutRegions: canvas.struckRegions, transcript: "", learnerAnswer: "")
        }

        // 2D空間分数結合：水平位置が重なり、間に水平分数線インクが存在する上下2ボックスを `\frac{上}{下}` に統合
        var mergedBoxes: [RawBox] = []
        var consumed = Set<Int>()
        let ySortedIndices = boxes.indices.sorted { boxes[$0].rect.midY < boxes[$1].rect.midY }
        for idxPos in 0..<ySortedIndices.count {
            let i = ySortedIndices[idxPos]
            if consumed.contains(i) { continue }
            let upper = boxes[i]
            var paired: Int? = nil
            for nextPos in (idxPos + 1)..<ySortedIndices.count {
                let j = ySortedIndices[nextPos]
                if consumed.contains(j) { continue }
                let lower = boxes[j]
                let xOverlap = min(upper.rect.maxX, lower.rect.maxX) - max(upper.rect.minX, lower.rect.minX)
                let minW = min(upper.rect.width, lower.rect.width)
                let vGap = lower.rect.minY - upper.rect.maxY
                if xOverlap >= max(6.0, minW * 0.45), vGap >= -4, vGap <= max(upper.rect.height, lower.rect.height) * 1.35 {
                    if hasFractionBarBetween(upper: upper.rect, lower: lower.rect, canvas: canvas) {
                        paired = j
                        break
                    }
                }
            }
            if let j = paired {
                consumed.insert(i)
                consumed.insert(j)
                let lower = boxes[j]
                let fracText = "\\frac{\(upper.text)}{\(lower.text)}"
                let unionRect = upper.rect.union(lower.rect)
                mergedBoxes.append(RawBox(
                    text: fracText, alts: [], confidence: min(upper.confidence, lower.confidence),
                    rect: unionRect, tokens: upper.tokens + lower.tokens
                ))
            } else {
                mergedBoxes.append(upper)
            }
        }

        // 同じ行（y中心が近いボックス）を左から右へ連結（上付き指数も検出）
        let rowSorted = mergedBoxes.sorted { $0.rect.midY < $1.rect.midY }
        var rowGroups: [[RawBox]] = []
        for b in rowSorted {
            if let gIdx = rowGroups.indices.last,
               let ref = rowGroups[gIdx].first,
               abs(b.rect.midY - ref.rect.midY) <= max(ref.rect.height, b.rect.height) * 0.65 {
                rowGroups[gIdx].append(b)
            } else {
                rowGroups.append([b])
            }
        }

        var mathLines: [RecognizedMathLine] = []
        for (lineIdx, group) in rowGroups.enumerated() {
            let lr = group.sorted { $0.rect.minX < $1.rect.minX }
            var combined = ""
            var allTokens: [TokenSpan] = []
            var unionBox = CGRect.null
            var prevBox: RawBox? = nil
            for item in lr {
                // 直前ボックスの右上かつ高さ70%以下なら指数（上付き `^`）として接続
                if let prev = prevBox,
                   item.rect.height <= prev.rect.height * 0.72,
                   item.rect.midY < prev.rect.midY - prev.rect.height * 0.12,
                   item.rect.minX - prev.rect.maxX <= prev.rect.height * 0.8,
                   item.text.allSatisfy({ $0.isNumber || $0.isLetter || $0 == "-" || $0 == "+" }) {
                    combined += "^{\(item.text)}"
                } else {
                    if !combined.isEmpty { combined += " " }
                    combined += item.text
                }
                allTokens.append(contentsOf: item.tokens)
                unionBox = unionBox.isNull ? item.rect : unionBox.union(item.rect)
                prevBox = item
            }
            let alts = generateVisualConfusionAlternatives(for: combined, boxAlts: lr.flatMap(\.alts))
            mathLines.append(RecognizedMathLine(
                lineIndex: lineIdx,
                rawText: combined,
                bbox: unionBox.isNull ? .zero : unionBox,
                tokens: allTokens,
                alternatives: alts
            ))
        }

        let transcript = mathLines.map(\.rawText).joined(separator: "\n")
        let lastRaw = mathLines.last?.rawText ?? ""
        let learnerAnswer = extractFinalAnswerText(from: lastRaw)
        let avgConf = boxes.map(\.confidence).reduce(0, +) / Double(max(1, boxes.count))
        let readable = !learnerAnswer.isEmpty && !learnerAnswer.contains("?") && avgConf >= 0.20

        return AnswerImageExtraction(
            readable: readable,
            imageSize: size,
            lines: mathLines,
            struckOutRegions: canvas.struckRegions,
            transcript: transcript,
            learnerAnswer: learnerAnswer
        )
    }

    // MARK: - Stage 3: 範囲表・教科書目次・大学シラバス・講義スライド画像読取 (1〜8枚)

    static func extractMaterialMetadata(imageURLs: [URL], grade: String, catalogUnits: [String], today: String) -> [String: Any] {
        var allLines: [String] = []
        for url in imageURLs {
            guard let cg = loadCGImage(from: url) else { continue }
            let obs = recognizeTextObservations(in: cg, languageCorrection: true)
            let sorted = obs.sorted { a, b in
                if abs(a.boundingBox.midY - b.boundingBox.midY) > 0.025 {
                    return a.boundingBox.midY > b.boundingBox.midY
                }
                return a.boundingBox.minX < b.boundingBox.minX
            }
            for o in sorted {
                if let s = o.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                    allLines.append(s)
                }
            }
        }

        let fullText = allLines.joined(separator: "\n")
        guard fullText.count >= 4 else {
            return [
                "readable": false, "kind": "other", "subject": "", "unit": "", "course": "",
                "pages": "", "workbook_pages": "", "test_date": "", "lectures": [[String: Any]](),
                "latest_lecture": 0, "words": [String](),
            ]
        }

        let isUniv = grade.contains("大学") || fullText.contains("シラバス") || fullText.contains("講義") || fullText.contains("線形代数") || fullText.contains("解析学") || fullText.contains("微分方程式")
        let kind: String = {
            if fullText.contains("シラバス") || fullText.contains("授業計画") { return "syllabus" }
            if fullText.contains("範囲") || fullText.contains("定期考査") || fullText.contains("中間") || fullText.contains("期末") { return "range_sheet" }
            if fullText.contains("小テスト") || fullText.contains("Quiz") { return "quiz" }
            if fullText.contains("第") && fullText.contains("回") && isUniv { return "slides" }
            if fullText.contains("目次") || fullText.contains("章") || fullText.contains("節") { return "textbook" }
            return "other"
        }()

        // 科目名抽出
        let knownSubjects = ["数学Ⅰ", "数学Ⅱ", "数学Ⅲ", "数学A", "数学B", "数学C", "数学", "線形代数Ⅱ", "線形代数Ⅰ", "線形代数", "微分積分学", "微分積分", "解析学", "常微分方程式", "複素解析", "フーリエ解析", "物理基礎", "物理", "化学基礎", "化学"]
        let normalizedFull = UnitCatalog.normalize(fullText)
        let subject = knownSubjects.first { normalizedFull.contains(UnitCatalog.normalize($0)) } ?? (isUniv ? "大学数学" : "数学")

        // 単元名または大学講義名抽出
        var matchedUnit = ""
        if !isUniv {
            let candidates = catalogUnits.isEmpty ? UnitCatalog.units.map(\.name) : catalogUnits
            matchedUnit = candidates.first { normalizedFull.contains(UnitCatalog.normalize($0)) }
                ?? UnitCatalog.units.first { u in ([u.name] + u.aliases).contains { normalizedFull.contains(UnitCatalog.normalize($0)) } }?.name
                ?? ""
        }
        let course = isUniv ? (allLines.first { $0.contains("論") || $0.contains("学") || $0.contains("代数") || $0.contains("解析") || $0.contains("演習") } ?? subject) : ""

        // ページ範囲 (p.62〜p.96 / P62-96)
        var pages = ""
        var workbookPages = ""
        let pageRegex = try? NSRegularExpression(pattern: #"[pP]\.?\s*(\d+)\s*[〜~\-－ー]\s*[pP]?\.?\s*(\d+)"#)
        for line in allLines {
            let ns = line as NSString
            if let m = pageRegex?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let p1 = ns.substring(with: m.range(at: 1))
                let p2 = ns.substring(with: m.range(at: 2))
                let formatted = "p.\(p1)〜p.\(p2)"
                if line.contains("ワーク") || line.contains("問題集") || line.contains("チャート") || line.contains("アクション") || line.contains("フォーカス") {
                    let prefix = line.components(separatedBy: CharacterSet(charactersIn: "pP")).first?.trimmingCharacters(in: .whitespaces) ?? "ワーク"
                    workbookPages = "\(prefix) \(formatted)".trimmingCharacters(in: .whitespaces)
                } else if pages.isEmpty {
                    pages = formatted
                }
            }
        }

        // 講義回抽出 (第1回 〇〇)
        var lectures: [[String: Any]] = []
        var latestLecture = 0
        let lecRegex = try? NSRegularExpression(pattern: #"第\s*(\d+)\s*回[\s:：・\-]*(.*)"#)
        for line in allLines {
            let ns = line as NSString
            if let m = lecRegex?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
               let num = Int(ns.substring(with: m.range(at: 1))) {
                let title = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty {
                    lectures.append(["number": num, "title": title])
                }
                if kind == "slides" || kind == "quiz" {
                    latestLecture = max(latestLecture, num)
                }
            }
        }

        // テスト日付抽出 (MM月DD日 / MM/DD)
        var testDate = ""
        let dateChips = UnitCreationDecomposer.dates(fullText, answerIndex: 0, isTestAnswer: false)
        if let firstChip = dateChips.first {
            let parts = firstChip.label.split(separator: "/").compactMap { Int($0) }
            if parts.count == 2 {
                let todayYear = Int(today.prefix(4)) ?? 2026
                let candidate = String(format: "%04d-%02d-%02d", todayYear, parts[0], parts[1])
                testDate = candidate >= today ? candidate : String(format: "%04d-%02d-%02d", todayYear + 1, parts[0], parts[1])
            }
        }

        // 重要語抽出
        let allKeywords = UnitCatalog.units.flatMap { [$0.name] + $0.subunits + $0.aliases }
            + ["線形写像", "表現行列", "固有値", "固有ベクトル", "対角化", "ジョルダン標準形", "内積", "偏微分", "重積分", "フーリエ級数", "ラプラス変換", "留数定理", "微分係数", "導関数", "定積分"]
        var words: [String] = []
        for kw in allKeywords where kw.count >= 2 && fullText.contains(kw) {
            if !words.contains(kw) { words.append(kw) }
            if words.count >= 5 { break }
        }

        return [
            "readable": true,
            "kind": kind,
            "subject": subject,
            "unit": matchedUnit,
            "course": course,
            "pages": pages,
            "workbook_pages": workbookPages,
            "test_date": testDate,
            "lectures": lectures,
            "latest_lecture": latestLecture,
            "words": words,
        ]
    }

    /// 撮り足し資料 (`materialAttach`) の画像から既存小単元への `ref` 割り当てと新規講義小単元を抽出する。
    static func extractMaterialAttachment(imageURLs: [URL], isCourse: Bool, subunits: [[String: Any]]) -> [String: Any] {
        let meta = extractMaterialMetadata(imageURLs: imageURLs, grade: isCourse ? "大学生・それ以外" : "高2", catalogUnits: [], today: "2026-12-09")
        guard (meta["readable"] as? Bool) == true else {
            return ["readable": false, "assignments": [[String: Any]](), "new_subunits": [[String: Any]]()]
        }
        let pages = meta["pages"] as? String ?? ""
        let lectures = meta["lectures"] as? [[String: Any]] ?? []
        let words = meta["words"] as? [String] ?? []

        var assignments: [[String: Any]] = []
        var newSubunits: [[String: Any]] = []

        if isCourse && !lectures.isEmpty {
            for lec in lectures {
                let num = lec["number"] as? Int ?? 1
                let title = lec["title"] as? String ?? ""
                let refTag = "第\(num)回"
                if let match = subunits.first(where: { sub in
                    let st = (sub["title"] as? String) ?? ""
                    return !st.isEmpty && (title.contains(st) || st.contains(title))
                }), let subID = match["id"] as? String {
                    let existingRef = (match["ref"] as? String) ?? ""
                    let merged = existingRef.isEmpty || existingRef == refTag ? refTag : "\(existingRef), \(refTag)"
                    assignments.append(["subunit_id": subID, "ref": String(merged.prefix(15))])
                } else if !title.isEmpty {
                    newSubunits.append([
                        "title": title,
                        "outcome": "\(title)の基本問題を解ける",
                        "n": 5,
                        "scoring_unit": "1問ごとに正誤",
                        "ref": refTag,
                    ])
                }
            }
        } else if !pages.isEmpty {
            // キーワード一致する小単元、または最初の未割当小単元にページ範囲を付与
            let matched = subunits.filter { sub in
                let st = (sub["title"] as? String) ?? ""
                return words.contains { !st.isEmpty && (st.contains($0) || $0.contains(st)) }
            }
            let targets = matched.isEmpty ? Array(subunits.prefix(1)) : matched
            for sub in targets {
                guard let subID = sub["id"] as? String else { continue }
                let existingRef = (sub["ref"] as? String) ?? ""
                let shortPages = pages.replacingOccurrences(of: "〜p.", with: "〜")
                let merged = existingRef.isEmpty ? shortPages : "\(existingRef), \(shortPages)"
                assignments.append(["subunit_id": subID, "ref": String(merged.prefix(15))])
            }
        }

        return [
            "readable": true,
            "assignments": assignments,
            "new_subunits": isCourse ? newSubunits : [],
        ]
    }

    // MARK: - Vision & 幾何ユーティリティ

    private static func recognizeTextObservations(in cgImage: CGImage, languageCorrection: Bool) -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = languageCorrection
        request.recognitionLanguages = languageCorrection ? ["ja-JP", "en-US"] : ["en-US", "ja-JP"]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        return request.results ?? []
    }

    private static func pixelRect(fromNormalized box: CGRect, width: Int, height: Int) -> CGRect {
        let w = Double(width), h = Double(height)
        return CGRect(
            x: box.minX * w,
            y: (1.0 - box.maxY) * h,
            width: box.width * w,
            height: box.height * h
        )
    }

    private static func extractTokenSpans(from candidate: VNRecognizedText, fullText: String, fullRect: CGRect, width: Int, height: Int) -> [TokenSpan] {
        // 演算子・数値・識別子単位に分割し、Vision の文字単位 boundingBox(for:) または比例分割で各トークンの正確なピクセル矩形を取得
        var spans: [TokenSpan] = []
        let raw = candidate.string
        let pattern = try? NSRegularExpression(pattern: #"[A-Za-z]+|\d+(?:\.\d+)?|[+\-−=*/^()]"#)
        let ns = raw as NSString
        let matches = pattern?.matches(in: raw, range: NSRange(location: 0, length: ns.length)) ?? []
        if matches.isEmpty {
            return [TokenSpan(text: fullText, bbox: fullRect, confidence: Double(candidate.confidence))]
        }
        for m in matches {
            guard let swiftRange = Range(m.range, in: raw) else { continue }
            let tokenStr = normalizeMathOCR(String(raw[swiftRange]))
            let rect: CGRect
            if let obsBox = try? candidate.boundingBox(for: swiftRange), obsBox.boundingBox.width > 0 {
                rect = pixelRect(fromNormalized: obsBox.boundingBox, width: width, height: height)
            } else {
                let frac0 = Double(m.range.location) / Double(max(1, ns.length))
                let fracW = Double(max(1, m.range.length)) / Double(max(1, ns.length))
                rect = CGRect(
                    x: fullRect.minX + fullRect.width * frac0,
                    y: fullRect.minY,
                    width: max(8, fullRect.width * fracW),
                    height: fullRect.height
                )
            }
            spans.append(TokenSpan(text: tokenStr, bbox: rect, confidence: Double(candidate.confidence)))
        }
        return spans
    }

    private static func hasFractionBarBetween(upper: CGRect, lower: CGRect, canvas: CleanedCanvas) -> Bool {
        let x0 = max(0, Int(min(upper.minX, lower.minX)))
        let x1 = min(canvas.width - 1, Int(max(upper.maxX, lower.maxX)))
        let y0 = max(0, Int(upper.maxY - 3))
        let y1 = min(canvas.height - 1, Int(lower.minY + 3))
        guard x1 > x0 + 6, y1 >= y0 else { return false }
        let spanW = x1 - x0 + 1
        for y in y0...y1 {
            var count = 0
            for x in x0...x1 where canvas.inkMask[y * canvas.width + x] == 1 { count += 1 }
            if Double(count) >= Double(spanW) * 0.55 { return true }
        }
        return false
    }

    static func normalizeMathOCR(_ input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let replacements: [(String, String)] = [
            ("−", "-"), ("–", "-"), ("—", "-"), ("ー", "-"),
            ("＋", "+"), ("＝", "="), ("×", "*"), ("÷", "/"),
            ("（", "("), ("）", ")"), ("，", ","),
            ("²", "^2"), ("³", "^3"), ("π", "\\pi"),
        ]
        for (from, to) in replacements {
            s = s.replacingOccurrences(of: from, with: to)
        }
        return s
    }

    private static func generateVisualConfusionAlternatives(for text: String, boxAlts: [String]) -> [String] {
        var alts: [String] = boxAlts
        // 手書き数式で頻出する視覚的曖昧ペア（トップダウン代数整合ソルバでのみ採用される）
        let swaps: [(String, String)] = [("z", "2"), ("2", "z"), ("l", "1"), ("I", "1"), ("O", "0"), ("S", "5")]
        for (a, b) in swaps where text.contains(a) {
            let candidate = text.replacingOccurrences(of: a, with: b)
            if !alts.contains(candidate) { alts.append(candidate) }
        }
        return Array(alts.prefix(4))
    }

    private static func extractFinalAnswerText(from lastLine: String) -> String {
        var s = lastLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("=") {
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        for prefix in ["答え", "答", "よって", "ゆえに", "したがって"] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":：")))
            }
        }
        return s
    }
}
