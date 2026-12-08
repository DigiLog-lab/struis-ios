#if DEBUG
import Foundation
import SwiftUI
import UIKit

private enum FluencyLabTopic: String, CaseIterable {
    case parity = "偶奇判定", trig = "三角関数", factorial = "階乗", calculus = "微積分", complex = "複素数"
}

private struct FluencyLabQuestion: Identifiable {
    let id = UUID()
    let topic: FluencyLabTopic
    let formula: String
    let answer: String
    let options: [String]
    let explanation: String
}

private enum FluencyLabQuestionBank {
    static let all: [FluencyLabQuestion] = {
        var result: [FluencyLabQuestion] = []
        func add(_ t: FluencyLabTopic, _ f: String, _ a: String, _ o: [String] = [], _ e: String) {
            result.append(FluencyLabQuestion(topic: t, formula: f, answer: a, options: o, explanation: e))
        }
        let parity = ["偶関数", "奇関数", "どちらでもない"]
        for n in 1...8 {
            add(.parity, "x sin(\(n == 1 ? "" : String(n))x)", parity[0], parity, "奇関数 × 奇関数 = 偶関数")
            add(.parity, "x cos(\(n == 1 ? "" : String(n))x)", parity[1], parity, "奇関数 × 偶関数 = 奇関数")
            add(.trig, "cos(\(n)π)", n.isMultiple(of: 2) ? "1" : "−1", [], "cos(nπ) = (−1)ⁿ")
            add(.trig, "sin(\(n)π)", "0", [], "整数 n に対して sin(nπ) = 0")
            add(.calculus, "\\int_{-\(n)}^{\(n)} x^3\\,dx", "0", [], "奇関数を対称区間で積分すると 0")
            add(.complex, "i^\(n)", ["1","i","−1","−i"][n % 4], ["1","i","−1","−i"], "i の累乗は4周期")
        }
        for n in 2...7 {
            add(.factorial, "\(n)!", String((1...n).reduce(1, *)), [], "1 から \(n) までの整数の積")
            add(.calculus, "\\frac{d}{dx} sin(\(n)x)", "\(n)cos(\(n)x)", ["\(n)cos(\(n)x)", "cos(\(n)x)", "−\(n)sin(\(n)x)"], "合成関数の微分")
        }
        return result
    }()
}

private struct FluencyLabAttempt {
    let question: FluencyLabQuestion
    let correct: Bool
    let duration: TimeInterval
}




private let fluencyAccent = Theme.accentColor

struct FluencyLabView: View {
    @State private var questions = Self.initialQuestions()
    private static func initialQuestions() -> [FluencyLabQuestion] {
        let bank = FluencyLabQuestionBank.all
        let first = ProcessInfo.processInfo.arguments.contains("-fluency-number")
            ? (bank.first { $0.topic == .factorial } ?? bank[0]) : bank[0]
        return [first] + Array(bank.filter { $0.id != first.id }.shuffled().prefix(11))
    }
    @State private var attempts: [FluencyLabAttempt] = []
    @State private var index = 0
    @State private var streak = 0
    @State private var best = 0
    @State private var input = ""
    @State private var options: [String] = []
    @State private var started = Date()
    @State private var feedback: FluencyLabAttempt?
    @State private var advanceTask: Task<Void, Never>?
    @State private var review = false

    private var current: FluencyLabQuestion? { questions.indices.contains(index) ? questions[index] : nil }
    private var correct: Int { attempts.filter(\.correct).count }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack {
                    Text("基礎計算").font(Typography.heading1)
                    Text("暗算").font(Typography.caption).foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Text("フーリエ解析").font(Typography.caption).padding(.horizontal, 12).padding(.vertical, 8).background(fluencyAccent.opacity(0.16), in: Capsule())
                }
                if let q = current {
                    progress
                    HStack(spacing: 12) {
                        metric("連続正解", "\(streak)", icon: "checkmark.circle")
                        metric("正答率", attempts.isEmpty ? "—" : "\(correct * 100 / attempts.count)%", icon: "checkmark.circle")
                    }
                    problem(q)
                    if q.options.isEmpty {
                        numericPad
                    } else {
                        ForEach(options, id: \.self) { option in
                            Button { submit(option) } label: {
                                Text(option).font(Typography.bodyEmphasized).frame(maxWidth: .infinity, minHeight: 42)
                            }.buttonStyle(FluencyLabTileStyle()).disabled(feedback != nil).accessibilityIdentifier("fluency-option-" + option)
                        }
                    }
                    if let f = feedback {
                        VStack(spacing: 6) {
                            Text(f.correct ? String(format: "○ 正解・%.1f秒", f.duration) : "× 誤答　正解：\(q.answer)")
                                .font(Typography.bodyEmphasized).foregroundStyle(Theme.primaryText).padding(12).frame(maxWidth: .infinity).background((f.correct ? fluencyAccent : Theme.regressColor).opacity(0.16), in: RoundedRectangle(cornerRadius: Theme.Radius.stat, style: .continuous))
                            if !f.correct { Text(q.explanation).font(Typography.body).foregroundStyle(Theme.secondaryText) }
                        }
                        Button("次へ") { advance() }.buttonStyle(.borderedProminent).tint(fluencyAccent)
                    } else {
                        Button("わからない") { submit("") }.font(Typography.body).foregroundStyle(Theme.secondaryText)
                    }
                } else {
                    results
                }
            }
            .padding(20)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Theme.primaryText)
        .background(Theme.ground)
        .tint(Theme.accentColor)
        .onAppear {
            prepare()
            if ProcessInfo.processInfo.arguments.contains("-fluency-result"), attempts.isEmpty {
                attempts = questions.enumerated().map { position, item in
                    FluencyLabAttempt(question: item, correct: position != 3 && position != 8, duration: Double(position % 4 + 1) * 0.7)
                }
                best = 4
                index = questions.count
            }
        }
        .onDisappear { advanceTask?.cancel() }
    }

    private var progress: some View {
        VStack(spacing: 8) {
            HStack { Text(review ? "苦手の復習" : "基礎計算の練習"); Spacer(); Text("\(index + 1) / \(questions.count)").accessibilityIdentifier("fluency-progress") }
                .font(Typography.caption).foregroundStyle(Theme.secondaryText).monospacedDigit()
            ProgressView(value: Double(attempts.count), total: Double(max(1, questions.count))).tint(fluencyAccent)
        }
    }

    private func metric(_ caption: String, _ value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(caption, systemImage: icon).font(Typography.caption).foregroundStyle(Theme.secondaryText)
            Text(value).font(Typography.sans(size: 30, weight: .bold, relativeTo: .largeTitle)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .struisSurface(radius: Theme.Radius.stat)
    }

    private func problem(_ q: FluencyLabQuestion) -> some View {
        VStack(spacing: 18) {
            HStack {
                Text(q.topic.rawValue)
                Spacer()
                TimelineView(.periodic(from: .now, by: 0.1)) { context in
                    Text("\(feedback?.duration ?? max(0, context.date.timeIntervalSince(started)), specifier: "%.1f")秒").monospacedDigit()
                }
            }.font(Typography.caption).foregroundStyle(Theme.secondaryText)
            KaTeXMathText(q.formula.replacingOccurrences(of: "π", with: "\\pi").replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "sin", with: "\\sin").replacingOccurrences(of: "cos", with: "\\cos"), display: true, foregroundColor: UIColor(Theme.primaryText), fontSize: 34, fontWeight: 500)
                .frame(maxWidth: .infinity, minHeight: 76)
                .accessibilityLabel(q.formula)
            Text(q.topic == .parity ? "関数の偶奇を判定してください" : "暗算で答えてください").font(Typography.body).foregroundStyle(Theme.secondaryText)
        }.padding(16).foregroundStyle(Theme.primaryText)
            .struisSurface(radius: Theme.Radius.cardLarge)
    }

    private var numericPad: some View {
        VStack(spacing: 8) {
            Text(input.isEmpty ? "答え" : input)
                .font(Typography.counter).monospacedDigit()
                .foregroundStyle(input.isEmpty ? Theme.secondaryText : Theme.primaryText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .struisSurface(radius: Theme.Radius.input)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(["7","8","9","4","5","6","1","2","3","−","0","⌫"], id: \.self) { key in
                    Button {
                        if key == "⌫" { if !input.isEmpty { input.removeLast() } }
                        else if key == "−" { if input.hasPrefix("−") { input.removeFirst() } else { input = "−" + input } }
                        else if input.count < 9 { input += key }
                    } label: {
                        Text(key).font(Typography.title.monospacedDigit()).frame(maxWidth: .infinity, minHeight: 36)
                    }.buttonStyle(FluencyLabTileStyle()).accessibilityIdentifier("fluency-key-" + key)
                }
            }.disabled(feedback != nil)
            Button { submit(input) } label: {
                Text("解答する").font(Typography.bodyEmphasized).frame(maxWidth: .infinity, minHeight: 40)
            }.buttonStyle(.borderedProminent).tint(fluencyAccent).disabled(input.isEmpty || feedback != nil).accessibilityIdentifier("fluency-submit")
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("練習が終わりました").font(Typography.caption).foregroundStyle(Theme.secondaryText)
            Text("おつかれさまでした").font(Typography.heading1)
            HStack {
                metric("正解", "\(correct) / \(attempts.count)", icon: "checkmark.circle")
                metric("最高連続正解", "\(best)", icon: "checkmark.seal")
            }
            let hits = attempts.filter(\.correct)
            if !hits.isEmpty {
                Text("正解時の平均：\(hits.map(\.duration).reduce(0,+) / Double(hits.count), specifier: "%.1f") 秒").font(Typography.title)
            }
            ForEach(FluencyLabTopic.allCases, id: \.self) { topic in
                let items = attempts.filter { $0.question.topic == topic }
                if !items.isEmpty {
                    HStack { Text(topic.rawValue); Spacer(); Text("\(items.filter(\.correct).count) / \(items.count)").monospacedDigit() }.font(Typography.body)
                    ProgressView(value: Double(items.filter(\.correct).count), total: Double(items.count)).tint(fluencyAccent)
                }
            }
            let missed = attempts.filter { !$0.correct }.map(\.question)
            if !missed.isEmpty {
                Button { restart(missed, review: true) } label: { Text("苦手な\(missed.count)問を復習する").font(Typography.bodyEmphasized).frame(maxWidth: .infinity, minHeight: 40) }
                    .buttonStyle(.borderedProminent).tint(fluencyAccent)
            }
            Button { restart(Array(FluencyLabQuestionBank.all.shuffled().prefix(12)), review: false) } label: { Text("新しい12問に挑戦する").font(Typography.bodyEmphasized).frame(maxWidth: .infinity, minHeight: 40) }.buttonStyle(.bordered).tint(fluencyAccent)
        }
    }

    private func prepare() {
        input = ""; feedback = nil; options = current?.options.shuffled() ?? []; started = Date()
    }

    private func submit(_ value: String) {
        guard let q = current, feedback == nil else { return }
        let attempt = FluencyLabAttempt(question: q, correct: value == q.answer, duration: Date().timeIntervalSince(started))
        attempts.append(attempt)
        feedback = attempt
        streak = attempt.correct ? streak + 1 : 0
        best = max(best, streak)
        UINotificationFeedbackGenerator().notificationOccurred(attempt.correct ? .success : .error)
        if attempt.correct {
            advanceTask = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                advance()
            }
        }
    }

    private func advance() {
        guard feedback != nil else { return }
        advanceTask?.cancel(); advanceTask = nil
        index += 1; prepare()
    }

    private func restart(_ newQuestions: [FluencyLabQuestion], review: Bool) {
        advanceTask?.cancel(); questions = newQuestions; attempts = []; index = 0; streak = 0; best = 0; self.review = review; prepare()
    }
}

private struct FluencyLabTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.padding(5)
            .foregroundStyle(Theme.primaryText)
            .struisSurface(radius: Theme.Radius.card)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

#Preview { FluencyLabView() }

#endif
