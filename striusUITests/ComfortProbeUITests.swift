import XCTest

/// 「ストレスなく使えるか」の計測(回帰テストではない。CI では流さない)。架空の学習者ごとに、起動からページを 2 枚
/// 解き終えるまでを操作して、待ち(押してから次に操作できるまでの秒数)と手数(タップ・引く・送るの数)を記録する。
///
/// - 学習者は起動の引数 `-persona-<名前>` で台帳に入れる(`LedgerFixtures.seedPersona`)。間違いの多い人は
///   `STRUIS_MOCK_TIMELINE_WRONG=1`。
/// - モデルの返事はモック(`STRUIS_DEVICE_TURNS=mock`、既定 250ms)。だから AI の待ちは測らず、アプリ自身が足す待ちを見る。
/// - 待ちは XCUITest が画面を調べる間隔(0.1〜0.3 秒ほど)の粗さを含む。人どうしの比べ合いと、直す前後の比べ合いに使う。
/// - 結果は `COMFORT` で始まる行で出す。`TEST_RUNNER_STRUIS_COMFORT_OUT`(フォルダ)を渡すと `<学習者>.json` も書く。
///   まとめて流して表にするのは `scripts/dev/comfort.sh`。
final class ComfortProbeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    /// 単元を作ったばかりで、記録がまだ無い人。だいたい正解する。
    @MainActor func testFresh() throws { probe(persona: "fresh", wrong: false) }

    /// 3週間ぶりに戻ってきた人。復習の期限が過ぎたスキルと、3週間前に出たままの問題が残っている。間違いが続く。
    @MainActor func testReturning() throws { probe(persona: "returning", wrong: true) }

    /// 2か月使い込んだ人。単元12個(長い名前を含む)、スキル60個、解いた記録400問。台帳が大きい時の待ちを見る。
    @MainActor func testHeavy() throws { probe(persona: "heavy", wrong: false) }

    private static let pages = 2

    private struct Step: Encodable {
        let name: String
        let seconds: Double
        let taps: Int
    }

    private var steps: [Step] = []
    private var notes: [String] = []

    @MainActor
    private func probe(persona: String, wrong: Bool) {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-onboarding", "-persona-\(persona)"]
        app.launchEnvironment["STRUIS_DEVICE_TURNS"] = "mock"
        app.launchEnvironment["STRUIS_DEVICE_RUNTIME"] = "0"
        app.launchEnvironment["STRUIS_TEST_CAMERA_IMAGE"] = UITestSupport.paperImagePath
        app.launchEnvironment["STRUIS_TEST_CAPTURE_FINISH_SECONDS"] = UITestSupport.captureFinishSecondsWithoutRace
        if wrong { app.launchEnvironment["STRUIS_MOCK_TIMELINE_WRONG"] = "1" }
        addUIInterruptionMonitor(withDescription: "カメラの許可") { alert in
            let allow = alert.buttons.matching(NSPredicate(format: "label IN %@", ["許可", "OK", "Allow"])).firstMatch
            guard allow.exists else { return false }
            allow.tap()
            return true
        }

        let vessel = element(app, "timeline-page-vessel")
        let launchedAt = Date()
        app.launch()
        guard let taps = reachPageStart(app, vessel: vessel) else {
            stuck(app, persona: persona, "起動してからページの ⑴ が出ない")
            report(persona: persona, pages: 0)
            return
        }
        record("起動→⑴", since: launchedAt, taps: taps)

        var finished = 0
        pageLoop: while finished < Self.pages {
            // ⑴ → ⑸: 下の帯を上に送る。ページの外のカード(タップで答える)は、人と同じように答えて進む。
            var actions = 0
            while !app.buttons["timeline-capture"].exists {
                actions += 1
                if actions > 30 { stuck(app, persona: persona, "ページの中で ⑸ の「撮る」に着かない(30回操作した)"); break pageLoop }
                let before = screenKey(app, vessel: vessel)
                let started = Date()
                let name: String
                if vessel.exists {
                    element(app, "timeline-next-strip").swipeUp()
                    name = "送る→次の問題"
                } else if let answered = answerOutsideCard(app) {
                    name = answered
                } else {
                    Thread.sleep(forTimeInterval: 0.2)
                    continue
                }
                guard waitUntil(timeout: 30, { self.screenKey(app, vessel: vessel) != before || app.buttons["timeline-capture"].exists }) else {
                    stuck(app, persona: persona, "「\(before)」で\(name)の後、画面が変わらない")
                    break pageLoop
                }
                record(name, since: started, taps: 1)
            }

            // 撮る: 引いてカメラを開き、シャッターが押せるまで。
            var started = Date()
            app.buttons["timeline-capture"].drag(by: CGVector(dx: -150, dy: -260))
            let shutter = app.buttons["chat-camera-shutter"]
            guard shutter.appears(timeout: 15) else { stuck(app, persona: persona, "引いてもカメラが開かない"); break }
            if !shutter.isEnabled { app.tap() }
            guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: shutter)], timeout: 15) == .completed else {
                stuck(app, persona: persona, "シャッターが押せるようにならない")
                break
            }
            record("引く→カメラ", since: started, taps: 1)

            started = Date()
            shutter.tap()
            guard element(app, "timeline-page-result").appears(timeout: 60) else { stuck(app, persona: persona, "撮ってから60秒、ページの結果が出ない"); break }
            record("シャッター→ページの結果", since: started, taps: 1)
            finished += 1

            started = Date()
            let next = app.buttons["timeline-page-next"]
            guard next.appears(timeout: 10) else { stuck(app, persona: persona, "ページの結果に「次へ」が無い"); break }
            next.tap()
            guard let taps = reachPageStart(app, vessel: vessel) else { stuck(app, persona: persona, "「次へ」の後、次のページの ⑴ が出ない"); break }
            record("次へ→次のページの⑴", since: started, taps: 1 + taps)
        }
        report(persona: persona, pages: finished)
    }

    /// ページの ⑴ が出るまで待つ。途中に挟まる画面(区切り・お知らせ・ページの外のカード)には答えて進み、押した数を返す。
    @MainActor
    private func reachPageStart(_ app: XCUIApplication, vessel: XCUIElement, timeout: TimeInterval = 90) -> Int? {
        var taps = 0
        var seen: [String: Int] = [:]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if vessel.exists, vessel.label.contains("1 / 5"), hasProblem(app) { return taps }
            let prompt = element(app, "timeline-prompt")
            if let answered = answerOutsideCard(app) {
                taps += 1
                notes.append("ページの前に\(answered)")
                if prompt.exists, answered != "結果の「次へ」" {
                    seen[prompt.label, default: 0] += 1
                    if seen[prompt.label] == 3 { notes.append("同じ問題が3回続いた: \(prompt.label)") }
                }
                Thread.sleep(forTimeInterval: 0.3)
                continue
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return nil
    }

    /// ページの外のカードや区切りの画面に、人と同じように 1 回答える。答えたものの名前を返す(何も無ければ nil)。
    /// 仕分けは右へ払う、並べ替えはそのまま出す、区切り・お知らせは先へ進む。どれでもなければ最後の手段で飛ばす。
    @MainActor
    private func answerOutsideCard(_ app: XCUIApplication) -> String? {
        for (id, name) in [("timeline-next", "結果の「次へ」"), ("timeline-goal-next", "区切りの「次へ」"), ("timeline-dip-continue", "2択の「続ける」"),
                           ("timeline-notice-next", "お知らせの「次へ」"), ("timeline-shortcut-next", "近道の「次へ」"),
                           ("timeline-review-later", "復習の「あとで」")]
        where app.buttons[id].exists && app.buttons[id].isHittable {
            app.buttons[id].tap()
            return name
        }
        let sortItem = element(app, "timeline-sort-item")
        if sortItem.exists {
            sortItem.swipeRight()
            return "仕分けの1枚"
        }
        if app.buttons["timeline-order-submit"].exists, app.buttons["timeline-order-submit"].isHittable {
            app.buttons["timeline-order-submit"].tap()
            return "並べ替えの提出"
        }
        if app.buttons["timeline-skip"].exists, app.buttons["timeline-skip"].isHittable, !element(app, "timeline-page-vessel").exists {
            app.buttons["timeline-skip"].tap()
            return "飛ばす(答え方の分からないカード)"
        }
        return nil
    }

    /// 画面が変わったかを見るための印(ページの番号・問題文・仕分けのカード)。
    @MainActor
    private func screenKey(_ app: XCUIApplication, vessel: XCUIElement) -> String {
        let prompt = element(app, "timeline-prompt")
        let question = element(app, "timeline-question")
        let sort = element(app, "timeline-sort-item")
        return [vessel.exists ? vessel.label : "", prompt.exists ? prompt.label : "", question.exists ? question.label : "", sort.exists ? sort.label : "",
                element(app, "timeline-page-result").exists ? "結果" : ""].joined(separator: "|")
    }

    /// 問題文が出ている(ふつうの問題は `timeline-prompt`、「続き」の問題は `timeline-question`)。
    @MainActor
    private func hasProblem(_ app: XCUIApplication) -> Bool {
        element(app, "timeline-prompt").exists || element(app, "timeline-question").exists
    }

    /// 条件が満たされるまで待つ。
    @MainActor
    private func waitUntil(timeout: TimeInterval, _ done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if done() { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func record(_ name: String, since start: Date, taps: Int) {
        steps.append(Step(name: name, seconds: Date().timeIntervalSince(start), taps: taps))
    }

    /// 行き止まり: 画面の写真と要素の木を残して記録する(テストは失敗にしない。計測の結果の 1 つとして出す)。
    @MainActor
    private func stuck(_ app: XCUIApplication, persona: String, _ note: String) {
        notes.append("行き止まり: \(note)")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "comfort-\(persona)-stuck"
        shot.lifetime = .keepAlways
        add(shot)
        UITestSupport.saveProbe(app, name: "comfort-\(persona)-stuck")
    }

    private func report(persona: String, pages: Int) {
        for step in steps {
            print(String(format: "COMFORT\t%@\t%@\t%.2f\t%d", persona, step.name, step.seconds, step.taps))
        }
        for note in notes { print("COMFORT-NOTE\t\(persona)\t\(note)") }
        print("COMFORT-PAGES\t\(persona)\t\(pages)")
        guard let directory = ProcessInfo.processInfo.environment["STRUIS_COMFORT_OUT"], !directory.isEmpty else { return }
        struct Report: Encodable { let persona: String; let pages: Int; let steps: [Step]; let notes: [String] }
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(Report(persona: persona, pages: pages, steps: steps, notes: notes)) {
            try? data.write(to: url.appendingPathComponent("\(persona).json"))
        }
    }
}
