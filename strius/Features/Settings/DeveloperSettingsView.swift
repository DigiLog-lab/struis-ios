import SwiftUI

/// App Store の本番か、内部の配布(Xcode・プロトタイプ・TestFlight)か。
/// 料金やトークンなどの内部情報は内部の配布にだけ出す。
/// TestFlight かどうかは購入環境(`AppTransaction.environment`)では見分けない: App Review の端末も sandbox なので、
/// 審査担当者に開発者向けの画面が見えてしまう。代わりに、TestFlight に配るビルドだけを `STRUIS_INTERNAL` 付きで作る
/// (`Config/Build.xcconfig`、`scripts/ci_archive.py --distribution testflight`)。
nonisolated enum InternalBuild {
    /// プロトタイプの Bundle ID か(`com.digiloglab.strius.preview.s01` など。`AGENT_BUNDLE_PREFIX`)。
    static func isPrototype(bundleIdentifier: String?) -> Bool {
        bundleIdentifier?.contains(".preview") ?? false
    }

    /// 内部の配布か。Debug・`STRUIS_INTERNAL` 付きのビルド(TestFlight)・プロトタイプ。
    static var isInternal: Bool {
        #if DEBUG || STRUIS_INTERNAL
        return true
        #else
        return isPrototype(bundleIdentifier: Bundle.main.bundleIdentifier)
        #endif
    }
}

/// 開発者向け: AI モデル・料金・トークン・実行環境・調べる用の書き出し。本番には出さない。
struct DeveloperSettingsView: View {
    @Environment(SettingsStore.self) private var settings
    /// タイムラインの新しい形(`TimelinePlanMode`。試験中)。
    @AppStorage(TimelinePlanMode.defaultsKey) private var timelinePlanMode: Bool = false
    #if DEBUG || STRUIS_INTERNAL
    @State private var chatGPT = ChatGPTSettingsModel.shared
    #endif

    var body: some View {
        SettingsScreen(title: "開発者向け") {
            #if DEBUG || STRUIS_INTERNAL
            if PrototypePresetConfig.isPrototypeRuntime() {
                PrototypeTestSection()
            }
            WIFProbeSection(chatGPT: chatGPT)
            #endif
            modelSection
            planModeSection
            costSection
            tokenSection
            runtimeSection
            exportSection
        }
        .task { await settings.loadLedgerSummary() }
    }

    // MARK: - AI モデル

    @ViewBuilder
    private var modelSection: some View {
        #if DEBUG || STRUIS_INTERNAL
        if chatGPT.isActive {
            SettingsSection(header: "AI モデル") {
                SettingsLinkRow(title: "モデル", value: chatGPT.modelName) {
                    ChatGPTSettingsView()
                }
                .accessibilityIdentifier("settings-chatgpt-model")
            }
        } else {
            claudeModelSection
        }
        #else
        claudeModelSection
        #endif
    }

    @ViewBuilder
    private var claudeModelSection: some View {
        SettingsSection(header: "AI モデル") {
            #if DEBUG || STRUIS_INTERNAL
            if chatGPT.provider == .wif {
                SettingsValueRow(title: "読み取り・採点・出題", value: "GPT-5 mini")
            } else {
                timelineModelPicker
            }
            #else
            timelineModelPicker
            #endif
            SettingsDivider()
            SettingsValueRow(title: "質問", value: Self.shortName(ClaudeModels.chatModel))
            SettingsDivider()
            SettingsValueRow(title: "下調べ", value: Self.shortName(ClaudeModels.lunaModel))
            SettingsDivider()
            SettingsValueRow(
                title: "知識グラフ",
                value: Self.shortName(TimelineModels.fallback(role: TimelineModels.graphRole)?.model ?? "-")
            )
        }
    }

    private var timelineModelPicker: some View {
        @Bindable var bindable: SettingsStore = settings
        return HStack(spacing: 12) {
            Text("タイムライン")
                .font(Typography.body)
                .foregroundStyle(Theme.primaryText)
            Spacer(minLength: 12)
            Picker("タイムライン", selection: $bindable.timelineClaudeModel) {
                ForEach(TimelineModelPreference.choices, id: \.self) { (model: String) in
                    Text(Self.shortName(model)).tag(model)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 200)
            .accessibilityIdentifier("settings-timeline-model")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var planExplanation: String {
        #if DEBUG || STRUIS_INTERNAL
        if chatGPT.provider == .wif {
            return "OpenAI API の選択中は、採点に GPT-5 mini を使います。計画は Claude が作ります。"
        }
        #endif
        return "オンにすると、その日最初に開いた時と採点の先生が頼んだ時(1 日 1 回まで)に Opus が計画を書き、採点は Sonnet が 1 時間続くスレッドで行います。答案ごとの見直しは走りません。上の「タイムライン」のモデルは採点には使いません。"
    }

    // MARK: - タイムラインの新しい形

    private var planModeSection: some View {
        SettingsSection(
            header: "タイムラインの新しい形(試験)",
            footer: planExplanation
        ) {
            Toggle(isOn: $timelinePlanMode) {
                Text("Opus の計画と Sonnet の続くスレッド")
                    .font(Typography.bodyCompact)
                    .foregroundStyle(Theme.primaryText)
            }
            .tint(Theme.accentColor)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .accessibilityIdentifier("settings-timeline-plan-mode")
            .onChange(of: timelinePlanMode) { _, _ in TimelinePlanMode.reset() }
        }
    }

    // MARK: - 料金

    private var costSection: some View {
        SettingsSection(header: "今月の AI の料金") {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(totalCostText)
                    .font(Typography.sans(size: 30, weight: .bold, relativeTo: .largeTitle))
                    .foregroundStyle(Theme.primaryText)
                    .monospacedDigit()
                    .accessibilityIdentifier("settings-token-usage-cost")
                Spacer(minLength: 12)
                Text("公開価格からの概算")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            ForEach(settings.monthlyTokenUsage?.models.filter { $0.estimatedCostUSD != nil } ?? []) { (usage: TokenUsageSummary.Model) in
                SettingsDivider()
                SettingsValueRow(title: Self.shortName(usage.model), value: Self.costText(usage))
            }
            let timeline: [TimelineCostSummary.Model] = settings.monthlyTimelineCost?.models.filter { $0.answers > 0 } ?? []
            if !timeline.isEmpty {
                SettingsDivider()
                Text("タイムラインの 1 問あたり")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 4)
                ForEach(timeline) { (usage: TimelineCostSummary.Model) in
                    timelineRow(usage)
                }
                Color.clear.frame(height: 10)
            }
        }
    }

    private var totalCostText: String {
        guard let cost: Double = settings.monthlyTokenUsage?.estimatedCostUSD else { return "記録なし" }
        return String(format: "約 $%.2f", cost)
    }

    private func timelineRow(_ usage: TimelineCostSummary.Model) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.shortName(usage.model))
                    .font(Typography.body)
                    .foregroundStyle(Theme.primaryText)
                Text("\(usage.answers) 問・合計 \(String(format: "$%.2f", usage.estimatedCostUSD))")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
            }
            Spacer(minLength: 12)
            Text(usage.perAnswerUSD.map { String(format: usage.costIncomplete ? "$%.3f 以上" : "$%.3f", $0) } ?? "-")
                .font(Typography.body)
                .foregroundStyle(Theme.primaryText)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings-timeline-cost-\(usage.model)")
    }

    private static func costText(_ usage: TokenUsageSummary.Model) -> String {
        guard let cost: Double = usage.estimatedCostUSD else { return "-" }
        return String(format: usage.costIncomplete ? "約 $%.2f 以上" : "約 $%.2f", cost)
    }

    // MARK: - トークン

    private var tokenSection: some View {
        let models: [TokenUsageSummary.Model] = settings.monthlyTokenUsage?.models ?? []
        return SettingsSection(header: "今月のトークン") {
            if models.isEmpty {
                SettingsValueRow(title: "使用量", value: "まだ記録がありません")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 8) {
                        GridRow {
                            Self.headerCell("モデル").gridColumnAlignment(.leading)
                            Self.headerCell("入力")
                            Self.headerCell("キャッシュ")
                            Self.headerCell("出力")
                            Self.headerCell("回")
                        }
                        ForEach(models) { (usage: TokenUsageSummary.Model) in
                            GridRow {
                                Self.valueCell(Self.shortName(usage.model))
                                    .gridColumnAlignment(.leading)
                                    .accessibilityIdentifier("settings-token-usage-\(usage.model)")
                                Self.valueCell(Self.compact(usage.inputTokens))
                                Self.valueCell(Self.compact(usage.cachedInputTokens))
                                Self.valueCell(Self.compact(usage.outputTokens))
                                Self.valueCell("\(usage.executions)")
                            }
                        }
                    }
                    if let note: String = Self.tokenNote(models) {
                        Rectangle().fill(Theme.hairline).frame(height: 0.5)
                        SettingsNote(text: note)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private static func headerCell(_ text: String) -> some View {
        Text(text)
            .font(Typography.caption)
            .foregroundStyle(Theme.secondaryText)
    }

    private static func valueCell(_ text: String) -> some View {
        Text(text)
            .font(Typography.bodyCompact)
            .foregroundStyle(Theme.primaryText)
            .monospacedDigit()
    }

    private static func tokenNote(_ models: [TokenUsageSummary.Model]) -> String? {
        let write5m: Int = models.reduce(0) { $0 + $1.cacheWrite5mTokens }
        let write1h: Int = models.reduce(0) { $0 + $1.cacheWrite1hTokens }
        let extra: Int = models.reduce(0) { $0 + $1.extraRequests }
        var lines: [String] = []
        if write5m > 0 || write1h > 0 { lines.append("キャッシュ書き込み 5分 \(compact(write5m))・1時間 \(compact(write1h))") }
        if extra > 0 { lines.append("追加の要求 \(extra) 回") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private static func compact(_ number: Int) -> String {
        number.formatted(.number.notation(.compactName).locale(Locale(identifier: "en_US")))
    }

    /// 「Claude Haiku 5.5」→「Haiku 5.5」。表の幅に収めるため。
    private static func shortName(_ model: String) -> String {
        ClaudeModels.displayName(model).replacingOccurrences(of: "Claude ", with: "")
    }

    // MARK: - 実行環境

    private var runtimeSection: some View {
        let runtime: DeviceRuntimeSummary = settings.runtimeSummary
        return SettingsSection(header: "実行環境") {
            SettingsValueRow(title: "Hyotan", value: runtime.hyotanVersion)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings-runtime-hyotan")
            SettingsDivider()
            SettingsValueRow(title: "起動", value: runtime.bootState + Self.duration(runtime.installSeconds, label: "準備") + Self.duration(runtime.bootSeconds, label: "起動"))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings-runtime-boot")
        }
    }

    private static func duration(_ seconds: Double?, label: String) -> String {
        guard let seconds else { return "" }
        return "・\(label) \(String(format: "%.1f", seconds))s"
    }

    // MARK: - 調べる用の書き出し

    @ViewBuilder
    private var exportSection: some View {
        @Bindable var bindable: SettingsStore = settings
        SettingsSection(header: "調べる用に書き出す", footer: "取り込みには使えません。") {
            Picker("書き出す期間", selection: $bindable.exportPeriod) {
                ForEach(LedgerArchive.Period.allCases.filter { $0 != .all }) { (period: LedgerArchive.Period) in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityIdentifier("settings-ledger-export-period")
            SettingsDivider()
            Toggle(isOn: $bindable.exportIncludesFiles) {
                Text("答案の写真・添付・記憶も入れる")
                    .font(Typography.bodyCompact)
                    .foregroundStyle(Theme.primaryText)
            }
            .tint(Theme.accentColor)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .accessibilityIdentifier("settings-ledger-export-files")
            SettingsDivider()
            SettingsButtonRow(
                title: settings.ledgerBusy ? "処理中" : "書き出す",
                systemImage: "square.and.arrow.up",
                disabled: settings.ledgerBusy
            ) {
                Task { await settings.exportLedger() }
            }
            .accessibilityIdentifier("settings-ledger-export-partial")
            LedgerExportResultRows()
        }
    }
}

#if DEBUG || STRUIS_INTERNAL
import Vision
import VisionKit

private struct WIFProbeSection: View {
    let chatGPT: ChatGPTSettingsModel
    @State private var session = WIFSession.shared
    @State private var forLearning = false
    @State private var showSignIn = false
    @State private var notice: String?
    @State private var now = Date()
    @State private var scanning = false
    @State private var ticket: String?
    @State private var scanned: String?
    @State private var result: String?
    @State private var busy = false
    @Environment(\.scenePhase) private var phase

    private var summary: String {
        if let notice { return notice }
        switch chatGPT.provider {
        case .claude: return "Claude を使います。Struis の利用枠に含まれます。"
        case .chatgpt: return chatGPT.isSignedIn ? "ご自身の ChatGPT プランを使います。" : "ChatGPT にサインインしてください。現在は Claude を使います。"
        case .wif:
            guard let end = session.expiry, end > now else {
                return "認証が必要です。OpenAI API を押して再接続するか、別の送り先を選んでください。"
            }
            return "答案の読み取り・採点・次の出題には GPT-5 mini を使います。それ以外は Claude を使います。認証は " + end.formatted(date: .omitted, time: .standard) + " まで有効です。"
        }
    }

    private func scan(learning: Bool) {
        forLearning = learning
        result = nil
        guard DataScannerViewController.isSupported, DataScannerViewController.isAvailable else {
            notice = "カメラを使用できません。端末とカメラの設定を確認してください。"
            return
        }
        scanning = true
    }

    private func choose(_ provider: ChatGPTPreferences.Provider) {
        notice = nil
        switch provider {
        case .chatgpt where !chatGPT.isSignedIn:
            showSignIn = true
        case .wif:
            guard WIFSession.eligible else {
                notice = "OpenAI API は年齢確認と規約への同意を済ませた成人の内部テスト用です。"
                return
            }
            if session.token() != nil { now = Date(); chatGPT.provider = .wif }
            else { scan(learning: true) }
        default: chatGPT.provider = provider
        }
    }

    private var providerSection: some View {
        SettingsSection(header: "AI の送り先", footer: summary) {
            HStack(spacing: 4) {
                ForEach(ChatGPTPreferences.Provider.allCases, id: \.self) { provider in
                    let selected = chatGPT.provider == provider
                    Button { choose(provider) } label: {
                        VStack(spacing: 3) {
                            Text(provider.title).font(Typography.body)
                            Text(provider == .chatgpt ? "個人プラン" : provider == .wif ? "Struis・WIF" : "Struis")
                                .font(Typography.caption)
                        }
                        .foregroundStyle(selected ? Theme.accentColor : Theme.primaryText)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .contentShape(Rectangle())
                        .background {
                            if selected { RoundedRectangle(cornerRadius: 12).stroke(Theme.accentColor, lineWidth: 1.5) }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("settings-provider-" + provider.rawValue)
                }
            }
            .padding(8)
            .disabled(busy)
            SettingsDivider()
            SettingsLinkRow(title: "ChatGPT", value: chatGPT.isSignedIn ? "接続済み" : "未接続") {
                ChatGPTSettingsView()
            }
            .accessibilityIdentifier("settings-row-chatgpt")
        }
        .task(id: session.expiry) {
            now = Date()
            if let end = session.expiry, end > now {
                try? await Task.sleep(for: .seconds(end.timeIntervalSince(now)))
                if !Task.isCancelled { now = Date() }
            }
        }
        .navigationDestination(isPresented: $showSignIn) { ChatGPTSettingsView() }
    }

    var body: some View {
        providerSection
        SettingsSection(header: "OpenAI 接続テスト", footer: result ?? "合成問題「2 + 3」だけを送ります。学習の送り先は変わりません。") {
            SettingsButtonRow(title: busy ? "確認しています" : "検証用のQRコードを読み取る",
                              systemImage: "qrcode.viewfinder", disabled: busy) {
                notice = nil
                scan(learning: false)
            }
            .accessibilityIdentifier("settings-wif-scan")
        }
        .sheet(isPresented: $scanning, onDismiss: { ticket = scanned; scanned = nil }) {
            NavigationStack {
                ProbeScanner { value in
                    guard scanning else { return }
                    scanning = false
                    if let value, (try? WIFProbe.validate(value, now: Int(Date().timeIntervalSince1970))) != nil {
                        scanned = value
                    } else {
                        result = value == nil ? "カメラを使用できません。" : "検証用のQRコードと有効期限を確認してください。"
                    }
                }
                .navigationTitle("検証用のQRコード")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("閉じる") { scanning = false } }
            }
        }
        .alert(forLearning ? "OpenAI API に切り替えますか？" : "OpenAI に合成問題を送りますか？", isPresented: Binding(get: { ticket != nil && !scanning }, set: { if !$0 { ticket = nil } }), presenting: ticket) { value in
            Button(forLearning ? "同意して切り替える" : "1問送る") {
                ticket = nil
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        if forLearning {
                            try await session.connect(value)
                            now = Date()
                            chatGPT.provider = .wif
                        } else {
                            result = try await WIFProbe.live(value)
                        }
                    } catch {
                        notice = (error as? WIFProbe.Failure)?.message ?? "通信を完了できませんでした。利用状況を確認してください。"
                    }
                }
            }
            Button("キャンセル", role: .cancel) { ticket = nil }
        } message: { _ in
            if forLearning {
                Text("ご自身で発行した GPT-5 mini のQRだけを使ってください。次の依頼から、答案画像、教材、会話や学習記録を読み取り・採点・出題のため OpenAI に直接送信します。Struis の利用枠に含まれます。それ以外は Claude を使います。")
            } else {
                Text("「2 + 3」だけを送信します。学習記録は送りません。検証用プロジェクトの利用料が発生する場合があります。")
            }
        }
        .onChange(of: phase) { _, next in if next == .background { ticket = nil; scanned = nil; scanning = false } }
    }
}

private struct ProbeScanner: UIViewControllerRepresentable {
    let finish: (String?) -> Void

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let finish: (String?) -> Void
        init(_ finish: @escaping (String?) -> Void) { self.finish = finish }
        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let barcode) in addedItems {
                if let value = barcode.payloadStringValue {
                    scanner.stopScanning()
                    finish(value)
                    return
                }
            }
        }
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            finish(nil)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        scanner.delegate = context.coordinator
        Task { @MainActor in
            do { try scanner.startScanning() } catch { finish(nil) }
        }
        return scanner
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }
}
#endif
