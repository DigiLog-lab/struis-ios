import SwiftUI

/// Top-level shell for the app. The root is the learning timeline 「タイムライン」(Issue #46): it is
/// the first screen after launch. The workbook home 「単元」 is kept as it is and covers the timeline
/// full screen from the timeline's top-left 「単元」; its top-left 「タイムライン」 closes it again. The chat
/// is the 「質問」 child screen. Sign-in is delegated to AuthStore + SignInEntryView.
struct AppRootView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(BootstrapStore.self) private var bootstrap
    @Environment(ChatStore.self) private var chat
    @Environment(APIClient.self) private var apiClient
    @Environment(LearnerData.self) private var learnerData
    @Environment(WorkbookStore.self) private var workbook
    @Environment(WorkbookCoordinator.self) private var coordinator
    @Environment(LearningFeedRuntimeServices.self) private var learningFeedRuntime
    @Environment(TimelineStore.self) private var timeline
    @Environment(SubscriptionStore.self) private var subscriptions
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase

    /// オンボーディングは Release でも出す(§7.2)。完了は端末に保存し、2 回目の起動からは出さない。
    @State private var isShowingOnboarding = Self.initiallyShowsOnboarding
    /// 規約の版が上がった(または版の記録が無い)。オンボーディングを終えた利用者に、規約と送る内容の同意を取り直す(#78)。
    @State private var needsReconsent = Self.needsReconsent
    @State private var isSettingsPresented = false
    #if DEBUG || STRUIS_INTERNAL
    @State private var isPrototypePresetsPresented = false
    #endif
    /// 単元ホームをタイムラインの上に重ねている。
    @State private var isUnitsPresented = Self.startsOnUnits
    #if DEBUG && targetEnvironment(simulator)
    @State private var previewHomeAppeared = false
    #endif
    /// 画面全体の大きさ(iPad の横向き・縦向きを、右の質問の欄を含めた幅で決める)。
    @State private var screenSize: CGSize = .zero
    /// 利用枠を使い切った時のシート(カードの切れ目で出す。#40 の 12、#62 のソフトリミット)。
    /// DEBUG: `STRUIS_START_SCREEN=limit` で起動した時に出す(画面の確認用)。
    @State private var limitSnapshot: UsageSnapshot? = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["STRUIS_START_SCREEN"] == "limit" { return UsageMeter.shared.snapshot() }
        #endif
        return nil
    }()

    /// DEBUG: 設定の「利用枠」を開いた状態から始める(`STRUIS_START_SCREEN=usage`。画面の確認用)。
    @State private var isUsagePreviewPresented: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["STRUIS_START_SCREEN"] == "usage"
        #else
        return false
        #endif
    }()

    /// 起動した時に単元ホームを重ねた状態から始めるか(DEBUG: 単元ホームから操作する UI テストの起動に使う)。
    private static var startsOnUnits: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["STRUIS_START_SCREEN"] == "units"
        #else
        return false
        #endif
    }

    #if DEBUG
    /// UI テスト用(`-reconsent-legacy`): オンボーディングを終え、版の記録の無い同意(#78 より前の形)だけが残っている状態から始める。
    /// オンボーディングを出すかを決める前に、1 回だけ行う。
    private static let debugLegacyConsent: Void = {
        guard ProcessInfo.processInfo.arguments.contains("-reconsent-legacy") else { return }
        UserDefaults.standard.set(true, forKey: OnboardingProfile.completedKey)
        OnboardingRecords.shared.values.set(nil, OnboardingRecords.termsKey)
        OnboardingRecords.shared.values.set(ISO8601DateFormatter().string(from: Date()), OnboardingRecords.legacyTermsKey)
    }()
    #endif

    private static var initiallyShowsOnboarding: Bool {
        #if DEBUG
        _ = debugLegacyConsent
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-reset-onboarding") {
            UserDefaults.standard.removeObject(forKey: OnboardingProfile.completedKey)
            UserDefaults.standard.removeObject(forKey: OnboardingProfile.profileKey)
            UserDefaults.standard.removeObject(forKey: OnboardingProfile.unitCreationThreadKey)
            UserDefaults.standard.removeObject(forKey: OnboardingModel.draftKey)
            _ = OnboardingRecords.shared
        }
        if onboardingStart != nil { return true }
        #endif
        return showsOnboardingOnSignIn
    }

    /// オンボーディングを終えていて、今の版の規約に同意していない。同意するまで AI の機能を使える画面に進めない
    /// (`DeviceUsageGate` も、同意していない間は送らない)。
    private static var needsReconsent: Bool {
        #if DEBUG
        _ = debugLegacyConsent
        if OnboardingRecords.debugAssumesConsent { return false }
        #endif
        return OnboardingProfile.isCompleted() && !OnboardingRecords.shared.hasAcceptedCurrentTerms
    }

    /// DEBUG: 途中の画面から始める(`STRUIS_ONBOARDING_START=<画面名>`。画面の確認用)。
    private static var onboardingStart: OnboardingStep? {
        #if DEBUG
        return ProcessInfo.processInfo.environment["STRUIS_ONBOARDING_START"].flatMap(OnboardingStep.init(rawValue:))
        #else
        return nil
        #endif
    }

    /// サインインした時にオンボーディングを出すか(完了の記録が無い)。
    private static var showsOnboardingOnSignIn: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-learning-feed-e2e") || arguments.contains("-skip-onboarding") || arguments.contains("-workbook") {
            return false
        }
        #endif
        return !OnboardingProfile.isCompleted()
    }

    var body: some View {
        #if DEBUG
        if SimulatorFixtures.previewScreen == "signIn" {
            SignInEntryView()
        } else if SimulatorFixtures.previewScreen == "restoring" {
            SessionRestoringView()
        } else if ProcessInfo.processInfo.arguments.contains("-problem-catalog-lab") {
            ProblemCatalogLabView()
        } else if ProcessInfo.processInfo.arguments.contains("-offline-drill-lab") {
            // オフライン反復の画面のプロトタイプ(検討の材料。本番の画面からは開けない)。
            OfflineDrillLabView()
        } else if ProcessInfo.processInfo.arguments.contains("-progress-lab") {
            // 進みの表示の見本(検討の材料。本番の画面からは開けない)。
            ProgressLabView()
        } else {
            standardRootContent
        }
        #else
        standardRootContent
        #endif
    }

    private var standardRootContent: some View {
        // サインイン → オンボーディング → ホーム。
        Group {
            if auth.canUseApp, isShowingOnboarding {
                // 最後の行き先はタイムライン(計画の小単元 1 から、30 秒で解ける問題が 1 枚目に入っている)。
                OnboardingFlowView(learnerData: learnerData, subscriptions: subscriptions, start: Self.onboardingStart) {
                    OnboardingProfile.markCompleted()
                    needsReconsent = false
                    UserDefaults.standard.removeObject(forKey: OnboardingProfile.unitCreationThreadKey)
                    isShowingOnboarding = false
                    isUnitsPresented = false
                    Task { await workbook.refreshHome() }
                }
                .onAppear { chat.start() }
            } else if auth.canUseApp, needsReconsent {
                OnboardingFlowView(learnerData: learnerData, subscriptions: subscriptions, reconsent: true) {
                    needsReconsent = false
                }
            } else {
                authenticatedContent
            }
        }
        #if DEBUG || STRUIS_INTERNAL
        .overlay(alignment: .topTrailing) {
            if auth.canUseApp, (isShowingOnboarding || needsReconsent), learnerData.isPrototype {
                Button { isPrototypePresetsPresented = true } label: {
                    Text("試作")
                        .font(Typography.caption)
                        .foregroundStyle(Theme.primaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .glassSurface(.regular, in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
                .padding(.trailing, 16)
                .accessibilityIdentifier("prototype-onboarding-presets")
            }
        }
        .sheet(isPresented: $isPrototypePresetsPresented) {
            PrototypeTestSheet()
                .presentationDetents([.medium, .large])
        }
        .onChange(of: learnerData.prototypeTransitionCount) { _, _ in
            guard let showOnboarding = learnerData.prototypeRequestedOnboarding else { return }
            isPrototypePresetsPresented = false
            isSettingsPresented = false
            isUnitsPresented = false
            needsReconsent = false
            isShowingOnboarding = showOnboarding
        }
        #endif
        #if DEBUG
        .overlay(alignment: .topLeading) { MainThreadWatchdogProbe() }
        #endif
        #if DEBUG || STRUIS_INTERNAL
        .chatGPTLimitGuide()
        #endif
        // 台帳・配信の準備と中断ターンの後始末は、オンボーディング中にも進める。
        // サインアウトでオンボーディングの記録は消える。次にサインインした学習者にはオンボーディングから見せる。
        .onChange(of: auth.canUseApp) { wasSignedIn, signedIn in
            if wasSignedIn, !signedIn, !OnboardingProfile.isCompleted() { isShowingOnboarding = true }
            // 起動時の復元でセッションが終わって記録が消えた後(サインイン済みの状態を一度も通らない)に
            // サインインした時も、完了の記録が無ければオンボーディングから始める。
            if signedIn, !isShowingOnboarding, Self.showsOnboardingOnSignIn { isShowingOnboarding = true }
        }
        .task(id: auth.canUseApp) {
            guard auth.canUseApp else { return }
            await learnerData.prepare(client: apiClient)
            // Fixtures may have just seeded the ledger; re-read the thread list.
            await bootstrap.refreshThreads()
            #if DEBUG && targetEnvironment(simulator)
            if !Task.isCancelled, let screen = SimulatorFixtures.previewScreen {
                if isUnitsPresented {
                    if await openPreview(screen), !Task.isCancelled,
                       !SimulatorFixtures.previewSettingsDetails.contains(screen) {
                        SimulatorFixtures.previewReady()
                    }
                } else if screen.hasPrefix("on-") || ["usage", "limit"].contains(screen) {
                    SimulatorFixtures.previewReady()
                }
            }
            #endif
            // 途中で止まった学習記録の消去の続きと、別の端末で消された印(#78)。同期とターンの組み直しより先に。
            await learnerData.resumeErasure()
            await learnerData.turns.resumeUnfinished()
            await learnerData.iCloud.start()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active { learnerData.iCloud.sceneBecameActive() } else { learnerData.iCloud.sceneLeftForeground() }
        }
        .font(Typography.body)
        .animation(.easeInOut(duration: Theme.Duration.standard), value: auth.canUseApp)
        .task(id: bootstrap.user?.id) {
            if Auth0Config.authenticationRequired, let userID = bootstrap.user?.id.uuidString {
                learningFeedRuntime.start(userID: userID)
            }
        }
        .task {
            if Auth0Config.authenticationRequired { await learningFeedRuntime.restoreCachedUserID() }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// プレビュー専用のメモリ台帳を読み込んでから実際の遷移先を開く。
    private func openPreview(_ screen: String) async -> Bool {
        guard isUnitsPresented else { return false }
        await workbook.refreshHome()
        for _ in 0..<240 {
            if Task.isCancelled || previewHomeAppeared { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard previewHomeAppeared, !Task.isCancelled else { return false }
        try? await Task.sleep(for: .milliseconds(550))
        guard isUnitsPresented, !Task.isCancelled else { return false }
        switch screen {
        case _ where screen == "settings" || SimulatorFixtures.previewSettingsDetails.contains(screen):
            isSettingsPresented = true
        case "unit": coordinator.open(.unit("unit-1"))
        case "summary", "example", "practice", "long", "mathChat":
            coordinator.path = [.unit("unit-1"), .subunit("sub-1")]
        case "set", "problem", "count":
            guard let set = try? await learnerData.ledger.read({ db in
                try WorkbookMachine(loading: db).sets.values.first { $0.status == "open" }
            }) else { return false }
            coordinator.path = [.unit("unit-1"), .subunit("sub-1"), .set(set.id)]
            if screen == "problem" {
                guard let id = set.problemIds.first else { return false }
                coordinator.open(.problem(id))
            }
        case "triage": coordinator.open(.triage("screens-triage"))
        case "capture": coordinator.open(.capture("demo-cap-1"))
        case "create", "university", "cost": coordinator.createUnit()
        case "camera": coordinator.capture(context: nil)
        case "papers":
            guard let paper = ChatCameraPresentation.previewPaper else { return false }
            coordinator.pendingPages = WorkbookPendingPages(pages: [.init(data: paper)], context: nil)
        case "chat", "history", "export", "conversation": coordinator.ask()
        case "units", "heavy", "empty", "recent": break
        default: return false
        }
        return true
    }
    #endif

    private var timelineLayout: TimelineLayout { TimelineLayout.resolve(sizeClass: sizeClass, size: screenSize) }

    /// iPad でタイムラインの右に開く質問(問題と書いた答案は左に見えたまま)。単元づくりはシートのまま出す。
    private var sideQuestion: WorkbookQuestionContext? {
        guard timelineLayout.isPad, !isUnitsPresented, let question = coordinator.question, question.purpose == .question else { return nil }
        return question
    }

    /// タイムラインの「質問」を引っぱって開いた画面(開ききって止まっている)。iPad では右の欄の分、タイムラインを空ける。
    private var pulledQuestionIsOpen: Bool { timeline.pullOut.active == .ask && timeline.pullOut.isOpen }

    private var timelineWithQuestionPanel: some View {
        HStack(spacing: 0) {
            LearningTimelineView(store: timeline, onOpenUnits: { isUnitsPresented = true }, layout: timelineLayout, isCovered: isUnitsPresented)
                // 欄の入力でキーボードが出ても、タイムライン(書いた答案)の大きさは変えない。
                .ignoresSafeArea(.keyboard)
                .padding(.trailing, timelineLayout.isPad && pulledQuestionIsOpen && sideQuestion == nil ? TimelineLayout.questionPanelWidth : 0)
            if let context = sideQuestion {
                WorkbookQuestionScreen(context: context, onClose: { coordinator.question = nil })
                    .id(context.id)
                    .frame(width: TimelineLayout.questionPanelWidth)
                    .background(Theme.ground.ignoresSafeArea())
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.hairline).frame(width: 1).ignoresSafeArea() }
                    .transition(.move(edge: .trailing))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("timeline-question-panel")
            }
        }
        .animation(.easeInOut(duration: Theme.Duration.standard), value: sideQuestion?.id)
        .animation(.easeInOut(duration: Theme.Duration.standard), value: pulledQuestionIsOpen)
        // タイムラインの「質問」を左へ引くと、質問の画面がボタンから出てくる(iPhone は画面全体、iPad は右の欄)。
        // 画面は引き始めた時に作るので、開ききった時には読み込みが済んでいる。
        .overlay {
            // タップで顔を出すだけの時(中身はまだ作らない)も、形は描く。
            if timeline.pullOut.active == .ask {
                TimelinePullPanel(pullOut: timeline.pullOut, kind: .ask, dims: !timelineLayout.isPad) {
                    if let question = timeline.pullOut.question {
                        TimelineQuestionDrawerContent(context: question) { timeline.pullOut.close(.ask) }
                            .equatable()
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("timeline-question-drawer")
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { screenSize = $0 }
    }

    @ViewBuilder
    private var authenticatedContent: some View {
        Group {
            if auth.canUseApp {
                timelineWithQuestionPanel
                    // 単元ホームは中身を変えずに、全画面で重ねる(画面の移り方・撮る・質問をそのまま持つ)。
                    .fullScreenCover(isPresented: $isUnitsPresented) {
                        WorkbookHomeView(onOpenSettings: { isSettingsPresented = true }, onCloseTimeline: { isUnitsPresented = false })
                            #if DEBUG && targetEnvironment(simulator)
                            .onAppear {
                                if SimulatorFixtures.previewScreen != nil { previewHomeAppeared = true }
                            }
                            #endif
                            // 単元の画面の「タイムラインで解く」: その単元に固定して、タイムラインに戻る。
                            .environment(\.solveUnitInTimeline) { unitID in
                                isUnitsPresented = false
                                Task { await timeline.setScope(unitID) }
                            }
                            .sheet(isPresented: $isSettingsPresented) {
                                RootSettingsSheet()
                                    .presentationDetents([.large])
                            }
                    }
                    // タイムラインの「質問」と、単元づくり(オンボーディングの後・案内の1枚)。単元ホームを重ねている間は、単元ホームが出す。
                    // iPad では、タイムラインの「質問」はシートにせず右の欄で開く(timelineWithQuestionPanel)。
                    .sheet(item: Binding(get: { isUnitsPresented || sideQuestion != nil ? nil : coordinator.question }, set: { coordinator.question = $0 })) { context in
                        WorkbookQuestionScreen(context: context)
                    }
                    // 単元を作る前の確認。単元ホームを重ねている間は、単元ホームが出す。
                    .unitCostConfirmation(coordinator, isActive: !isUnitsPresented)
                    // 単元づくりの「はじめる」など、単元ホームの中の画面へ移る時は、単元ホームを重ねてから移る。
                    .onChange(of: coordinator.path) { _, path in
                        guard !path.isEmpty, !isUnitsPresented else { return }
                        // 質問のシートを閉じている途中に重ねると出ないことがあるので、閉じ終わるのを待つ。
                        Task {
                            try? await Task.sleep(for: .milliseconds(450))
                            isUnitsPresented = true
                        }
                    }
                    .onAppear { chat.start() }
                    .task {
                        if case .idle = bootstrap.loadState {
                            await bootstrap.refresh()
                        }
                    }
                    // 次のカードに替わる時(解いている途中のカードは採点まで終わっている)に使い切っていたら、タイムラインは新しいカードを
                    // 出さずに止まり、案内を下から出す(#62・#78)。閉じたら、枠が戻っていないか確かめ直す。
                    // 設定の「利用枠」・DEBUG の案内を出している間(同じことが分かる)は重ねない。
                    .sheet(item: Binding(get: { isUsagePreviewPresented || limitSnapshot != nil ? nil : timeline.limitPrompt }, set: { timeline.limitPrompt = $0 }),
                           onDismiss: { timeline.recheckUsage() }) { prompt in
                        UsageLimitSheet(snapshot: prompt.snapshot, denial: prompt.denial, store: subscriptions) { timeline.limitPrompt = nil }
                            .presentationDragIndicator(.visible)
                    }
                    .onChange(of: scenePhase) { _, phase in
                        if phase == .active { timeline.recheckUsage() }
                    }
                    .sheet(isPresented: $isUsagePreviewPresented) {
                        NavigationStack { UsageSettingsView() }
                    }
                    .sheet(item: $limitSnapshot) { snapshot in
                        UsageLimitSheet(snapshot: snapshot, store: subscriptions) { limitSnapshot = nil }
                            .presentationDragIndicator(.visible)
                    }
            } else if auth.isRestoring {
                SessionRestoringView()
            } else {
                SignInEntryView()
            }
        }
    }
}

private struct SessionRestoringView: View {
    var body: some View {
        ZStack {
            Theme.ground.ignoresSafeArea()
            ProgressView().progressViewStyle(StruisProgressViewStyle())
                .controlSize(.large)
                .tint(.secondary)
        }
    }
}

private struct RootSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsView()
                .navigationTitle("設定")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("閉じる") { dismiss() }
                    }
                }
        }
    }
}

#if DEBUG
#Preview("AppRootView — Workbook home") {
    let client = APIClient()
    let auth = AuthStore(client: client)
    let learnerData = LearnerData(runtime: nil)
    let bootstrap = BootstrapStore(client: client, ledger: learnerData.ledger)
    let chat = ChatStore(ledger: learnerData.ledger, turns: learnerData.turns)
    let settings = SettingsStore(runtime: nil)
    let learningFeedRuntime = LearningFeedRuntimeServices(api: client)
    let workbook = WorkbookStore(ledger: learnerData.ledger, turns: learnerData.turns)
    AppRootView()
        .environment(client)
        .environment(auth)
        .environment(bootstrap)
        .environment(chat)
        .environment(settings)
        .environment(learnerData)
        .environment(learningFeedRuntime)
        .environment(workbook)
        .environment(WorkbookCoordinator())
        .environment(TimelineStore(ledger: learnerData.ledger, turns: learnerData.turns))
}
#endif
