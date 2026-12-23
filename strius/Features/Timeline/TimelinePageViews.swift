import SwiftUI
import UIKit

// ページ単位の撮影(iPhone、2026-12-14)の画面の部品。
// - 右下の列: 質問・あとで(促しの輪)・ページの器(⑸ で銅色の「撮る」に変わる)。
// - このページの結果(全画面)・解き方のステップ(全画面)・戻った時のウォームアップ(シートと左下の小さなカプセル)。
// 動きは 1 つずつ。「視差効果を減らす」の時は動きを全部止める。ゲームの要素(点数・効果音・紙吹雪)は入れない。

// MARK: - ページの器

/// 区切りの玉と同じ重ね方の、52pt の器。後ろから: 液体 → 落ちるしずく → 透明なガラス。押せない。
struct TimelinePageVessel: View {
    /// 今の番号(1...5)。液体は ⑴ で 0.2、⑸ で 1.0。
    let number: Int
    var reviewLevel: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownLevel: Double = 0
    @State private var dropY: CGFloat = -40
    @State private var isDropShown = false
    @State private var dropTrigger = 0

    static let diameter: CGFloat = TimelineLayout.buttonDiameter

    var body: some View {
        VStack(spacing: 6) {
            // 透明なガラスを液体の上に重ねると、52pt では液体がほとんど見えなかった(2026-12-14 の Dev Box の画面)。
            // ガラスを後ろに置き、液体としずくをその上に描く。
            ZStack {
                Color.clear.glassEffect(Glass.clear.interactive(), in: Circle())
                TimelineGoalLiquid(level: reviewLevel ?? shownLevel, amplitude: 1.5)
                    .fill(Theme.accentColor.opacity(TimelineDropSwatch.liquidOpacity))
                    .clipShape(Circle())
                Circle()
                    .fill(Theme.accentColor.opacity(TimelineDropSwatch.liquidOpacity))
                    .frame(width: 9, height: 9)
                    .offset(y: dropY)
                    .opacity(isDropShown ? 1 : 0)
                Circle().strokeBorder(Theme.accentColor.opacity(0.35), lineWidth: 1)
            }
            .frame(width: Self.diameter, height: Self.diameter)
            Text("\(number) / \(TimelinePageRules.size)")
                .font(Typography.sans(size: 12, weight: .bold))
                .foregroundStyle(Theme.secondaryText)
                .monospacedDigit()
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.4), trigger: dropTrigger)
        .onAppear { shownLevel = TimelinePageRules.level(number: number) }
        .onChange(of: number) { old, new in
            let target = TimelinePageRules.level(number: new)
            guard reviewLevel == nil, new > old, !reduceMotion else {
                isDropShown = false
                shownLevel = target
                return
            }
            // しずくが上から落ち(0.5 秒)、水面に届いたら液体がバネで満ちる。
            dropY = -Self.diameter / 2 - 6
            isDropShown = true
            withAnimation(.easeIn(duration: 0.5)) { dropY = Self.diameter / 2 - Self.diameter * target + 6 }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                guard isDropShown else { return }
                isDropShown = false
                dropTrigger += 1
                withAnimation(.spring(response: 1.0, dampingFraction: 0.7)) { shownLevel = target }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("このページは全\(TimelinePageRules.size)問、現在\(number)問目")
        .accessibilityValue(reviewLevel.map { level in
            let percent = Int((100 * level / TimelineGoalResultScreen.fullLevel).rounded())
            return Text("復習の水位、\(percent)パーセント")
        } ?? Text(""))
        .accessibilityIdentifier("timeline-page-vessel")
    }
}

/// 「あとで」(今の「飛ばす」の場所)。考えている時間が長くなったら、円の外側に銅色の輪を出す(文字・音は出さない)。
struct TimelineLaterButton: View {
    let showsNudge: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineActionButton(symbol: TimelineSymbol.skip, label: "あとで", identifier: "timeline-later", action: action)
            .overlay(alignment: .top) {
                Circle()
                    .strokeBorder(Theme.accentColor, lineWidth: 2.5)
                    .frame(width: TimelineLayout.buttonDiameter + 10, height: TimelineLayout.buttonDiameter + 10)
                    .offset(y: -5)
                    .opacity(showsNudge ? 1 : 0)
                    .scaleEffect(showsNudge || reduceMotion ? 1 : 0.9)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: showsNudge)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .accessibilityIdentifier(showsNudge ? "timeline-later-nudged" : "timeline-later")
    }
}

// MARK: - 採点中のページ

/// 採点中に、問題の代わりに出す撮ったページの縮小。
struct TimelineCapturedPageView: View {
    let capturePath: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("撮ったページ").font(Typography.caption).foregroundStyle(Theme.secondaryText)
            if let image = capturePath.flatMap({ UIImage(contentsOfFile: StruisPaths.captures.appendingPathComponent($0).path) }) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .frame(maxWidth: 260, maxHeight: 360, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline-captured-page")
    }
}

// MARK: - このページの結果

/// このページの結果(全画面)。地は平らに描き、ガラスは下の「次へ」だけ。
struct TimelinePageResultScreen: View {
    let rows: [TimelinePageRow]
    let onOpen: (TimelinePageRow) -> Void
    let onShortcut: (TimelinePageRow) -> Void
    let onNext: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownRows = 0
    @State private var didTapNext = false

    private var answered: [TimelinePageRow] { rows.filter { !$0.postponed } }
    private var correctCount: Int { rows.filter { $0.attempt?.verdict == "correct" }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("このページ").font(Typography.caption).foregroundStyle(Theme.secondaryText)
                Text("\(answered.count)問のうち \(correctCount)問正解")
                    .font(Typography.sans(size: 30, weight: .bold))
                    .foregroundStyle(Theme.primaryText)
                    .monospacedDigit()
                    .accessibilityIdentifier("timeline-page-score")
                // 5 問の判定を色の帯で一目に(行が上から出るのに合わせて左から色が付く)。前は数字と行の文字だけで、
                // のっぺりして見えた(2026-12-16)。
                HStack(spacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        Capsule()
                            .fill(index < shownRows ? tone(row) : Theme.hairline)
                            .frame(height: 8)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: shownRows)
                    }
                }
                .padding(.top, 10)
                .accessibilityHidden(true)
            }
            .padding(.top, 28)
            .padding(.bottom, 20)
            ScrollView {
                GlassEffectContainer(spacing: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        rowView(row, shown: index < shownRows)
                            .opacity(index < shownRows ? 1 : 0)
                            .offset(y: index < shownRows ? 0 : 12)
                    }
                    let shortcuts = rows.filter(\.offersShortcut)
                    if !shortcuts.isEmpty {
                        VStack(spacing: 10) {
                            ForEach(shortcuts) { row in shortcutEntry(row) }
                        }
                        .padding(.top, 22)
                        .opacity(shownRows >= rows.count ? 1 : 0)
                    }
                }
                }
                // カードの影が切れないよう、スクロールの範囲を画面の端まで広げて中で余白を取る(範囲の縁で影が切れて、
                // 灰色の四角が透けていた)。
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
            }
            .padding(.horizontal, -24)
            .scrollBounceBehavior(.basedOnSize)
            nextButton.padding(.top, 12).padding(.bottom, 12)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground.ignoresSafeArea())
        .task {
            guard !reduceMotion else {
                shownRows = rows.count
                return
            }
            // 行を上から 1 つずつ(0.3 秒おき)。
            for index in 0..<rows.count {
                try? await Task.sleep(for: .milliseconds(index == 0 ? 200 : 300))
                withAnimation(.easeOut(duration: 0.35)) { shownRows = index + 1 }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-page-result")
    }

    private func rowTitle(_ row: TimelinePageRow) -> String {
        if let answer = row.attempt?.learnerAnswer.trimmingCharacters(in: .whitespacesAndNewlines), !answer.isEmpty { return answer }
        if !row.card.question.isEmpty { return row.card.question }
        return row.skillName
    }

    private func rowView(_ row: TimelinePageRow, shown: Bool) -> some View {
        Button { if row.attempt?.capturePath != nil || row.postponed { onOpen(row) } } label: {
            // 1 行は「番号・答え・判定の印」だけ。前は番号・印・「正解」の字・答え・矢印を 2 段に詰め、ごちゃついていた
            // (2026-12-16)。正解の時は ○ だけ、そうでない時だけ答えの下に短く理由を出す。面は Liquid Glass。
            HStack(alignment: .center, spacing: 14) {
                Text("\(row.number)")
                    .font(Typography.sans(size: 15, weight: .bold))
                    .foregroundStyle(Theme.tertiaryText)
                    .monospacedDigit()
                    .frame(width: 16, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    // 行の名前は、その問題に自分が書いた答え(読めた時)。前は単元の名前(「平方完成」)で、同じ単元の 5 問が
                    // 同じ文言で並び、どれがどの問題か分からなかった(2026-12-16)。答えが無い時は問い、それも無ければ単元の名前。
                    TimelineRichText(text: rowTitle(row), size: 17, color: Theme.primaryText, plainMath: !(row.attempt?.learnerAnswer ?? "").isEmpty)
                    if let note = verdictNote(row) {
                        Text(note)
                            .font(Typography.sans(size: 13, weight: .bold))
                            .foregroundStyle(tone(row))
                            .opacity(shown ? 1 : 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                verdictMark(row, shown: shown)
            }
            .padding(.vertical, 16)
            .padding(.horizontal, 18)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        // 判定の文字は行が出るまで見えない(不透明度 0)ので、読み上げの文は動きと関係なく決める。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(TimelinePageRules.numeral(row.number)) \(rowTitle(row)) \(verdictWord(row))")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("timeline-page-row-\(row.number)")
    }

    /// 行の右の印: ○・×。あとで・採点できなかった時は印を出さない(理由は答えの下の字で)。
    @ViewBuilder
    private func verdictMark(_ row: TimelinePageRow, shown: Bool) -> some View {
        if !row.postponed, let verdict = row.attempt?.verdict, verdict == "correct" || verdict == "wrong" {
            TimelinePageMark(correct: verdict == "correct", shown: shown, size: 22)
        }
    }

    /// 答えの下の短い理由。正解の時は出さない(○ で足りる)。
    private func verdictNote(_ row: TimelinePageRow) -> String? {
        if row.postponed { return "あとで" }
        switch row.attempt?.verdict {
        case "correct": return nil
        case "wrong": return row.attempt?.grade == "partial" ? "途中に誤り" : "誤答"
        default: return "採点できませんでした"
        }
    }

    /// 行の判定の色: 正解は緑、誤り(途中の誤りも)は赤、あとで・採点できなかったは控えめな灰。
    private func tone(_ row: TimelinePageRow) -> Color {
        switch row.attempt?.verdict {
        case "correct" where !row.postponed: return Theme.growthColor
        case "wrong" where !row.postponed: return Theme.regressColor
        default: return Theme.tertiaryText
        }
    }

    private func verdictWord(_ row: TimelinePageRow) -> String {
        if row.postponed { return "あとで" }
        switch row.attempt?.verdict {
        case "correct": return "正解"
        case "wrong": return row.attempt?.grade == "partial" ? "途中に誤り" : "誤答"
        default: return "採点できませんでした"
        }
    }

    private func shortcutEntry(_ row: TimelinePageRow) -> some View {
        Button { onShortcut(row) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(TimelinePageRules.numeral(row.number)) は短く解けます")
                        .font(Typography.sans(size: 15, weight: .bold)).foregroundStyle(Theme.primaryText)
                    let count = TimelineShortcut(row.card.payload["shortcut"])?.steps.count ?? 0
                    Text("\(count)ステップで見る").font(Typography.caption).foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.primaryText)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .background(Theme.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("timeline-page-shortcut-\(row.number)")
    }

    private var nextButton: some View {
        Button {
            guard !didTapNext else { return }
            didTapNext = true
            onNext()
        } label: {
            Text("次へ").font(Typography.sans(size: 17, weight: .bold)).foregroundStyle(Theme.onAccent).frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(Theme.accentColor)
        .accessibilityIdentifier("timeline-page-next")
    }
}

/// 結果の行の ○ ×。○ は輪を描き(0.5 秒)、× はバネで出る。
struct TimelinePageMark: View {
    let correct: Bool
    let shown: Bool
    var size: CGFloat = 17
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if correct {
                Circle()
                    .trim(from: 0, to: shown ? 1 : 0)
                    .stroke(Theme.growthColor, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: size, height: size)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: shown)
            } else {
                Image(systemName: "xmark").font(.system(size: size, weight: .bold)).foregroundStyle(Theme.regressColor)
                    .scaleEffect(shown ? 1 : 0.4)
                    .opacity(shown ? 1 : 0)
                    .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.55), value: shown)
            }
        }
        .accessibilityLabel(correct ? "正解" : "誤答")
    }
}

// MARK: - 解き方のステップ

/// 解き方のステップ(全画面)。1 ステップ 1 文、式の枠、グラフ。
struct TimelineShortcutScreen: View {
    let card: TimelineCardRecord
    let shortcut: TimelineShortcut
    let source: TimelineShortcutRequest.Source
    let onClose: () -> Void
    let onFinish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0

    private var step: TimelineShortcut.Step { shortcut.steps[min(index, shortcut.steps.count - 1)] }
    private var isLast: Bool { index >= shortcut.steps.count - 1 }
    /// 前のステップで枠を付けて、このステップで外れた部分(消えた奇関数の分など)。
    private var faded: [String] {
        guard index > 0 else { return [] }
        let before = Set(shortcut.steps[..<index].flatMap(\.focus))
        return before.subtracting(step.focus).filter { !shortcut.steps[index...].flatMap(\.focus).contains($0) }.sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.primaryText)
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("閉じる")
                .accessibilityIdentifier("timeline-shortcut-close")
                HStack(spacing: 6) {
                    ForEach(0..<shortcut.steps.count, id: \.self) { item in
                        Capsule()
                            .fill(item == index ? Theme.accentColor : (item < index ? Theme.accentColor.opacity(0.35) : Theme.hairline))
                            .frame(width: item == index ? 28 : 12, height: 5)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(index + 1) / \(shortcut.steps.count) ステップ")
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 10) {
                TimelineMath(latex: TimelineShortcutFocus.latex(card.math, focus: step.focus, faded: faded), size: 24)
                    .frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
                if !step.focus.isEmpty, !TimelineShortcutFocus.canHighlight(card.math, focus: step.focus) {
                    // 式の中に枠を描けない時は、枠を付ける部分だけを式の下に並べる。
                    HStack(spacing: 8) {
                        ForEach(step.focus, id: \.self) { part in
                            TimelineMath(latex: part, size: 18)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Theme.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accentColor, lineWidth: 2))
                        }
                    }
                }
                if isLast, !shortcut.resultMath.isEmpty {
                    TimelineMath(latex: shortcut.resultMath, size: 20)
                        .transition(.opacity)
                }
            }
            if let plot = step.plot {
                TimelineShortcutPlot(plot: plot)
                    .frame(maxWidth: .infinity)
                    .frame(height: 282)
                    .id(index)
                    .transition(.opacity)
            }
            Text(step.text)
                .font(Typography.sans(size: 30, weight: .bold))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .id("text-\(index)")
                .transition(.opacity)
                .accessibilityIdentifier("timeline-shortcut-text")
            Spacer(minLength: 0)
            Button {
                if isLast {
                    onFinish()
                } else if reduceMotion {
                    index += 1
                } else {
                    withAnimation(.easeInOut(duration: 0.35)) { index += 1 }
                }
            } label: {
                Text(isLast ? (source == .result ? "この解き方で1問" : "もう一度解く") : "次へ")
                    .font(Typography.sans(size: 17, weight: .bold)).foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accentColor)
            .accessibilityIdentifier("timeline-shortcut-next")
        }
        .padding(.horizontal, 22)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground.ignoresSafeArea())
        .accessibilityIdentifier("timeline-shortcut")
    }
}

/// 式の中の `focus` の部分に銅色の枠を付ける(KaTeX の `\colorbox`。`TimelineMath.highlighting` と同じ書き方)。
enum TimelineShortcutFocus {
    static func canHighlight(_ latex: String, focus: [String]) -> Bool {
        focus.allSatisfy { !$0.isEmpty && latex.contains($0) }
    }

    /// 枠を付けた式。見つからない部分があれば、元の式のまま(枠は式の下に並べる)。
    static func latex(_ latex: String, focus: [String], faded: [String]) -> String {
        guard canHighlight(latex, focus: focus) else { return latex }
        // 置き換える場所は、元の式の上で重ならないように先に決める。置き換えた後の式で探すと、`-2` の枠の中の
        // `2` をもう一度囲み、上端の `2` に枠が付かなかった(2026-12-14 の Dev Box の画面)。
        var picked: [(Range<String.Index>, String)] = []
        func pick(_ part: String, _ wrap: String) {
            var from = latex.startIndex
            while let range = latex.range(of: part, range: from..<latex.endIndex) {
                if !picked.contains(where: { $0.0.overlaps(range) }) {
                    picked.append((range, wrap))
                    return
                }
                from = latex.index(after: range.lowerBound)
            }
        }
        // 長い部分から順に決める(`-2` の中の `2` のような重なりを先に取る)。
        for part in focus.sorted(by: { $0.count > $1.count }) {
            pick(part, "\\colorbox{#EBD3BC}{$\\color{#1F1A17}{" + part + "}$}")
        }
        for part in faded where !focus.contains(part) {
            pick(part, "\\color{#C9C2BC}{" + part + "}")
        }
        guard !picked.isEmpty else { return latex }
        var result = latex
        for (range, wrap) in picked.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            result.replaceSubrange(range, with: wrap)
        }
        return "$$" + result + "$$"
    }
}

/// 解き方のステップのグラフ。`TimelineFunctionPlot` を広げて、範囲の帯・面積の塗り・面積の中の文字・目盛りを描く。
struct TimelineShortcutPlot: View {
    let plot: TimelineShortcut.Plot

    var body: some View {
        Canvas { context, size in
            let xRange = plot.xRange, yRange = plot.yRange
            let width = xRange.upperBound - xRange.lowerBound, height = yRange.upperBound - yRange.lowerBound
            func map(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: (x - xRange.lowerBound) / width * size.width,
                        y: size.height - (min(max(y, yRange.lowerBound), yRange.upperBound) - yRange.lowerBound) / height * size.height)
            }
            if let band = plot.band {
                let left = map(band.lowerBound, 0).x, right = map(band.upperBound, 0).x
                context.fill(Path(CGRect(x: left, y: 0, width: right - left, height: size.height)), with: .color(Theme.accentColor.opacity(0.12)))
            }
            for area in plot.areas {
                guard let f = try? TimelineExpression.parse(area.expr) else { continue }
                let name = f.variables.first ?? "x"
                let xs = stride(from: area.from, through: area.to, by: (area.to - area.from) / 60).map { $0 }
                var path = Path()
                path.move(to: map(area.from, 0))
                var sum = 0.0
                for x in xs { if let y = f.evaluate([name: x]) { path.addLine(to: map(x, y)); sum += y } }
                path.addLine(to: map(area.to, 0))
                path.closeSubpath()
                let color: Color = sum >= 0 ? Theme.accentColor.opacity(0.34) : Theme.primaryText.opacity(0.18)
                context.fill(path, with: .color(color.opacity(area.faint ? 0.4 : 1)))
                if !area.label.isEmpty {
                    let mid = (area.from + area.to) / 2
                    let y = (f.evaluate([name: mid]) ?? 0) / 2
                    let text = Text(area.label).font(Typography.sans(size: 17, weight: .bold)).foregroundStyle(Theme.primaryText.opacity(area.faint ? 0.4 : 1))
                    context.draw(text, at: map(mid, y))
                }
            }
            var axes = Path()
            if yRange.contains(0) { let y = map(xRange.lowerBound, 0).y; axes.move(to: CGPoint(x: 0, y: y)); axes.addLine(to: CGPoint(x: size.width, y: y)) }
            if xRange.contains(0) { let x = map(0, yRange.lowerBound).x; axes.move(to: CGPoint(x: x, y: 0)); axes.addLine(to: CGPoint(x: x, y: size.height)) }
            context.stroke(axes, with: .color(Theme.secondaryText.opacity(0.5)), lineWidth: 1)
            for tick in plot.ticks {
                let point = map(tick, 0)
                var mark = Path()
                mark.move(to: CGPoint(x: point.x, y: point.y - 4))
                mark.addLine(to: CGPoint(x: point.x, y: point.y + 4))
                context.stroke(mark, with: .color(Theme.secondaryText), lineWidth: 1.2)
                let label = tick == tick.rounded() ? String(Int(tick)) : String(tick)
                context.draw(Text(label).font(Typography.sans(size: 12, weight: .medium)).foregroundStyle(Theme.secondaryText),
                             at: CGPoint(x: point.x, y: point.y + 14))
            }
            for expr in plot.curves {
                guard let f = try? TimelineExpression.parse(expr) else { continue }
                let name = f.variables.first ?? "x"
                var path = Path()
                var started = false
                for x in stride(from: xRange.lowerBound, through: xRange.upperBound, by: width / 160) {
                    guard let y = f.evaluate([name: x]) else { started = false; continue }
                    started ? path.addLine(to: map(x, y)) : path.move(to: map(x, y))
                    started = true
                }
                context.stroke(path, with: .color(Theme.accentColor), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 戻った時のウォームアップ(iPhone)

/// 2 問(ア・イ)をまとめて 1 枚撮るシート。断るボタンは無い。
struct TimelineWarmupSheet: View {
    let cards: [TimelineCardRecord]
    let onCapture: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("ウォームアップ").font(Typography.caption).foregroundStyle(Theme.secondaryText)
                Text("2問を紙に解いて、まとめて撮ってください")
                    .font(Typography.sans(size: 20, weight: .bold)).foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(TimelinePageRules.label(index + 1, warmup: true))
                        .font(Typography.sans(size: 20, weight: .bold)).foregroundStyle(Theme.primaryText)
                    VStack(alignment: .leading, spacing: 8) {
                        if !card.prompt.isEmpty { TimelineQuestionText(text: card.prompt, size: 16) }
                        if !card.math.isEmpty { TimelineMath(latex: card.math, size: 26) }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("timeline-warmup-problem-\(index + 1)")
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(action: onCapture) {
                    VStack(spacing: 6) {
                        Image(systemName: TimelineSymbol.camera)
                            .font(.system(size: TimelineLayout.prominentSymbolSize(72), weight: .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 72, height: 72)
                            .glassEffect(.regular.tint(Theme.accentColor).interactive(), in: Circle())
                        Text("撮る").font(Typography.sans(size: 12, weight: .bold)).foregroundStyle(Theme.secondaryText)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline-warmup-capture")
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("timeline-warmup-sheet")
    }
}

/// 撮った後のウォームアップ(左下の小さなカプセル)。採点中 → 「2問とも正解」で消える/「イ を見る」/「撮り直す」。
struct TimelineWarmupPill: View {
    enum Status: Equatable {
        case grading
        case allCorrect
        case wrong(label: String, attemptID: String)
        case retake
    }
    let state: Status
    let onOpen: (String) -> Void
    let onRetake: () -> Void

    static let leading: CGFloat = 20
    static let bottom: CGFloat = 152

    var body: some View {
        Button {
            switch state {
            case .wrong(_, let id): onOpen(id)
            case .retake: onRetake()
            default: break
            }
        } label: {
            HStack(spacing: 8) {
                switch state {
                case .grading:
                    ProgressView().controlSize(.small)
                    Text("採点中")
                case .allCorrect:
                    TimelineMark(correct: true, size: 14)
                    Text("2問とも正解")
                case .wrong(let label, _):
                    TimelineMark(correct: false, size: 13)
                    Text("\(label) を見る")
                case .retake:
                    Image(systemName: TimelineSymbol.camera).font(.system(size: 14, weight: .semibold))
                    Text("撮り直す")
                }
            }
            .font(Typography.sans(size: 15, weight: .bold))
            .foregroundStyle(Theme.primaryText)
            .lineLimit(1)
            .padding(.horizontal, 18)
            .frame(height: 46)
            .frame(maxWidth: 240)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("timeline-warmup-pill")
    }
}

extension TimelineStore {
    /// 左下のカプセルの状態。
    var warmupPillState: TimelineWarmupPill.Status? {
        guard showsWarmupPill, let page = warmupPage else { return nil }
        switch page.status {
        case "unreadable", "failed":
            return .retake
        case "graded":
            if let wrong = warmupResults.first(where: { $0.attempt.map { $0.verdict != "correct" } ?? false }), let attempt = wrong.attempt {
                return .wrong(label: wrong.label, attemptID: attempt.id)
            }
            return .allCorrect
        default:
            return .grading
        }
    }
}
