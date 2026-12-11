import SwiftUI

@main
struct striusApp: App {
    @State private var apiClient: APIClient
    @State private var auth: AuthStore
    @State private var bootstrap: BootstrapStore
    @State private var chat: ChatStore
    @State private var settings: SettingsStore
    @State private var learningFeedRuntime: LearningFeedRuntimeServices
    @State private var workbook: WorkbookStore
    @State private var workbookCoordinator = WorkbookCoordinator()
    @State private var deviceRuntime: DeviceRuntime?
    @State private var learnerData: LearnerData
    @State private var timeline: TimelineStore
    @State private var subscriptions = SubscriptionStore()
    @AppStorage(ThemePreference.storageKey) private var themePreference: ThemePreference = .system

    init() {
        #if DEBUG
        // UI tests: launch phases and main-thread stalls, read per test by the UI test bundle.
        UITestDiagnostics.start()
        // Verification aid: capture hyotan kernel messages (printk goes to stdio).
        if let path = ProcessInfo.processInfo.environment["STRUIS_STDIO_LOG"], !path.isEmpty {
            freopen(path, "w", stderr)
            freopen(path, "a", stdout)
            setvbuf(stdout, nil, _IOLBF, 0)
            setvbuf(stderr, nil, _IONBF, 0)
        }
        #endif
        let client = APIClient()
        let auth = AuthStore(client: client)
        let learningFeedRuntime = LearningFeedRuntimeServices(api: client)
        auth.setSignOutDataCleaner(learningFeedRuntime)
        let deviceRuntime: DeviceRuntime? = DeviceRuntime.isEnabledAtLaunch ? DeviceRuntime() : nil
        let learnerData = LearnerData(runtime: deviceRuntime)
        let settings = SettingsStore(runtime: deviceRuntime, ledger: learnerData.ledger)
        let bootstrap = BootstrapStore(client: client, ledger: learnerData.ledger)
        let chat = ChatStore(ledger: learnerData.ledger, turns: learnerData.turns)
        let workbook = WorkbookStore(ledger: learnerData.ledger, turns: learnerData.turns)
        let timeline = TimelineStore(ledger: learnerData.ledger, turns: learnerData.turns)
        auth.onSessionEnded = {
            bootstrap.reset()
            chat.reset()
            workbook.reset()
            timeline.reset()
            client.clearResourceCache()
            KaTeXLayoutCache.clear()
        }
        // 学習記録をまとめて消した(#78): 画面に残った記録を捨てて、空の台帳から読み直す。サインインはそのまま。
        learnerData.onLearningRecordsErased = {
            chat.reset()
            workbook.reset()
            timeline.reset()
            client.clearResourceCache()
            KaTeXLayoutCache.clear()
            await learningFeedRuntime.clearLearningFeedDataForSignOut()
            if Auth0Config.authenticationRequired, let userID = bootstrap.user?.id.uuidString { learningFeedRuntime.start(userID: userID) }
            chat.start()
            await bootstrap.refreshThreads()
            await workbook.refreshHome()
            await timeline.start()
        }
        #if DEBUG || STRUIS_INTERNAL
        // Ad Hoc の試作状態切替: 台帳を書き換えた後に各ストアを即座に読み直す。
        learnerData.onPrototypeStateChanged = { showOnboarding in
            chat.reset()
            workbook.reset()
            timeline.reset()
            client.clearResourceCache()
            KaTeXLayoutCache.clear()
            chat.start()
            await bootstrap.refreshThreads()
            await workbook.refreshHome()
            if !showOnboarding {
                await timeline.start()
            }
        }
        #endif
        _apiClient = State(initialValue: client)
        _auth = State(initialValue: auth)
        _bootstrap = State(initialValue: bootstrap)
        _chat = State(initialValue: chat)
        _settings = State(initialValue: settings)
        _learningFeedRuntime = State(initialValue: learningFeedRuntime)
        _workbook = State(initialValue: workbook)
        _deviceRuntime = State(initialValue: deviceRuntime)
        _learnerData = State(initialValue: learnerData)
        _timeline = State(initialValue: timeline)
        #if DEBUG
        UITestDiagnostics.launch("init-end")
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if TimelineOrbSample.isEnabled {
                TimelineOrbSampleScreen().preferredColorScheme(themePreference.colorScheme)
            } else {
                root
            }
            #else
            root
            #endif
        }
    }

    private var root: some View {
            AppRootView()
                .environment(apiClient)
                .environment(auth)
                .environment(bootstrap)
                .environment(chat)
                .environment(settings)
                .environment(learningFeedRuntime)
                .environment(workbook)
                .environment(workbookCoordinator)
                .environment(learnerData)
                .environment(timeline)
                .environment(subscriptions)
                // 今の契約を受け取り続ける(#40・#62)。プランは利用枠の判定にも使う。
                .struisSubscriptionStatus(subscriptions)
                #if STRUIS_TIME_ATTACK
                // タイムアタックのリンク(App Clip のリンクが本体で開かれた時)。
                .timeAttackLinks()
                #endif
                .tint(Theme.Palette.accentLight)
                .preferredColorScheme(themePreference.colorScheme)
                .progressViewStyle(StruisProgressViewStyle())
                .task {
                    // Prepare native runtime data and register the command helper in the background;
                    // the ledger-backed screens do not wait for it (design §6.5).
                    guard let deviceRuntime, !SimulatorFixtures.isEnabled || DeviceRuntime.isForcedInFixtures else { return }
                    await deviceRuntime.start()
                }
    }
}
