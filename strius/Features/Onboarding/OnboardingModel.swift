import Foundation
import OSLog
import PDFKit
import UIKit

private let onboardingLog = Logger(subsystem: "com.digiloglab.strius", category: "onboarding")

/// オンボーディングの画面(#40)。学年 → 年齢 → 規約 → 写真の扱い(16歳未満は保護者の同意。#76)→ お試しの1問 → 採点 → 購入 → 何をするか → 計画 → 通知。
nonisolated enum OnboardingStep: String, CaseIterable, Codable, Sendable {
    /// App Attest が使えない(Mac・想定外の失敗)。
    case unsupported
    case grade
    case birthdate
    case terms
    case consent
    /// 16 歳未満の保護者の同意(#76)。「AI に送る内容」(`consent`)の代わりに出す。
    case guardian
    case trial
    case grading
    case result
    case trialDone
    /// 大学生・それ以外のお試し: 「授業の資料を撮る」か「分野を選ぶ」か。
    case trialSource
    /// 大学生・それ以外のお試し: 分野を選ぶ(書く)。
    case trialFields
    /// 大学生・それ以外のお試し: 撮った授業か書いた分野から、3問をつくっている。
    case trialMaking
    case paywall
    case intent
    /// A: 単元・次のテストまで・問題のページ。
    case unit
    case untilTest
    case pages
    /// B: やり直す単元。
    case weak
    /// U: 何を勉強するか・授業の資料・やりたいこと。
    case topic
    case material
    case goal
    case planWait
    case plan
    /// 単元を作る(#132): 範囲表・教科書・シラバス・スライドを撮る → 読み取る → 読み取った範囲の確認。
    case capture
    case reading
    case readResult
    /// 単元を作る(#132): 大学生で資料が無い時に、科目・何のために・いつまでにを選ぶ。
    case universityChoices
    /// 計画で「確認の1問だけ」にした小単元を、1問ずつ確かめる(解く・採点を待つ・結果)。
    case check
    case checkGrading
    case checkResult
    case notify

    /// 左上の戻るを出すか(デザインのとおり)。
    var showsBack: Bool {
        switch self {
        case .birthdate, .terms, .consent, .guardian, .trial, .unit, .untilTest, .pages, .weak, .topic, .material, .goal, .check,
             .capture, .readResult, .universityChoices, .trialFields: true
        default: false
        }
    }
}

/// 途中で閉じた時に、次に開いて続ける画面(#40 の 15)。年齢の結果・規約の同意・お試しの数は端末の記録に残る。
nonisolated enum OnboardingResume {
    /// `needsGuardianConsent`: 16 歳未満で、今の版の保護者の同意の控えが無い。
    static func step(profile: OnboardingProfile, age: AgeResult?, termsAccepted: Bool, trialUsed: Int, hasPlan: Bool, hasDraft: Bool,
                     needsGuardianConsent: Bool = false, now: Date = Date()) -> OnboardingStep {
        guard profile.grade != nil else { return .grade }
        guard let age, !age.needsRecheck(now: now) else { return .grade }
        guard termsAccepted else { return .terms }
        // 16 歳未満は「AI に送る内容」の代わりに保護者の同意(保護者が同意すると、送る内容への同意も記録する)。
        if age.band == .under16, needsGuardianConsent || profile.photoConsentAt == nil { return .guardian }
        guard profile.photoConsentAt != nil else { return .consent }
        let saved = profile.resumeStep.flatMap(OnboardingStep.init(rawValue:))
        // 大学生・それ以外で購入の前は、お試し(撮るか選ぶか → 3問まで)から。
        if profile.isUniversity, !hasPlan, saved != .paywall { return universityTrial(profile: profile, trialUsed: trialUsed) }
        switch saved {
        case .notify:
            return .notify
        case .plan where hasDraft, .check where hasDraft, .checkResult where hasDraft:
            // 確認の1問の途中で閉じた時は、計画の画面から選び直す。
            return .plan
        case .paywall:
            return hasPlan ? afterPurchase(profile) : .paywall
        case .intent, .unit, .untilTest, .pages, .weak, .topic, .material, .goal, .planWait, .plan:
            return hasPlan ? afterPurchase(profile) : (profile.trial.isEmpty && !profile.isUniversity ? .trial : .intent)
        default:
            break
        }
        if profile.isUniversity { return hasPlan ? afterPurchase(profile) : .paywall }
        // 採点の後・計画の前なら「ここから何をしますか」から(購入していなければ、計画を作る前に購入画面を挟む)。
        if !profile.trial.isEmpty { return trialUsed >= OnboardingRecords.trialLimit && !hasPlan ? .trialDone : .intent }
        if trialUsed >= OnboardingRecords.trialLimit { return hasPlan ? .intent : .trialDone }
        return .trial
    }

    /// 購入の後。大学生・それ以外は、お試しの前に授業を撮っていれば「この授業で作りますか」(撮り直さない)、ほかは「何を勉強しますか」。
    static func afterPurchase(_ profile: OnboardingProfile) -> OnboardingStep {
        guard profile.isUniversity else { return .intent }
        return profile.trialReading == nil ? .topic : .readResult
    }

    /// 大学生・それ以外の、購入の前のお試しの続き。
    static func universityTrial(profile: OnboardingProfile, trialUsed: Int) -> OnboardingStep {
        if trialUsed >= OnboardingRecords.trialLimit { return .trialDone }
        return hasTrialPool(profile) ? .trial : .trialSource
    }

    /// 大学生・それ以外のお試しで出す問題があるか(つくった3問か、選んだ分野の見本)。
    static func hasTrialPool(_ profile: OnboardingProfile) -> Bool {
        if let made: [TrialProblem] = profile.trialProblems, !made.isEmpty { return true }
        guard let field: String = profile.trialField else { return false }
        return !TrialProblem.problems(field: field).isEmpty
    }
}

/// オンボーディングで添えた資料(撮ったページ・写真・PDF のページ)。`StruisPaths.captures` の下に JPEG で置く。
nonisolated struct OnboardingMaterial: Hashable, Sendable, Identifiable {
    var id: String
    /// `StruisPaths.captures` からの相対パス。
    var path: String
    var name: String
}

@Observable
@MainActor
final class OnboardingModel {
    private(set) var step: OnboardingStep
    private var history: [OnboardingStep] = []
    var profile: OnboardingProfile
    let records: OnboardingRecords
    let isClaudeAvailable: () -> Bool
    /// 購入しているか(StoreKit の今の契約)。
    let hasPlan: () -> Bool
    /// 保護者の同意の記録を運営者側へ送る(送れなければ未送信の印を残し、タイムラインを開いた時と iCloud のアカウントが変わった後に送り直す)。
    let consentUploader: GuardianConsentUploader
    /// 計画を作ろうとした時に購入画面を挟んだ(買えたら計画づくりに戻る)。
    private var plansAfterPurchase = false
    /// 規約の版が上がった時の同意の取り直し(#78)。規約 → 送る内容の 2 画面だけを出し、同意したら `onReconsented`。
    let isReconsent: Bool
    var onReconsented: (() -> Void)?

    /// オンボーディングか、ホームの「単元を作る」(#132)か。単元を作る時は、オンボーディングの回答・続きの画面・計画の下書きを書き換えない。
    nonisolated enum Purpose: Sendable {
        case onboarding
        case unitCreation
    }

    let purpose: Purpose
    /// 単元を作った(「はじめる」の後)。単元を作る時だけ呼ぶ。作った単元の ID を渡す。
    var onUnitCreated: ((String) -> Void)?
    /// すでにある単元の名前(単元を作る時に、同じ単元を作らないようモデルに渡す)。
    var existingUnits: [String] = []

    // 学年
    var selectedGrade: String?
    var isCheckingAge = false
    // 生年月日(判定にだけ使い、判定が終わったらすぐに消す。保存しない)。
    var birthdate: Date = OnboardingModel.defaultBirthdate

    // お試し
    private(set) var problem: TrialProblem?
    private(set) var answerImagePath: String?
    private(set) var answerFromInk = false
    private(set) var verdict: TrialVerdict?
    var trialError: String?
    private(set) var gradingStartedAt: Date?
    private(set) var playsGradingPreview = false

    // 大学生・それ以外のお試し
    /// 分野の画面で選んだもの(一覧の分野・「高校の数学から」・「ほかを書く」)。
    var trialFieldChoice: String?
    /// 「ほかを書く」で書いた分野。
    var trialFieldText: String = ""
    var makingError: String?
    private(set) var makingStartedAt: Date?
    private var makingTask: Task<Void, Never>?

    // ルート
    var selectedUnit: String?
    private var secondWeakUnit: String?
    var weakSelection: [String] { [selectedUnit, secondWeakUnit].compactMap { $0 } }

    func toggleWeakUnit(_ unit: String) {
        if unit == selectedUnit {
            selectedUnit = secondWeakUnit
            secondWeakUnit = nil
        } else if unit == secondWeakUnit {
            secondWeakUnit = nil
        } else if selectedUnit == nil {
            selectedUnit = unit
        } else if secondWeakUnit == nil {
            secondWeakUnit = unit
        }
    }
    /// 単元を作る時に選んだ学年(今の学年と違う学年の単元も選べる)。nil は今の学年。
    var unitGrade: String?
    /// 「いつまでに」から決めた期限(計画の画面で押すと直せる)。回答と一緒に残す(途中で閉じて計画の画面に戻った時も出す)。
    var deadline: Date? {
        didSet {
            profile.deadline = deadline.map { StudyDeadline.isoDay($0) }
            saveProfile()
        }
    }
    var universityTopic = ""
    /// 大学生で資料が無い時の「何のために」(#132)。
    var universityPurpose: String?

    // 範囲の読み取り(#132)
    var reading: MaterialReading?
    var readingError: String?
    private(set) var readingStartedAt: Date?
    private var readingTask: Task<Void, Never>?
    /// 大学生: 授業がどこまで進んだか(回の番号。本人が選ぶ)。
    var lectureUpTo: Int?
    var universityGoal = ""
    private(set) var materials: [OnboardingMaterial] = []
    var materialError: String?
    var isImportingMaterial = false

    // 計画
    private(set) var draft: OnboardingPlanDraft?
    var planError: String?
    private(set) var planStartedAt: Date?
    private(set) var isStarting = false
    private var planTask: Task<Void, Never>?
    /// 「確認の1問だけ」にした小単元(計画の中の位置)。
    private(set) var checkOnly: Set<Int> = []
    /// 確かめる順(位置)と、今の何番目か。
    private(set) var checkQueue: [Int] = []
    private(set) var checkCursor = 0
    /// 確かめた結果(位置 → 正解か)。「やっぱり最初から学ぶ」は false。
    private(set) var checkPassed: [Int: Bool] = [:]
    /// 「難しすぎる」で作り直す時の、前の計画の小単元の名前。
    private var revisionFrom: [String]?

    // 通知
    var reminderHour = 20

    static let draftKey = "onboarding.planDraft.v1"
    static var defaultBirthdate: Date {
        Calendar.current.date(from: DateComponents(year: Calendar.current.component(.year, from: Date()) - 15, month: 4, day: 15)) ?? Date()
    }

    /// 生年月日の欄の初めの値を、選んだ学年に合わせる(中2 なら今年度に 14 歳になる 4 月 15 日)。学年に関係なく 15 歳にしておくと、
    /// 大学生がそのまま「次へ」を押した時に 16 歳未満として扱ってしまう。学年が分からない時は `defaultBirthdate`。
    static func defaultBirthdate(grade: String?, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let ages: [String: Int] = ["中1": 13, "中2": 14, "中3": 15, "高1": 16, "高2": 17, "高3": 18, OnboardingProfile.universityGrade: 19]
        guard let grade, let age: Int = ages[grade] else { return defaultBirthdate }
        let parts: DateComponents = calendar.dateComponents([.year, .month], from: now)
        // 年度は 4 月に始まる。
        let schoolYear: Int = (parts.year ?? 2026) - ((parts.month ?? 4) < 4 ? 1 : 0)
        return calendar.date(from: DateComponents(year: schoolYear - age, month: 4, day: 15)) ?? defaultBirthdate
    }

    init(profile: OnboardingProfile? = nil, records: OnboardingRecords = .shared, consentUploader: GuardianConsentUploader = .shared,
         hasPlan: @escaping () -> Bool, isClaudeAvailable: @escaping () -> Bool, start: OnboardingStep? = nil, reconsent: Bool = false,
         purpose: Purpose = .onboarding) {
        var profile = profile ?? OnboardingProfile.load() ?? OnboardingProfile()
        self.purpose = purpose
        self.records = records
        self.consentUploader = consentUploader
        self.isReconsent = reconsent
        self.isClaudeAvailable = isClaudeAvailable
        self.hasPlan = hasPlan
        // 端末の記録(年齢・規約)は、サインアウトで消えた回答にも戻す。
        if let age = records.age, profile.ageBand == nil {
            profile.ageBand = age.band
            profile.ageDeclaration = age.declaration
            profile.ageCheckedAt = ISO8601DateFormatter().string(from: age.checkedAt)
        }
        if let terms = records.termsAcceptedAt, profile.termsAcceptedAt == nil { profile.termsAcceptedAt = ISO8601DateFormatter().string(from: terms) }
        // 16 歳未満は保護者の同意が送る内容への同意を兼ねる。入れ直し・別の端末で回答が消えても、今の版の控えが残っていれば同意し直させない(#76)。
        if profile.photoConsentAt == nil, (records.age?.band ?? profile.ageBand) == .under16, let consent = records.guardianConsent,
           consent.textVersion == GuardianConsentText.version {
            profile.photoConsentAt = ISO8601DateFormatter().string(from: consent.acceptedAt)
        }
        if purpose == .unitCreation {
            // 前の単元の選び方は引き継がない(学年・お試しの結果は使う)。大学生は「大学生・それ以外」のまま
            // (計画づくりに勉強すること・やりたいことを渡す)。
            #if DEBUG
            // 画面の確認用(UI テスト): オンボーディングを飛ばした起動でも学年を変える(「大学生・それ以外」など)。
            if let grade = ProcessInfo.processInfo.environment["STRUIS_UNIT_CREATION_GRADE"] { profile.grade = grade }
            #endif
            profile.route = profile.isUniversity ? .university : nil
            profile.deadline = nil
            profile.unit = nil
            profile.secondWeakUnit = nil
            profile.untilTest = nil
            profile.universityTopic = nil
            profile.universityGoal = nil
            profile.resumeStep = nil
        }
        self.profile = profile
        selectedGrade = profile.grade
        selectedUnit = profile.unit
        secondWeakUnit = profile.route == .weak ? profile.secondWeakUnit : nil
        universityTopic = profile.universityTopic ?? ""
        universityGoal = profile.universityGoal ?? ""
        deadline = profile.deadline.flatMap { StudyDeadline.day(from: $0) }
        if purpose == .onboarding {
            // 大学生・それ以外のお試し: 選んだ分野と、お試しの前に撮った授業(購入の後の「この授業で作りますか」に使う)を戻す。
            if let field: String = profile.trialField {
                let listed: Bool = OnboardingCatalog.universityTrialFields.contains(field) || field == OnboardingCatalog.highSchoolTrialField
                trialFieldChoice = listed ? field : OnboardingCatalog.otherTrialField
                trialFieldText = listed ? "" : field
            }
            if let trialReading: MaterialReading = profile.trialReading {
                reading = trialReading
                lectureUpTo = trialReading.latestLecture > 0 ? trialReading.latestLecture : nil
                materials = (profile.trialMaterials ?? []).enumerated().map { (index: Int, path: String) -> OnboardingMaterial in
                    OnboardingMaterial(id: UUID().uuidString, path: path, name: "撮った資料 \(index + 1)")
                }
            }
        }
        let saved = purpose == .unitCreation ? nil : UserDefaults.standard.data(forKey: Self.draftKey).flatMap { try? JSONDecoder().decode(OnboardingPlanDraft.self, from: $0) }
        let selection = profile.route == .weak ? [profile.unit, profile.secondWeakUnit].compactMap { $0 } : []
        let restored = saved?.matchesSelection(selection) == true ? saved : nil
        draft = restored
        let resumed = reconsent ? .terms : start ?? (purpose == .unitCreation ? (profile.isUniversity ? OnboardingStep.capture : OnboardingStep.intent) : nil) ?? OnboardingResume.step(
            profile: profile, age: records.age, termsAccepted: records.termsAcceptedAt != nil, trialUsed: records.trialUsed,
            hasPlan: hasPlan(), hasDraft: restored != nil, needsGuardianConsent: records.needsGuardianConsent(band: records.age?.band ?? profile.ageBand)
        )
        step = isClaudeAvailable() ? resumed : .unsupported
        if step == .trial || step == .grading || step == .result { problem = nextProblem(after: nil) }
    }

    // MARK: - 移り方

    func go(_ next: OnboardingStep, remember: Bool = true) {
        if remember, step != next { history.append(step) }
        step = next
        // 同意の取り直しは、終わったオンボーディングの続きの画面を書き換えない。
        if !isReconsent, purpose == .onboarding, ![.unsupported, .grading, .checkGrading, .birthdate].contains(next) {
            profile.resumeStep = next.rawValue
            saveProfile()
        }
    }

    var canGoBack: Bool { step.showsBack && !history.isEmpty }

    /// 回答を端末に残す。単元を作る時は、オンボーディングの回答を書き換えない。
    private func saveProfile() {
        guard purpose == .onboarding else { return }
        profile.save()
    }

    func back() {
        guard let previous = history.popLast() else { return }
        step = previous
    }

    /// 「もう一度確かめる」(Claude を使えない端末の画面)。
    func recheckAvailability() {
        guard isClaudeAvailable() else { return }
        step = isReconsent ? .terms : OnboardingResume.step(profile: profile, age: records.age, termsAccepted: records.termsAcceptedAt != nil,
                                     trialUsed: records.trialUsed, hasPlan: hasPlan(), hasDraft: draft != nil,
                                     needsGuardianConsent: needsGuardianConsent)
        if step == .trial { problem = nextProblem(after: nil) }
    }

    // MARK: - 学年・年齢

    func chooseGrade(_ grade: String) {
        selectedGrade = grade
        // 次の生年月日の欄を、選んだ学年の年から始める。
        birthdate = Self.defaultBirthdate(grade: grade)
    }

    /// 学年の「次へ」の後: 年齢の結果が残っていて 1 年以内なら、聞き直さない。
    var needsAgeCheck: Bool {
        guard let age = records.age else { return true }
        return age.needsRecheck()
    }

    func commitGrade() {
        guard let grade = selectedGrade else { return }
        if profile.grade != grade {
            profile.grade = grade
            if grade == OnboardingProfile.universityGrade { profile.route = .university }
            else if profile.route == .university { profile.route = nil }
        }
        saveProfile()
    }

    /// Declared Age Range の結果。共有されなかった・取れなかった時は生年月日を聞く。
    func applyAgeRange(band: AgeBand?, declaration: String?) {
        guard let band else {
            go(.birthdate)
            return
        }
        saveAge(AgeResult(band: band, declaration: declaration ?? "unknown", checkedAt: Date()))
        afterAge()
    }

    /// 生年月日の「次へ」: 端末の中で判定し、生年月日はすぐに消す(既定の日付に戻す)。
    func commitBirthdate() {
        let band = AgeBand.from(birthdate: birthdate)
        birthdate = Self.defaultBirthdate
        saveAge(AgeResult(band: band, declaration: "birthdate", checkedAt: Date()))
        afterAge()
    }

    private func saveAge(_ result: AgeResult) {
        records.saveAge(result)
        profile.ageBand = result.band
        profile.ageDeclaration = result.declaration
        profile.ageCheckedAt = ISO8601DateFormatter().string(from: result.checkedAt)
        saveProfile()
    }

    func afterAge() {
        if records.termsAcceptedAt == nil { go(.terms) } else { afterTerms() }
    }

    var isMinor: Bool { (profile.ageBand ?? records.age?.band)?.isMinor ?? false }

    // MARK: - 規約・写真の扱い

    func acceptTerms() {
        let now = Date()
        records.acceptTerms(at: now)
        profile.termsAcceptedAt = ISO8601DateFormatter().string(from: now)
        saveProfile()
        // 同意し直した規約と合わせて、送る内容も読み直してもらう(前に同意した時の文面と違うことがある)。
        // 16 歳未満は、送る内容への同意を保護者の同意で取る。
        go(isUnder16 ? .guardian : .consent)
    }

    private func afterTerms() {
        if isUnder16 {
            if needsGuardianConsent || profile.photoConsentAt == nil { go(.guardian) } else { afterConsent() }
        } else if profile.photoConsentAt == nil {
            go(.consent)
        } else {
            afterConsent()
        }
    }

    func acceptPhotoConsent() {
        profile.photoConsentAt = ISO8601DateFormatter().string(from: Date())
        saveProfile()
        if isReconsent {
            onReconsented?()
            return
        }
        afterConsent()
    }

    // MARK: - 保護者の同意(#76)

    /// 16 歳未満か(年齢の結果は端末の記録を先に見る)。
    var isUnder16: Bool { (records.age?.band ?? profile.ageBand) == .under16 }

    /// 16 歳未満で、今の版の保護者の同意の控えが無い(AI へ答案を送る前に必ず通す)。
    var needsGuardianConsent: Bool { records.needsGuardianConsent(band: records.age?.band ?? profile.ageBand) }

    /// スワイプで同意した: 端末に控えを残し、運営者側へ送る(送れなくても止めずに進む)。
    /// 保護者が送る内容に同意したので、「AI に送る内容」への同意も記録する。
    func acceptGuardianConsent() {
        records.recordGuardianConsent()
        profile.photoConsentAt = ISO8601DateFormatter().string(from: Date())
        saveProfile()
        let uploader = consentUploader
        Task { await uploader.sendPending() }
        if isReconsent {
            onReconsented?()
            return
        }
        afterConsent()
    }

    /// 同意の後: お試しへ(大学生・それ以外は、授業を撮るか分野を選ぶかを先に聞く)。
    func afterConsent() {
        if profile.isUniversity {
            if hasPlan() {
                go(OnboardingResume.afterPurchase(profile))
            } else if records.trialRemaining == 0 {
                go(.trialDone)
            } else if OnboardingResume.hasTrialPool(profile) {
                startTrial()
            } else {
                go(.trialSource)
            }
        } else if records.trialRemaining == 0 {
            go(hasPlan() ? .intent : .trialDone)
        } else {
            startTrial()
        }
    }

    // MARK: - お試し

    var trialNumber: Int { min(OnboardingRecords.trialLimit, records.trialUsed + 1) }
    var trialRemaining: Int { records.trialRemaining }

    /// お試しで出す問題。大学生・それ以外は、つくった3問か選んだ分野の見本。中高生は学年の見本。
    var trialPool: [TrialProblem] {
        if profile.isUniversity {
            if let made: [TrialProblem] = profile.trialProblems, !made.isEmpty { return made }
            return profile.trialField.map { (field: String) -> [TrialProblem] in TrialProblem.problems(field: field) } ?? []
        }
        return TrialProblem.problems(grade: profile.grade ?? "中3")
    }

    private func nextProblem(after current: TrialProblem?) -> TrialProblem? {
        TrialProblem.next(after: current, pool: trialPool, solved: Set(profile.trial.map(\.problemID)))
    }

    func startTrial() {
        problem = nextProblem(after: problem)
        verdict = nil
        trialError = nil
        answerImagePath = nil
        go(.trial)
    }

    /// 「別の問題にする」: 同じ学年の別の見本に替える。
    func swapProblem() {
        problem = nextProblem(after: problem)
        trialError = nil
    }

    /// 撮った答案(紙の写真)か、書いた答案(iPad の手書き)を採点に送る。
    func submitAnswer(_ data: Data, fromInk: Bool, assets: AssetCache, turns: TurnCoordinator, runner: any TurnRunning) {
        guard let problem, !needsGuardianConsent else { return }
        let checking = step == .check
        guard checking || records.trialRemaining > 0 else { return }
        trialError = nil
        let path: String
        do {
            path = try Self.store(data, folder: "onboarding/trial")
        } catch {
            trialError = "答案を保存できませんでした。端末の空き容量を確かめて、もう一度送ってください。"
            return
        }
        answerImagePath = path
        answerFromInk = fromInk
        playsGradingPreview = false
        gradingStartedAt = Date()
        go(checking ? .checkGrading : .grading)
        Task {
            do {
                let plan = try await OnboardingTurns.gradingPlan(assets: assets, planID: LedgerID.make(), problem: problem, imagePath: path)
                let text = try await OnboardingTurns.run(plan, turns: turns, runner: runner, limit: OnboardingTurns.gradingTimeLimit)
                guard let verdict = OnboardingTurns.parseVerdict(text) else { throw OnboardingTurns.Failure.malformed }
                if checking { finishCheck(verdict) } else { finishGrading(verdict, problem: problem) }
            } catch {
                onboardingLog.error("trial grading failed: \(String(describing: error), privacy: .public)")
                failGrading((error as? LocalizedError)?.errorDescription ?? "採点できませんでした。もう一度送ってください。")
            }
        }
    }

    private func finishGrading(_ verdict: TrialVerdict, problem: TrialProblem) {
        guard step == .grading else { return }
        guard verdict.readable else {
            // 答案が読めなかった: お試しの数には数えず、撮り直してもらう。
            failGrading("答案を読み取れませんでした。答案全体が入るように、明るい所で撮り直してください。")
            return
        }
        self.verdict = verdict
        records.recordTrialSolved()
        profile.trial.append(TrialRecord(problemID: problem.id, label: problem.label, correct: verdict.isCorrect, learnerAnswer: verdict.learnerAnswer, comment: verdict.comment))
        saveProfile()
        go(.result, remember: false)
    }

    private func failGrading(_ message: String) {
        guard step == .grading || step == .checkGrading else { return }
        trialError = message
        step = step == .checkGrading ? .check : .trial
    }

    /// 「もう1問やる」。
    func anotherProblem() {
        guard records.trialRemaining > 0 else { return }
        startTrial()
    }

    /// 「自分の範囲で続ける」: 購入していなければ購入画面へ(計画づくりは上位モデルを使うので購入の後)。
    func continueToRange() {
        go(hasPlan() ? OnboardingResume.afterPurchase(profile) : .paywall)
    }

    /// 買えた(か、もう契約がある)。計画づくりの前に挟んだ購入画面なら、計画づくりに戻る。
    func afterPurchase() {
        // 購入の完了と、契約が届いた通知の両方から呼ばれる(2 回目は何もしない)。
        guard step == .paywall else { return }
        if plansAfterPurchase {
            plansAfterPurchase = false
            go(.planWait, remember: false)
        } else {
            go(OnboardingResume.afterPurchase(profile), remember: false)
        }
    }

    // MARK: - 何をするか

    func choose(route: OnboardingProfile.Route) {
        if route != .weak || profile.route != .weak {
            secondWeakUnit = nil
            profile.secondWeakUnit = nil
            if route == .weak { selectedUnit = nil }
        }
        profile.route = route
        reading = nil
        lectureUpTo = nil
        // 前に選んだ学年・期限を、別の選び方に持ち込まない。
        unitGrade = nil
        deadline = nil
        profile.untilTest = nil
        saveProfile()
        switch route {
        case .range: go(.unit)
        case .weak: go(.weak)
        case .unsure: startPlanning()
        case .university: go(.topic)
        }
    }

    func commitUnit() {
        guard let selectedUnit else { return }
        profile.unit = selectedUnit
        saveProfile()
        go(.untilTest)
    }

    func chooseUntilTest(_ value: String) {
        selectUntilTest(value)
        go(.pages)
    }

    /// 「いつまでに」を選ぶ(期限の日付も決める)。
    func selectUntilTest(_ value: String) {
        profile.untilTest = value
        deadline = StudyDeadline.date(for: value, from: Date())
        saveProfile()
    }

    /// 単元を作る時の「どの単元ですか」(単元と「いつまでに」を 1 画面で選ぶ)。
    func commitUnitWithDeadline() {
        guard let selectedUnit else { return }
        // 一覧から選んだ時は、前に撮って読み取った範囲を使わない。
        reading = nil
        clearMaterials()
        profile.unit = selectedUnit
        saveProfile()
        startPlanning()
    }

    /// 単元の一覧を出す学年(単元を作る時は切り替えられる)。
    var unitListGrade: String { unitGrade ?? profile.grade ?? "中3" }

    func chooseUnitGrade(_ grade: String) {
        guard grade != unitListGrade else { return }
        unitGrade = grade == profile.grade ? nil : grade
        selectedUnit = nil
    }

    func commitWeakUnit() {
        guard let selectedUnit else { return }
        profile.route = .weak
        profile.secondWeakUnit = secondWeakUnit
        profile.unit = selectedUnit
        saveProfile()
        startPlanning()
    }

    func commitTopic() {
        profile.universityTopic = universityTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        saveProfile()
        go(.material)
    }

    func commitGoal() {
        profile.universityGoal = universityGoal.trimmingCharacters(in: .whitespacesAndNewlines)
        saveProfile()
        startPlanning()
    }

    // MARK: - 大学生・それ以外のお試し

    /// 購入の前の大学生・それ以外か(撮る画面と読み取りを、お試しの問題づくりにつなぐ)。
    var isUniversityTrial: Bool { purpose == .onboarding && !isReconsent && profile.isUniversity && !hasPlan() }

    /// 「授業の資料を撮る」。
    func chooseTrialCapture() {
        clearMaterials()
        reading = nil
        readingError = nil
        go(.capture)
    }

    /// 「分野を選ぶ」(撮る画面の「分野を選ぶ」からも)。
    func chooseTrialFields() {
        go(.trialFields)
    }

    var canCommitTrialField: Bool {
        guard let choice: String = trialFieldChoice else { return false }
        return choice != OnboardingCatalog.otherTrialField || !trialFieldText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 分野を決める。見本がある分野はすぐ解き始め、書いた分野は3問をつくる。
    func commitTrialField() {
        guard canCommitTrialField, let choice: String = trialFieldChoice else { return }
        let field: String = choice == OnboardingCatalog.otherTrialField ? trialFieldText.trimmingCharacters(in: .whitespacesAndNewlines) : choice
        // 同じ分野で前につくった3問は使い回す(戻って選び直しただけで作り直さない)。
        if profile.trialField != field || profile.trialReading != nil { profile.trialProblems = nil }
        profile.trialField = field
        // 撮った授業は使わない(撮る画面から分野へ移った時)。
        profile.trialReading = nil
        profile.trialMaterials = nil
        reading = nil
        clearMaterials()
        // 購入の後の「何を勉強しますか」に入れておく(「高校の数学から」は大学の勉強の名前ではないので入れない)。
        if field != OnboardingCatalog.highSchoolTrialField {
            universityTopic = field
            profile.universityTopic = field
        }
        saveProfile()
        if OnboardingResume.hasTrialPool(profile) {
            startTrial()
        } else {
            go(.trialMaking)
        }
    }

    /// つくっている3問の題(撮った授業の名前か、書いた分野)。
    var trialMakingSubject: String {
        if let reading: MaterialReading = profile.trialReading {
            return reading.course.isEmpty ? reading.subject : reading.course
        }
        return profile.trialField ?? ""
    }

    /// 3問をつくる依頼。撮った授業は読み取った範囲を、書いた分野は名前だけを渡す(画像は送らない)。
    func trialMakingRequest(now: Date = Date()) -> LedgerJSON {
        var fields: [String: LedgerJSON] = ["task": .string("make_trial"), "today": .string(StudyDeadline.isoDay(now)), "topic": .string(trialMakingSubject)]
        if let reading: MaterialReading = profile.trialReading {
            fields["source"] = .string("material")
            fields["reading"] = .object([
                "course": .string(reading.course), "subject": .string(reading.subject), "unit": .string(reading.unit),
                "lectures": .array(reading.lectures.map { (lecture: MaterialReading.Lecture) -> LedgerJSON in
                    .object(["number": .number(Double(lecture.number)), "title": .string(lecture.title)])
                }),
                "latest_lecture": .number(Double(reading.latestLecture)), "words": .array(reading.words.map(LedgerJSON.string)),
            ])
        } else {
            fields["source"] = .string("topic")
        }
        return .object(fields)
    }

    /// 3問をつくる(つくっている画面から呼ぶ)。つくれたら1問目へ。
    func makeTrialProblems(assets: AssetCache, turns: TurnCoordinator, runner: any TurnRunning) {
        guard makingTask == nil else { return }
        if let made: [TrialProblem] = profile.trialProblems, !made.isEmpty {
            showMadeTrial()
            return
        }
        makingError = nil
        makingStartedAt = Date()
        let request: LedgerJSON = trialMakingRequest()
        let grade: String = profile.grade ?? OnboardingProfile.universityGrade
        let fromMaterial: Bool = profile.trialReading != nil
        makingTask = Task {
            defer { makingTask = nil }
            do {
                let plan: TurnPlan = try await OnboardingTurns.trialMakingPlan(assets: assets, planID: LedgerID.make(), request: request)
                let text: String = try await OnboardingTurns.run(plan, turns: turns, runner: runner, limit: OnboardingTurns.planTimeLimit)
                guard let problems: [TrialProblem] = OnboardingTurns.parseTrialProblems(text, grade: grade) else { throw OnboardingTurns.Failure.malformed }
                guard !problems.isEmpty else {
                    makingError = fromMaterial ? "撮った資料から、お試しの問題を作れませんでした。撮り直すか、分野を選んでください。"
                        : "この分野では、お試しの問題を作れませんでした。別の分野を選んでください。"
                    return
                }
                profile.trialProblems = problems
                saveProfile()
                if step == .trialMaking { showMadeTrial() }
            } catch {
                onboardingLog.error("trial making failed: \(String(describing: error), privacy: .public)")
                makingError = (error as? LocalizedError)?.errorDescription ?? "問題を作れませんでした。もう一度試してください。"
            }
        }
    }

    /// つくった3問の1問目へ。つくっている画面には戻らない(戻るは撮る画面か分野の画面へ)。
    private func showMadeTrial() {
        problem = nextProblem(after: nil)
        verdict = nil
        trialError = nil
        answerImagePath = nil
        go(.trial, remember: false)
    }

    // MARK: - 範囲の読み取り(#132)

    /// 範囲表・教科書を撮る画面へ(中高生の「撮って選ぶ」)。
    func startCapture() {
        clearMaterials()
        reading = nil
        go(.capture)
    }

    /// 撮り直す: 撮った写真と読み取りを捨てて、撮る画面に戻る。
    func retake() {
        clearMaterials()
        reading = nil
        readingError = nil
        if purpose == .onboarding, profile.trialReading != nil {
            profile.trialReading = nil
            profile.trialMaterials = nil
            saveProfile()
        }
        // 捨てた読み取りの画面(結果・待ち)には戻れないようにする。
        if let index = history.lastIndex(of: .capture) { history = Array(history.prefix(index)) }
        go(.capture, remember: false)
    }

    /// 大学生の「資料なしで作る」。
    func skipMaterials() {
        clearMaterials()
        reading = nil
        // 読み取った試験日は捨て、本人が選んだ「いつまでに」があればそれから決め直す(表示と送る日付をそろえる)。
        deadline = profile.untilTest.flatMap { StudyDeadline.date(for: $0, from: Date()) }
        go(.universityChoices)
    }

    func readingRequest() -> LedgerJSON {
        // 学年が分からない時(オンボーディングを飛ばした時)も、大学生でなければ中高の学年として頼む。
        let grade = profile.isUniversity ? OnboardingProfile.universityGrade : unitListGrade
        var units: [String] = []
        if !profile.isUniversity, let index = OnboardingCatalog.grades.firstIndex(of: grade) {
            let grades = OnboardingCatalog.grades[max(0, index - 1)...min(OnboardingCatalog.grades.count - 1, index + 1)]
            units = grades.flatMap { OnboardingCatalog.units(grade: $0) }
        }
        return .object([
            "task": .string("read_material"), "grade": .string(grade), "units": .array(units.map(LedgerJSON.string)),
            "today": .string(StudyDeadline.isoDay(Date())),
        ])
    }

    /// 撮った写真から範囲を読み取る(読み取りを待つ画面から呼ぶ)。
    func readMaterials(assets: AssetCache, turns: TurnCoordinator, runner: any TurnRunning) {
        guard readingTask == nil, !materials.isEmpty else { return }
        readingError = nil
        readingStartedAt = Date()
        let request = readingRequest()
        let images = materials.map(\.path)
        readingTask = Task {
            defer { readingTask = nil }
            do {
                let plan = try await OnboardingTurns.readingPlan(assets: assets, planID: LedgerID.make(), request: request, imagePaths: images)
                let text = try await OnboardingTurns.run(plan, turns: turns, runner: runner, limit: OnboardingTurns.gradingTimeLimit)
                guard let reading = OnboardingTurns.parseReading(text) else { throw OnboardingTurns.Failure.malformed }
                guard reading.readable else {
                    readingError = "範囲を読み取れませんでした。範囲が写るように撮り直してください。"
                    return
                }
                self.reading = reading
                lectureUpTo = reading.latestLecture > 0 ? reading.latestLecture : nil
                if isUniversityTrial {
                    // お試しの前に撮った授業: 読み取りを残して(購入の後に撮り直さない)、その授業から3問をつくる。
                    profile.trialReading = reading
                    profile.trialMaterials = materials.map(\.path)
                    profile.trialField = nil
                    profile.trialProblems = nil
                    saveProfile()
                    if step == .reading { go(.trialMaking, remember: false) }
                } else if step == .reading {
                    go(.readResult, remember: false)
                }
            } catch {
                onboardingLog.error("reading failed: \(String(describing: error), privacy: .public)")
                readingError = (error as? LocalizedError)?.errorDescription ?? "読み取れませんでした。もう一度試してください。"
            }
        }
    }

    /// 読み取った範囲で計画を作る(「この範囲で作る」「この授業で作る」)。
    func confirmReading() {
        guard let reading else { return }
        if profile.isUniversity || (reading.unit.isEmpty && reading.isCourse) {
            profile.route = .university
            profile.universityTopic = reading.course.isEmpty ? reading.subject : reading.course
            universityTopic = profile.universityTopic ?? ""
            profile.universityGoal = nil
        } else {
            profile.route = .range
            let unit = reading.unit.isEmpty ? reading.subject : reading.unit
            selectedUnit = unit
            profile.unit = unit
            // 選んでいた学年(前後の学年の範囲表を撮った時)は、読み取りと同じく計画づくりにも渡す。
        }
        // 試験日が読み取れた時だけ、それを期限にする。読み取れなかった時は本人が選んだ「いつまでに」を残す。
        if let testDay = StudyDeadline.day(from: reading.testDate) {
            deadline = testDay
            profile.untilTest = nil
        }
        startPlanning()
    }

    /// 大学生で資料が無い時の「計画を作る」。
    func commitUniversityChoices() {
        let topic = universityTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !topic.isEmpty else { return }
        profile.route = .university
        profile.universityTopic = topic
        profile.universityGoal = universityPurpose
        reading = nil
        saveProfile()
        startPlanning()
    }

    /// 読み取った授業の回のうち、計画に入れるもの(本人が選んだ回まで。「次の学期の予習」などで回が無ければ空)。
    var plannedLectures: [MaterialReading.Lecture] {
        guard let reading else { return [] }
        guard let upTo = lectureUpTo else { return reading.lectures }
        return reading.lectures.filter { $0.number <= upTo }
    }

    // MARK: - 資料

    func addMaterialPhotos(_ photos: [Data], name: String = "撮ったページ") {
        for data in photos {
            guard materials.count < 8, let path = try? Self.store(data, folder: "onboarding/materials") else { continue }
            materials.append(OnboardingMaterial(id: UUID().uuidString, path: path, name: "\(name) \(materials.count + 1)"))
        }
    }

    /// 写真・PDF から選んだもの(PDF は先頭のページを画像にする。合わせて 8 枚まで)。
    func addMaterial(_ outcomes: [AttachmentIntake.Outcome]) {
        var lines: [String] = []
        for outcome in outcomes {
            switch outcome {
            case .accepted(let attachment, let notice):
                if let notice { lines.append(notice) }
                for image in Self.pageImages(of: attachment) where materials.count < 8 {
                    if let path = try? Self.store(image, folder: "onboarding/materials") {
                        materials.append(OnboardingMaterial(id: UUID().uuidString, path: path, name: attachment.filename))
                    }
                }
            case .rejected(let rejection):
                lines.append(rejection.line)
            case .needsPassword(let locked):
                AttachmentIntake.discard(locked)
                lines.append("\(locked.filename): パスワード付きの PDF は、あとで質問の画面から添えてください")
            }
        }
        materialError = lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    func clearMaterials() {
        materials.removeAll()
        materialError = nil
    }

    /// 資料の名前(「解析学I_第5回.pdf ほか2件」)。
    var materialSummary: String? {
        let names = materials.map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard let first = names.first else { return nil }
        return names.count > 1 ? "\(first) ほか\(names.count - 1)件" : first
    }

    nonisolated static func pageImages(of attachment: ComposerAttachment) -> [Data] {
        if attachment.contentType == "application/pdf" || attachment.fileURL.pathExtension.lowercased() == "pdf" {
            guard let document = PDFDocument(url: attachment.fileURL) else { return [] }
            return (0..<min(document.pageCount, 8)).compactMap { index in
                guard let page = document.page(at: index) else { return nil }
                let bounds = page.bounds(for: .mediaBox)
                let scale = min(2, 1600 / max(bounds.width, bounds.height, 1))
                return page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox).jpegData(compressionQuality: 0.8)
            }
        }
        return (try? Data(contentsOf: attachment.fileURL)).map { [$0] } ?? []
    }

    // MARK: - 計画

    /// 計画を作る前に購入を確かめる(途中から再開した時も、購入していなければ購入画面を挟む)。
    func startPlanning() {
        // 選び直した時は、前の計画の下書きを使わない。
        resetChecks()
        draft = nil
        if purpose == .onboarding { UserDefaults.standard.removeObject(forKey: Self.draftKey) }
        if hasPlan() {
            go(.planWait)
        } else {
            plansAfterPurchase = true
            go(.paywall)
        }
    }

    var planChips: [String] {
        var chips: [String] = []
        if profile.route == .range {
            if deadline == nil, let until = profile.untilTest { chips.append(until.hasPrefix("まだ") ? "テストはまだ先" : "テストまで \(until)") }
            if !materials.isEmpty { chips.append(reading == nil ? "問題のページ \(materials.count)枚" : "撮った写真 \(materials.count)枚") }
        }
        if profile.route == .university, !materials.isEmpty { chips.append("資料 \(materials.count)件") }
        return chips
    }

    /// 計画の画面の最後の 1 文(アプリが決める。撮ったページの使い道を言い過ぎない)。
    /// iPad は画面に直接書けるので、大学生の文は紙に撮ることだけを言わない(#106)。
    func planFooter(isPad: Bool) -> String {
        var parts: [String] = []
        if !materials.isEmpty { parts.append("撮ったページ(\(materials.count)枚)をもとに小単元を分けました。") }
        if !checkOnly.isEmpty {
            // 「確認の1問だけ」にした小単元と、要点と例題から始まる最初の小単元。
            let numbers = checkOnly.sorted().map { "\($0 + 1)" }.joined(separator: "・")
            parts.append("\(numbers) は確認の1問だけ解きます。正解なら、その小単元は合格です。")
            let count = draft?.subunits.count ?? 0
            if let first = (0..<count).first(where: { !checkOnly.contains($0) }) {
                parts.append("\(first + 1) は要点と例題から始まります。")
            }
            return parts.joined()
        }
        switch profile.route {
        case .weak: parts.append("1 ができていれば、すぐ 2 に進みます。")
        case .unsure: parts.append("解けない問題が続いた時は、前の学年の内容に戻って確かめます。")
        case .university:
            parts.append(isPad
                ? "1 は要点と例題から始まります。証明や計算は画面に書けます。紙に書いて撮っても構いません。"
                : "1 は要点と例題から始まります。証明や計算は紙に書いて撮ります。")
        default: parts.append("1 は要点と例題から始まります。")
        }
        return parts.joined()
    }

    /// 計画の画面の、お試しの反映(モデルが書き落とした時だけアプリが添える)。
    var trialFallbackNote: String? {
        guard let draft, !draft.mentionsTrial, let last = profile.trial.last else { return nil }
        return last.correct ? "お試しの1問でできていた所は、短めにしています。" : "お試しの1問でつまずいた所は、ていねいに進めます。"
    }

    func planRequest() -> LedgerJSON {
        var request: [String: LedgerJSON] = ["task": .string("onboarding_plan"), "route": .string((profile.route ?? .unsure).rawValue)]
        // 前後の学年の単元を選べるのは「やる範囲が決まっている」だけ。
        let grade = profile.route == .range ? unitGrade ?? profile.grade : profile.grade
        if let grade, grade != OnboardingProfile.universityGrade { request["grade"] = .string(grade) }
        if let unit = profile.unit, profile.route == .range || profile.route == .weak { request["unit"] = .string(unit) }
        if profile.route == .weak, let first = profile.unit, let second = profile.secondWeakUnit {
            request["units"] = .array([.string(first), .string(second)])
            request.removeValue(forKey: "unit")
        }
        if profile.route == .range, let until = profile.untilTest { request["until_test"] = .string(until) }
        if profile.route == .range || profile.route == .university, let deadline { request["deadline"] = .string(StudyDeadline.isoDay(deadline)) }
        if purpose == .unitCreation, !existingUnits.isEmpty { request["existing_units"] = .array(existingUnits.map(LedgerJSON.string)) }
        if profile.route == .university {
            request["topic"] = .string(profile.universityTopic ?? "")
            request["goal"] = .string(profile.universityGoal ?? "")
        }
        request["trial"] = .array(profile.trial.map { record in
            .object(["problem": .string(record.label), "correct": .bool(record.correct), "learner_answer": .string(record.learnerAnswer), "comment": .string(record.comment)])
        })
        request["material_count"] = .number(Double(materials.count))
        if let reading {
            var material: [String: LedgerJSON] = [
                "kind": .string(reading.kind), "subject": .string(reading.subject), "unit": .string(reading.unit), "course": .string(reading.course),
                "pages": .string(reading.pages), "workbook_pages": .string(reading.workbookPages), "test_date": .string(reading.testDate),
            ]
            let lectures = plannedLectures
            if !lectures.isEmpty {
                material["lectures"] = .array(lectures.map { .object(["number": .number(Double($0.number)), "title": .string($0.title)]) })
            }
            if let lectureUpTo { material["lectures_done_up_to"] = .number(Double(lectureUpTo)) }
            request["material"] = .object(material)
        }
        if let revisionFrom, !revisionFrom.isEmpty {
            request["revision"] = .object(["reason": .string("too_hard"), "previous": .array(revisionFrom.map(LedgerJSON.string))])
        }
        return .object(request)
    }

    /// 計画づくり(上位モデル)。計画を待つ画面から呼ぶ。
    func makePlan(assets: AssetCache, turns: TurnCoordinator, runner: any TurnRunning) {
        guard planTask == nil else { return }
        planError = nil
        planStartedAt = Date()
        let request = planRequest()
        let images = materials.map(\.path)
        planTask = Task {
            defer { planTask = nil }
            do {
                let plan = try await OnboardingTurns.planPlan(assets: assets, planID: LedgerID.make(), request: request, imagePaths: images,
                                                              setup: purpose == .unitCreation ? .unit : .plan)
                let text = try await OnboardingTurns.run(plan, turns: turns, runner: runner, limit: OnboardingTurns.planTimeLimit)
                guard let draft = OnboardingTurns.parsePlan(text, units: request["units"]?.arrayValue?.compactMap(\.stringValue) ?? []) else { throw OnboardingTurns.Failure.malformed }
                self.draft = draft
                self.resetChecks()
                self.revisionFrom = nil
                if purpose == .onboarding, let data = try? JSONEncoder().encode(draft) { UserDefaults.standard.set(data, forKey: Self.draftKey) }
                if step == .planWait { go(.plan, remember: false) }
            } catch {
                onboardingLog.error("plan failed: \(String(describing: error), privacy: .public)")
                planError = (error as? LocalizedError)?.errorDescription ?? "計画を作れませんでした。もう一度試してください。"
            }
        }
    }

    // MARK: - 確認の1問

    /// 計画の行を押した: その小単元を「確認の1問だけ」にする/戻す(確かめる1問が無い小単元は切り替えない)。
    func toggleCheck(_ index: Int) {
        guard let draft, draft.subunits.indices.contains(index), draft.subunits[index].check != nil else { return }
        if checkOnly.contains(index) { checkOnly.remove(index) } else { checkOnly.insert(index) }
    }

    /// 計画に「確認の1問だけ」にできる小単元があるか(一覧の下の案内を出すか)。
    var canCheck: Bool { draft?.subunits.contains { $0.check != nil } ?? false }

    var isChecking: Bool { [.check, .checkGrading, .checkResult].contains(step) }

    /// 「確認 1 / 2」。
    var checkBadge: String { "確認 \(checkCursor + 1) / \(checkQueue.count)" }

    /// 今確かめている小単元の名前。
    var checkTitle: String {
        guard let draft, checkQueue.indices.contains(checkCursor) else { return "" }
        // 小単元の名前に式が入る(`$(x+p)^2=q$ の形と解の公式`)ので、文の中に置けるよう読める文字にする。
        return MathPlainText.preview(draft.subunits[checkQueue[checkCursor]].title)
    }

    /// 確かめる1問のあと、残りの数。
    var checksRemaining: Int { max(0, checkQueue.count - checkCursor - 1) }

    /// 計画の「はじめる」: 「確認の1問だけ」があれば先に確かめる。無ければ、そのまま単元にする。
    func begin(ledger: Ledger) async -> Bool {
        if !checkOnly.isEmpty {
            checkQueue = checkOnly.sorted()
            checkCursor = 0
            checkPassed = [:]
            loadCheck()
            go(.check)
            return false
        }
        // 確かめている途中で計画に戻り、選び直して全部外した時: 前に確かめた結果で合格にしない。
        checkPassed = [:]
        checkQueue = []
        checkCursor = 0
        return await startPlan(ledger: ledger)
    }

    private func loadCheck() {
        guard let draft, checkQueue.indices.contains(checkCursor) else { return }
        let index = checkQueue[checkCursor]
        guard draft.subunits.indices.contains(index) else { return }
        let subunit = draft.subunits[index]
        guard let check = subunit.check else { return }
        problem = TrialProblem(id: "check-\(checkQueue[checkCursor])", grade: profile.grade ?? "", unit: subunit.title,
                               prompt: check.prompt, math: check.math, answer: check.answerKey, rubric: [subunit.outcome],
                               customLabel: "\(MathPlainText.preview(draft.unitTitle(forSubunit: index)))・\(MathPlainText.preview(subunit.title))")
        verdict = nil
        trialError = nil
        answerImagePath = nil
        answerFromInk = false
    }

    private func finishCheck(_ verdict: TrialVerdict) {
        guard step == .checkGrading else { return }
        guard verdict.readable else {
            failGrading("答案を読み取れませんでした。答案全体が入るように、明るい所で撮り直してください。")
            return
        }
        self.verdict = verdict
        if checkQueue.indices.contains(checkCursor) { checkPassed[checkQueue[checkCursor]] = verdict.isCorrect }
        go(.checkResult, remember: false)
    }

    /// 結果の画面で、今の小単元をどう扱うか(「「因数分解で解く」は合格にしました」)。
    var checkOutcome: (passed: Bool, title: String, detail: String)? {
        guard checkQueue.indices.contains(checkCursor), let passed = checkPassed[checkQueue[checkCursor]] else { return nil }
        return passed
            ? (true, "「\(checkTitle)」は合格にしました", "この小単元は学ばずに進みます。")
            : (false, "「\(checkTitle)」は最初から学びます", "確認の1問で解けなかったので、この小単元は要点と例題から進めます。")
    }

    /// 「やっぱり最初から学ぶ」: 解かずに、この小単元を通常どおりにする。
    func skipCheck(ledger: Ledger) async {
        guard step == .check, checkQueue.indices.contains(checkCursor) else { return }
        checkPassed[checkQueue[checkCursor]] = false
        await advanceCheck(ledger: ledger)
    }

    /// 次の確認へ。最後なら、結果を入れて単元にする。
    func advanceCheck(ledger: Ledger) async {
        if checkCursor + 1 < checkQueue.count {
            checkCursor += 1
            loadCheck()
            go(.check, remember: false)
        } else {
            _ = await startPlan(ledger: ledger)
        }
    }

    // MARK: - 作り直す

    /// 計画の「作り直す」。難しすぎる: 前の計画より手前から作り直す。やりたいことと違う: 何をするかを選び直す。
    func rebuildPlan(tooHard: Bool) {
        let previous = draft?.subunits.map(\.title) ?? []
        draft = nil
        if purpose == .onboarding { UserDefaults.standard.removeObject(forKey: Self.draftKey) }
        resetChecks()
        if tooHard {
            revisionFrom = previous
            go(.planWait, remember: false)
        } else {
            revisionFrom = nil
            // やりたいことと違う: 前に読み取った範囲・撮った写真・その試験日・その授業名で作り直さない。
            if reading != nil, profile.isUniversity || profile.route == .university {
                universityTopic = ""
                profile.universityTopic = nil
            }
            // お試しの前に撮った授業も捨てる(続きから開いた時に、捨てた授業の「この授業で作りますか」に戻さない)。
            if purpose == .onboarding {
                profile.trialReading = nil
                profile.trialMaterials = nil
            }
            reading = nil
            lectureUpTo = nil
            deadline = nil
            profile.untilTest = nil
            if purpose == .unitCreation { clearMaterials() }
            // 消した計画には戻れないので、戻る先は選び直す画面より前にする(計画の画面を履歴に残さない)。
            let target: OnboardingStep = profile.isUniversity ? (purpose == .unitCreation ? .capture : .topic) : .intent
            if let index = history.firstIndex(of: target) { history = Array(history.prefix(index)) }
            go(target, remember: false)
        }
    }

    private func resetChecks() {
        checkOnly = []
        checkQueue = []
        checkCursor = 0
        checkPassed = [:]
    }

    /// 「はじめる」: 計画を単元にして、タイムラインの 1 枚目(小単元 1 から 30 秒で解ける問題)を入れる。
    /// 確認の1問で解けた小単元は、学ばずに合格にする(小単元 1 が合格なら、1 枚目は入れずにタイムラインに任せる)。
    func startPlan(ledger: Ledger) async -> Bool {
        guard let draft, !isStarting else { return false }
        isStarting = true
        defer { isStarting = false }
        let plans = draft.unitPlans ?? [draft]
        guard draft.matchesSelection(profile.route == .weak ? weakSelection : []) else { return false }
        let creatingUnit = purpose == .unitCreation
        let route = profile.route?.rawValue ?? ""
        let deadline = self.deadline
        let passed = checkPassed
        let createdUnitID: String
        do {
            createdUnitID = try await ledger.commit { db in
                var workbook = try WorkbookMachine(loading: db)
                var timeline = try TimelineMachine(loading: db)
                var ids: [String] = []
                var offset = 0
                var starters: [(OnboardingPlanDraft.FirstProblem, String, String)] = []
                for draft in plans {
                    let specs = draft.subunits.map { WorkbookMachine.SubunitSpec(title: $0.title, outcome: $0.outcome, n: $0.n, scoringUnit: $0.scoringUnit, ref: $0.ref ?? "") }
                    var overviewFields: [String: LedgerJSON] = [
                        "unit_title": .string(draft.unitTitle), "outcome": .string(draft.outcome), "source": .string(creatingUnit ? "unit_creation" : "onboarding"),
                        "subunits": .array(draft.subunits.map { .object(["title": .string($0.title), "outcome": .string($0.outcome), "n": .number(Double($0.n)), "scoring_unit": .string($0.scoringUnit), "note": .string($0.note), "ref": .string($0.ref ?? "")]) }),
                        // 撮り足す時に、大学の授業の単元として割り当てる(授業の回で小単元を足せる)。
                        "route": .string(route),
                    ]
                    if let deadline { overviewFields["deadline"] = .string(StudyDeadline.isoDay(deadline)) }
                    let overview: LedgerJSON = .object(overviewFields)
                    let unitID = workbook.createUnit(title: draft.unitTitle, outcome: draft.outcome, source: "consult", subunits: specs, overview: overview)
                    ids.append(unitID)
                    let ordered = workbook.orderedSubunits(unitID: unitID)
                    for index in ordered.indices where passed[offset + index] == true {
                        workbook.passByCheck(subunitID: ordered[index].id)
                    }
                    if passed[offset] != true, let first = draft.firstProblem, let id = ordered.first?.id {
                        starters.append((first, unitID, id))
                    }
                    offset += draft.subunits.count
                }
                // 先頭に追加するため、選択した順に解けるよう逆順で入れる。
                for (first, unitID, subunitID) in starters.reversed() {
                    timeline.addStarterCard(prompt: first.prompt, math: first.math, answerKey: first.answerKey, unitID: unitID, subunitID: subunitID)
                }
                return (workbook.events + timeline.events, ids[0])
            }
        } catch {
            onboardingLog.error("start plan failed: \(String(describing: error), privacy: .public)")
            planError = "計画を保存できませんでした。もう一度押してください。"
            return false
        }
        if purpose == .unitCreation {
            // 単元を作る時は通知の設定を挟まない(オンボーディングで決めてある)。作った単元を開く。
            onUnitCreated?(createdUnitID)
            return true
        }
        UserDefaults.standard.removeObject(forKey: Self.draftKey)
        go(.notify, remember: false)
        return true
    }

    /// 通知の例(「今日は「平方根の考えで解く」です。」)。
    var reminderExample: String { "今日は「\(reminderSubunitTitle)」です。" }

    /// 通知で知らせる小単元: 確認の1問で合格にして飛ばした小単元を除いた、最初の小単元。
    var reminderSubunitTitle: String {
        let subunits = draft?.subunits ?? []
        let next: Int? = subunits.indices.first { checkPassed[$0] != true }
        return next.map { subunits[$0].title } ?? subunits.first?.title ?? profile.unit ?? "今日の小単元"
    }

    // MARK: - 保存

    /// 答案・資料を `StruisPaths.captures` の下に置き、相対パスを返す。
    nonisolated static func store(_ data: Data, folder: String) throws -> String {
        let directory = StruisPaths.captures.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "\(UUID().uuidString.lowercased()).jpg"
        let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) ?? data
        try jpeg.write(to: directory.appendingPathComponent(name), options: .atomic)
        return "\(folder)/\(name)"
    }

    /// 終わった時: 計画の下書きと、途中の画面の印を消す。
    func finish() {
        profile.resumeStep = nil
        saveProfile()
        UserDefaults.standard.removeObject(forKey: Self.draftKey)
    }

    #if DEBUG
    /// 画面の確認用(`STRUIS_ONBOARDING_START`): 途中の画面に要る中身を入れる。
    func prepareForPreview(_ start: OnboardingStep) {
        let environment = ProcessInfo.processInfo.environment
        if profile.grade == nil {
            let grade = environment["STRUIS_ONBOARDING_GRADE"] ?? "中3"
            profile.grade = grade
            selectedGrade = grade
            if grade == OnboardingProfile.universityGrade { profile.route = .university }
        }
        if let band = environment["STRUIS_AGE_RANGE"].flatMap(AgeBand.init(rawValue:)) { profile.ageBand = band }
        if [.grading, .result].contains(start), environment["STRUIS_ONBOARDING_INK"] == nil, let data = Self.sampleAnswerImage() {
            answerImagePath = try? Self.store(data, folder: "onboarding/trial")
        }
        if [.planWait, .plan].contains(start), environment["STRUIS_ONBOARDING_PAGES"] == "1", materials.isEmpty, let data = Self.sampleAnswerImage() {
            addMaterialPhotos([data, data, data, data])
        }
        if profile.route == .university {
            if universityTopic.isEmpty { universityTopic = "解析学I"; profile.universityTopic = "解析学I" }
        }
        if start == .trialMaking, profile.trialField == nil {
            profile.trialField = environment["STRUIS_ONBOARDING_TRIAL_FIELD"] ?? "解析学I"
        }
        // 大学生・それ以外のお試し: 初めに出した中高の見本を、選んだ分野の見本に替える。
        if profile.isUniversity, [.trial, .grading, .result, .trialDone].contains(start) {
            if profile.trialField == nil { profile.trialField = environment["STRUIS_ONBOARDING_TRIAL_FIELD"] ?? "線形代数" }
            problem = nextProblem(after: nil)
        }
        if problem == nil { problem = TrialProblem.problems(grade: profile.grade ?? "中3").first(where: { $0.unit == "二次方程式" }) ?? TrialProblem.problems(grade: profile.grade ?? "中3").first }
        playsGradingPreview = start == .grading && SimulatorFixtures.previewScreen == "on-grading"
        let needsTrial = [OnboardingStep.result, .trialDone, .intent, .unit, .untilTest, .pages, .weak, .planWait, .plan, .notify].contains(start)
        if playsGradingPreview || (needsTrial && profile.trial.isEmpty), let problem {
            let wrong = ProcessInfo.processInfo.environment["STRUIS_MOCK_TIMELINE_WRONG"] == "1"
            let verdictJSON = MockTurnRunner.onboardingGrading(["answer": problem.answer, "problem_id": problem.id])
            let verdict = TrialVerdict(readable: true, grade: wrong ? "wrong" : "correct", learnerAnswer: verdictJSON["learner_answer"] as? String ?? problem.answer,
                                       comment: verdictJSON["comment"] as? String ?? "", solution: verdictJSON["solution"] as? String ?? "")
            self.verdict = verdict
            let count = start == .trialDone ? 3 : 1
            for index in 0..<(profile.trial.isEmpty ? count : 0) {
                profile.trial.append(TrialRecord(problemID: problem.id, label: problem.label, correct: index == 1 ? false : !wrong, learnerAnswer: verdict.learnerAnswer, comment: verdict.comment))
            }
        }
        if let route = environment["STRUIS_ONBOARDING_ROUTE"].flatMap(OnboardingProfile.Route.init(rawValue:)), profile.route == nil || route == .university {
            profile.route = route
            if route == .weak { profile.unit = "関数 y = ax²"; selectedUnit = profile.unit }
            if route == .university { universityGoal = "来週の小テストまでに、連続性の ε-δ 論法で証明が書けるようになりたい"; profile.universityGoal = universityGoal }
        }
        if [.untilTest, .pages, .planWait, .plan, .notify].contains(start), profile.route == nil {
            profile.route = .range
            profile.unit = "二次方程式"
            selectedUnit = "二次方程式"
        }
        if [.pages, .planWait, .plan, .notify].contains(start), profile.untilTest == nil { profile.untilTest = "2週間くらい" }
        if [.plan, .notify, .check, .checkGrading, .checkResult].contains(start), draft == nil,
           let request = planRequest().any as? JSONObject {
            // 実際の計画作成と同じ要求で、大学の科目や選んだ単元を引き継ぐ。
            let json = MockTurnRunner.onboardingPlan(request)
            if let data = try? JSONSerialization.data(withJSONObject: json) { draft = try? JSONDecoder().decode(OnboardingPlanDraft.self, from: data) }
        }
        // 「確認の1問だけ」にした小単元(1 から数えた番号をカンマで区切る。例: 2,3)。
        if let list = environment["STRUIS_ONBOARDING_CHECK"] {
            checkOnly = Set(list.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.map { $0 - 1 })
        }
        if [.check, .checkGrading, .checkResult].contains(start), !checkOnly.isEmpty {
            checkQueue = checkOnly.sorted()
            checkCursor = 0
            loadCheck()
            if start == .checkResult, let problem {
                let json = MockTurnRunner.onboardingGrading(["answer": problem.answer, "problem_id": problem.id])
                let graded = TrialVerdict(readable: true, grade: json["grade"] as? String ?? "correct", learnerAnswer: json["learner_answer"] as? String ?? "",
                                          comment: json["comment"] as? String ?? "", solution: json["solution"] as? String ?? "")
                verdict = graded
                checkPassed[checkQueue[0]] = graded.isCorrect
                answerImagePath = Self.sampleAnswerImage().flatMap { try? Self.store($0, folder: "onboarding/trial") }
            }
        }
        #if targetEnvironment(simulator)
        if SimulatorFixtures.previewScreen != nil {
            if [.reading, .readResult].contains(start), let data = Self.sampleAnswerImage() {
                addMaterialPhotos([data])
                if start == .readResult {
                    let sample = MockTurnRunner.materialReading(["grade": profile.grade ?? "中3"])
                    if let json = try? JSONSerialization.data(withJSONObject: sample) {
                        reading = OnboardingTurns.parseReading(String(decoding: json, as: UTF8.self))
                    }
                }
            }
            if start == .checkGrading, let data = Self.sampleAnswerImage() {
                answerImagePath = try? Self.store(data, folder: "onboarding/trial")
            }
        }
        #endif
        if start == .grading { gradingStartedAt = playsGradingPreview ? Date() : Date().addingTimeInterval(-4) }
        if isClaudeAvailable() { step = start }
    }

    /// 画面の確認用の答案(手書きの代わりに、3 行の式を描いた画像)。
    static func sampleAnswerImage() -> Data? {
        let size = CGSize(width: 900, height: 700)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: 0.98, green: 0.97, blue: 0.94, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 58, weight: .medium), .foregroundColor: UIColor(white: 0.12, alpha: 1)]
            for (index, line) in ["x² − 5x + 6 = 0", "(x − 2)(x − 3) = 0", "x = 2, 3"].enumerated() {
                let text = NSAttributedString(string: line, attributes: attributes)
                let width = text.size().width
                text.draw(at: CGPoint(x: (size.width - width) / 2, y: 140 + CGFloat(index) * 140))
            }
        }
        return image.jpegData(compressionQuality: 0.85)
    }
    #endif
}
