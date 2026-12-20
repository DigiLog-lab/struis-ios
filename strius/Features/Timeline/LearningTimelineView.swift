import PencilKit
import PhotosUI
import SwiftUI

/// 起動したら最初に出る、1問ずつの全画面の「タイムライン」(Issue #46)。ブランド名は出さない。
/// 操作は右下の縦並び(上から 質問・飛ばす・撮る)、下の帯に次の問題の1行目を常に見せ、上に送ると次へ進む。
/// 上の帯と下の帯の間は、問題文の上も含めて画面の端から端まで指で書ける。次へ進むのは、下の帯を上に送ったときだけ。
/// iPad で横幅が広い時(Issue #55)は、書く道具を右上に、「送る」を右下に常に置き(書くまで押せない)、結果でも送った手書きを残す。
/// ペンの太さと消しゴムは、書ける間だけ出す標準の道具パレット(ペン1本と消しゴムだけ)で選ぶ。
/// iPad は紙を画面全体に敷き、問題は紙の上に浮かぶパネルに出す(#176)。パネルは横幅を変えずに高さだけ変わり、畳むと
/// 左下に問いの 1 行だけが残る。横向きは下の帯をパネルの下だけにして、右下まで書けるようにする。
struct LearningTimelineView: View {
    let store: TimelineStore
    let onOpenUnits: () -> Void
    var layout: TimelineLayout = .compact
    /// 単元ホームを上に重ねている(iPad の道具パレットはウィンドウの一番上に出るので、重ねている間は出さない)。
    var isCovered = false
    @Environment(WorkbookCoordinator.self) private var coordinator
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasInk = false
    /// 送る → 採点中 → 結果の ○ を1つの液体の形の変化でつなぐ。
    @State private var liquid = TimelineLiquid()
    /// 採点中のカプセルをつまんで引っぱっている。
    @State private var isScopeDragging = false
    @State private var ink = TimelineInkController()
    @State private var inkGeneration = 0
    /// 見直しの間だけ預かる、書きかけの答え。
    @State private var reviewInkStash: TimelineInkStash?
    /// 次に作る書く面に書き戻す線(見直しから戻った時)。
    @State private var inkRestore: PKDrawing?
    @State private var isDrawing = false
    /// iPad の書く面で消しゴムを持っている(右上の「ペン/消しゴム」と Apple Pencil の持ち替え)。
    @State private var isErasing = false
    @State private var isInkZoomed = false
    @State private var inkPassThrough: [CGRect] = []
    /// 指だけを通す区画(スクロールしている問題の列。Apple Pencil は書ける)。
    @State private var inkFingerPassThrough: [CGRect] = []
    /// 問題の列が上の帯と下の帯の間に入りきらず、スクロールになっている。
    @State private var isProblemScrolling = false
    /// 問題の列のスクロール位置。列の上の指は書く面が受けるので、その動きをここで列に渡す。
    @State private var problemScroll = ScrollPosition(edge: .top)
    @State private var problemOffset: CGFloat = 0
    @State private var problemMaxOffset: CGFloat = 0
    @State private var problemPanStart: CGFloat = 0
    /// 結果の列が上の帯と下の帯の間に入りきらず、スクロールになっている。
    @State private var isResultScrolling = false
    /// 書く面の左上(`TimelineInkSpace.name` の座標)。iPad は画面の上端から置くので、安全域の分だけマイナスになる。
    @State private var inkOrigin: CGPoint = .zero
    /// 上の帯と下の帯の間(`TimelineInkSpace.name` の座標)。iPhone の並びの書く面はここに置く。
    @State private var inkArea: CGRect = .zero
    @Namespace private var goalResultZoom: Namespace.ID
    @State private var isCameraPresented = false
    #if STRUIS_TIME_ATTACK
    /// タイムアタック(#133)。
    @State private var timeAttack: TimeAttackSession?
    #endif
    @State private var dragOffset: CGFloat = 0
    /// iPhone: 問題の欄の高さ(上に送る時、次の問題をこの高さだけ下から指に付けて上げる)。
    @State private var problemAreaHeight: CGFloat = 0
    /// 上に送りきって、次へ進めている間の次の問題(進めた後の問題と入れ替わるまで、下から上がった位置に出しておく)。
    @State private var turningToID: String?
    @State private var isResultAskPresented = false
    @State private var isDisputePresented = false
    @State private var disputeDraft = ""
    /// 16 歳未満で、今の版の保護者の同意が無い(#76)。同意するまでタイムラインを始めない(始めても AI に頼めず、失敗の画面になる)。
    @State private var needsGuardianConsent = GuardianConsentGate.consentRequired
    /// iPad の問題のパネルの高さ(#176)。nil は広げきった状態。
    @State private var panelHeight: CGFloat?
    /// 問題のパネルの形の場所(`TimelineInkSpace` の座標)。書く面のこの部分を抜く。
    @State private var panelFrame: CGRect?
    /// iPad 横向きの下の帯の高さ。パネルの下端をこの上に留める。
    @State private var stripHeight: CGFloat = 0
    /// お知らせと飛ばしたあとの帯の場所。iPad の書く面はこの上にも乗るので、ここだけ線を描かない(#172)。
    @State private var skipBannerFrame: CGRect?
    @State private var errorBannerFrame: CGRect?
    /// 単元の一覧の中身の高さ(一覧の形の高さに使う)。
    @State private var scopeContentHeight: CGFloat?
    /// このページの結果・ウォームアップのカプセルから開いた、1 問の結果(シート)。
    @State private var pageDetailAttemptID: String?
    /// 1 問の結果のシートの中身の高さ。シートをこの高さに合わせ、下半分が空かないようにする(2026-12-16、画面がもったいないとの指摘)。
    @State private var pageDetailContentHeight: CGFloat = 0
    /// ウォームアップのシートの中のカメラ。
    @State private var isWarmupCameraPresented = false

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Theme.card, Theme.ground], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, layout.isPad ? 24 : 20)
                    .padding(.top, 8)
                if let focus = store.pinnedFocus {
                    // 押せない1行なので、書く面の指は通さない(iPad は書く面がこの行の上にも乗る)。前は指を通していて、
                    // この行は Spacer で画面の幅いっぱいに広がるため、固定中は画面の端から端までの帯で書き始められなかった。
                    TimelineScopeFocus(title: focus.title, marks: focus.marks)
                        .overlay(alignment: .trailing) { if showsReviewChip { reviewChip } }
                        .padding(.horizontal, layout.isPad ? 24 : 20)
                        .padding(.top, 10)
                } else if showsReviewChip {
                    HStack { Spacer(minLength: 0); reviewChip }
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                }
                // お知らせと、飛ばしたあとの帯は上に重ねない。重ねると問題の上のチップ(単元・秒・種類)に被る(#172)。
                if store.skipBannerAttemptID != nil {
                    skipBanner
                        .timelineInkPassThrough()
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TimelineInkSpace.name)) } action: { skipBannerFrame = $0 }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let error = store.actionError {
                    actionErrorBanner(error)
                        .timelineInkPassThrough()
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TimelineInkSpace.name)) } action: { errorBannerFrame = $0 }
                }
                ZStack(alignment: .bottomTrailing) {
                    contentArea
                        .environment(\.timelineHidesResultMark, !liquid.hasLanded)
                        // 見直しのカードを出している間は、問題を隠す(地は画面の地をそのまま使い、上の帯と続けて見せる)。
                        .opacity(isReviewing ? 0 : 1)
                        .allowsHitTesting(!isReviewing)
                    if showsInkHint { inkHint }
                    // 送るボタン・採点中のカプセル・しずく(ボタンの文字と印は、この上の `actions` に描く)。
                    TimelineLiquidLayer(liquid: liquid, correct: store.lastAttempt?.verdict == "correct")
                    if showsSelfGradeBar {
                        TimelineSelfGradeBar { correct in Task { await store.selfGrade(correct: correct) } }
                            .timelineInkPassThrough()
                            .padding(.horizontal, 20)
                            .padding(.bottom, 16)
                    }
                    actions
                        .timelineInkPassThrough()
                        .padding(.trailing, layout.isPad ? 28 : 20)
                        .padding(.bottom, layout.isPad ? 32 : (showsSelfGradeBar ? 92 : 16))
                        // 書いている間はボタンを薄くして、下に書いた字を透かす。
                        .opacity(isDrawing ? 0.35 : 1)
                        .opacity(isReviewing ? 0 : 1)
                        .allowsHitTesting(!isReviewing)
                }
                .overlay {
                    if isReviewing {
                        TimelineReviewCard(cards: store.reviewCards,
                                           onShoot: { store.openReviewCamera() },
                                           onLater: { store.postponeReview() })
                    }
                }
                .coordinateSpace(name: TimelineLiquidSpace.name)
                .onPreferenceChange(TimelineLiquidSlotKey.self) { frame in
                    guard let frame else { return }
                    liquid.setSlot(center: CGPoint(x: frame.midX, y: frame.midY), radius: frame.width / 2)
                }
                .onPreferenceChange(TimelineLiquidMarkKey.self) { frame in
                    liquid.markCenter = frame.map { CGPoint(x: $0.midX, y: $0.midY) }
                    if let frame { liquid.markRadius = frame.width / 2 }
                }
                .offset(y: layout.isPad ? followOffset : 0)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TimelineInkSpace.name)) } action: { inkArea = $0 }
                if !layout.isPad && showsNextStrip { nextStrip }
            }
            // iPad の下の帯(問題の列の下だけ。縦向きも横向きと同じ幅にする: 全幅だと右の書く面の下に中途半端に伸びていた。2026-12-05)。
            // 外の ZStack に直接置く。前は問題の欄の overlay に置いていて、面が画面の下端まで伸びず、帯の下にホームインジケータの高さの隙間が残っていた。
            if layout.isPad && showsNextStrip {
                nextStrip
                    .frame(width: TimelineLayout.stripWidth)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stripHeight = $0 }
                    .padding(.leading, TimelineLayout.stripLeading)
                    .offset(y: min(0, dragOffset) * 0.35)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            // iPad は縦向きも横向きも、問題のパネルの右に書いた線を残す(#176。前は縦向きの結果の画面で書く面を隠し、
            // 書いた答案を全幅の結果の列の中に出していた)。
            // iPhone の並びでは指で書かない(2026-12-14。答えは紙に書いて撮る)。書く面は木から外さず、見えなく・触れなくする
            // (iPad を Split View で狭めた時に、Apple Pencil で書いた線が消えないように。`placedInkLayer`)。
            if showsInk {
                placedInkLayer
                    .opacity(layout.isPad ? 1 : 0)
                    .allowsHitTesting(layout.isPad)
                    .accessibilityHidden(!layout.isPad)
            }
            // 撮るを引いている間の形と、単元のチップから伸びる一覧(書いた線や下の帯の上にも重ねる)。
            // 質問の画面は、iPad で右の欄になるので、タイムラインの外(AppRootView)で出す。
            // 撮った後のウォームアップ(iPhone): 左下の小さなカプセル。
            if !layout.isPad, let pill = store.warmupPillState {
                TimelineWarmupPill(state: pill, onOpen: { pageDetailAttemptID = $0 }, onRetake: { store.retakeWarmup() })
                    .padding(.leading, TimelineWarmupPill.leading)
                    .padding(.bottom, TimelineWarmupPill.bottom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .ignoresSafeArea(edges: .bottom)
                    .transition(.scale(scale: 0.6, anchor: .bottomLeading).combined(with: .opacity))
                    .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8), value: pill)
            }
            TimelinePullGlassLayer(pullOut: pullOut, cameraIsProminent: !layout.isPad)
            TimelinePullPanel(pullOut: pullOut, kind: .scope, closesOnOutsideTap: true, tintOpacity: 0.12) {
                TimelineScopeSheet(store: store, asDropdown: true)
            }
            .background(alignment: .topLeading) {
                // 一覧の中身の高さを測る(開き始めから、形を中身の高さで止めるため)。見えない写しを、開く間だけ置く。
                if pullOut.active == .scope, let width = pullOut.targets[.scope]?.rect.width {
                    TimelineScopeSheet(store: store, asDropdown: true) { scopeContentHeight = $0 }
                        .frame(width: width)
                        .hidden()
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
            }
        }
        // 指を通す区画は、画面全体(この ZStack)の座標で集め、書く面の位置を引いて書く面の座標に直す。
        .coordinateSpace(name: TimelineInkSpace.name)
        .onPreferenceChange(TimelineInkPassThroughKey.self) { inkPassThrough = $0 }
        .onPreferenceChange(TimelineInkFingerPassThroughKey.self) { inkFingerPassThrough = $0 }
        // 16 歳未満の保護者の同意: 版が上がった時の出し直しと、送れていない記録の送り直し(#76)。
        .modifier(GuardianConsentGate(isPad: layout.isPad, needsConsent: $needsGuardianConsent))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-screen")
        // 区切りの結果の画面: 区切りに届いた結果の画面で「次へ」を押すと、全画面で開く。予告があれば「続ける」で次の問題へ進む。
        // iPad のカードの後ろ: タイムライン(問題のパネル・書いた答案・道具)が見えたままだと、カードのまわりがごちゃつくので、
        // カードが出ている間はぼかして、地の色を重ねる。
        // 色も抜く(ぼかすだけだと、銅色の「次へ」が橙色の丸として残った)。
        .saturation(softensBehindGoalCard ? 0.35 : 1)
        .blur(radius: softensBehindGoalCard ? 24 : 0)
        .overlay { Theme.ground.opacity(softensBehindGoalCard ? 0.65 : 0).ignoresSafeArea().allowsHitTesting(false) }
        .animation(.easeInOut(duration: 0.3), value: softensBehindGoalCard)
        // iPhone は全画面。iPad は、中身の大きさのカードをタイムラインの上の真ん中に出す(全画面にすると、iPhone 1 画面分の
        // 中身のまわりに余白が大きく残った。2026-12-04)。カードの中の並びは iPhone と同じにする。カードの外を押しても閉じない。
        .fullScreenCover(item: Binding<TimelineGoalReached?>(get: { layout.isPad || pageResultID != nil ? nil : presentedGoal }, set: { _ in })) { goal in
            goalResultScreen(goal)
        }
        // このページの結果(iPhone): 全画面。区切りに届いた時の結果の画面と、解き方のステップも、この上で入れ替えて出す。
        .fullScreenCover(item: Binding<TimelinePageResultID?>(get: { pageResultID.map(TimelinePageResultID.init) }, set: { _ in })) { item in
            pageResultCover(item.id)
        }
        // 戻ってきた問題で 2 回目の「あとで」: 解き方のステップ(無ければ解説)。
        .fullScreenCover(item: Binding<TimelineShortcutRequest?>(get: { pageResultID == nil ? shortcutForCover : nil },
                                                                 set: { if $0 == nil { store.shortcutRequest = nil } })) { request in
            shortcutScreen(request)
        }
        .onChange(of: store.shortcutRequest) { _, request in
            // 近道の無い問題: 今の解説(質問の画面)を開く。
            guard let request, request.source == .later, let card = store.machine.cards[request.cardID],
                  TimelineShortcut(card.payload["shortcut"]) == nil else { return }
            store.shortcutRequest = nil
            explain(card)
        }
        .sheet(item: Binding<TimelinePageDetail?>(get: { pageResultID == nil ? pageDetailAttemptID.map(TimelinePageDetail.init) : nil },
                                                  set: { if $0 == nil { pageDetailAttemptID = nil } })) { item in
            pageDetailSheet(item.id)
        }
        // 戻った時のウォームアップ(iPhone): 大きなシート。下へ払っても閉じない。撮ったら左下のカプセルへ縮む。
        .sheet(isPresented: Binding(get: { !layout.isPad && store.isWarmupSheetPresented }, set: { store.isWarmupSheetPresented = $0 })) {
            TimelineWarmupSheet(cards: store.warmupCards) { isWarmupCameraPresented = true }
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .interactiveDismissDisabled(true)
                .presentationBackground(Theme.ground)
                .background {
                    ChatCameraPresentation(isPresented: $isWarmupCameraPresented, hint: "2問とも写るように撮ってください") { data in
                        Task { await store.submitWarmup(image: data) }
                    }
                }
        }
        .sheet(item: Binding<TimelineGoalReached?>(get: { layout.isPad ? presentedGoal : nil }, set: { _ in })) { goal in
            goalResultScreen(goal)
                .frame(minWidth: 480, idealWidth: 560, maxWidth: 560, minHeight: 520, idealHeight: 680, maxHeight: 680)
                .presentationSizing(.fitted)
                .presentationBackground(Theme.ground)
                .interactiveDismissDisabled()
        }
        .animation(.easeInOut(duration: Theme.Duration.standard), value: store.phase)
        .animation(problemTurnAnimation, value: store.currentID)
        // 保護者の同意を待っている間は始めない。同意すると id が変わり、ここで始める。
        .task(id: needsGuardianConsent) {
            guard !needsGuardianConsent else { return }
            // iPhone は 1 ページ(5 問)ずつ撮る。iPad は 1 問ずつのまま(2026-12-14)。
            store.usesPages = !layout.isPad
            #if DEBUG && targetEnvironment(simulator)
            if SimulatorFixtures.previewScreen != nil {
                // 初回の台帳の投入と画面の起動は別々の task で始まる。
                for _ in 0..<100 {
                    if (try? await store.ledger.read({ db in
                        try !WorkbookMachine(loading: db).units.isEmpty
                    })) == true || ProcessInfo.processInfo.arguments.contains("-workbook-empty") { break }
                    try? await Task.sleep(for: .milliseconds(40))
                }
            }
            #endif
            await store.start()
            #if DEBUG && targetEnvironment(simulator)
            if let screen = SimulatorFixtures.previewScreen, await openPreview(screen), !Task.isCancelled {
                SimulatorFixtures.previewReady()
            }
            #endif
        }
        #if DEBUG || STRUIS_INTERNAL
        // ChatGPT に送る時: 答案を書いている間も api.openai.com への接続を温めておき、送った時に切れた接続に載らないようにする
        // (2026-12-08: 書いている 1〜2 分の間に接続が黙って切れ、採点が 76〜85 秒かかった。`ChatGPTConnection`)。
        .task {
            await ChatGPTConnection.shared.keepWarm(isActive: {
                await MainActor.run { UIApplication.shared.applicationState == .active } && ChatGPTAccount.isActive
            })
        }
        #endif
        .onAppear {
            ink.onColumnPan = scrollProblem
            ink.onErasingChange = { isErasing = $0 }
        }
        .onChange(of: scenePhase) { _, phase in
            guard !needsGuardianConsent else { return }
            let draft = hasInk
            Task { await store.scenePhaseChanged(phase, hasDraft: draft) }
        }
        .onChange(of: showsNextStrip) { _, shows in
            if !shows { stripHeight = 0 }
        }
        .onChange(of: store.skipBannerAttemptID) { _, id in
            if id == nil { skipBannerFrame = nil }
        }
        .onChange(of: store.actionError) { _, error in
            if error == nil { errorBannerFrame = nil }
        }
        .onChange(of: reduceMotion, initial: true) { _, reduce in
            liquid.reduceMotion = reduce
            pullOut.reduceMotion = reduce
        }
        .onPreferenceChange(TimelinePullOriginKey.self) { origins in
            // 開いている(閉じている途中の)ものは、ボタンが消えても(iPad で書き始めると質問のボタンが消える)、
            // 最後の場所へ縮んで戻れるように場所を残す。
            var origins = origins
            if let kind = pullOut.active, origins[kind] == nil, let last = pullOut.origins[kind] { origins[kind] = last }
            pullOut.origins = origins
            pullOut.targets = TimelinePullTargets.current(isPad: layout.isPad, chip: origins[.scope], scopeContentHeight: scopeContentHeight)
        }
        .onChange(of: scopeContentHeight) { _, height in
            pullOut.targets = TimelinePullTargets.current(isPad: layout.isPad, chip: pullOut.origins[.scope], scopeContentHeight: height)
        }
        // 質問は、引き始めた時に画面を作って読み込みを始める(開ききった時に中身が出そろっているように)。
        .onChange(of: pullOut.fingerProgress) { _, progress in
            guard progress > 0 else { return }
            if pullOut.active == .ask, pullOut.question == nil, let card = store.current { pullOut.question = questionContext(card) }
            // カメラも、引き始めた時に起こしておく(枠が開いた時には、もう映っているように)。
            // 初回(許可をまだ聞いていない)は起こさず、許可のダイアログは枠が開いてから出す。
            if pullOut.active == .camera { ChatCameraWarmup.shared.prepare() }
        }
        .onChange(of: pullOut.active) { old, new in
            // 撮るを引いたけれど開かなかった: しばらくしたらカメラを止める。
            if old == .camera, new == nil, !isCameraPresented { ChatCameraWarmup.shared.cancelSoon() }
        }
        // カメラは、形が枠の大きさまで伸びたら本物のカメラに入れ替える(カメラ自体の出てくる動きは止める)。
        .onChange(of: pullOut.openRequest) { _, _ in
            switch pullOut.openedKind {
            case .camera?:
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { isCameraPresented = true }
            case .scope?: store.isScopeSheetPresented = true
            default: break
            }
        }
        // 単元の一覧: 選んだら(店の側で閉じたら)縮んで閉じる。外側を押して閉じたら、店の側も閉じる。
        .onChange(of: store.isScopeSheetPresented) { _, presented in
            if presented, pullOut.active == nil { pullOut.open(.scope) }
            if !presented, pullOut.active == .scope { pullOut.close(.scope) }
        }
        .onChange(of: pullOut.isOpen) { _, open in
            if !open, store.isScopeSheetPresented { store.isScopeSheetPresented = false }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: pullOut.commitFeedback)
        .onChange(of: store.phase, initial: true) { old, phase in
            switch phase {
            case .grading:
                liquid.startGrading()
            case .result:
                expandPanel()
                if case .grading = old { liquid.emerge(correct: store.lastAttempt?.verdict == "correct") } else if liquid.stage != .emerging { liquid.reset() }
            default:
                if liquid.stage != .idle { liquid.reset() }
            }
        }
        .onChange(of: store.currentID) { old, new in
            // 見直しに入る時は、書きかけの答えを預かる(見直しが終わってそのカードに戻ったら書き戻す)。
            if store.isInReview, reviewInkStash == nil, let old, old == store.reviewReturnID,
               let drawing = ink.canvas?.drawing, !drawing.strokes.isEmpty {
                reviewInkStash = TimelineInkStash(cardID: old, drawing: drawing)
            }
            clearInk()
            if !store.isInReview, let stash = reviewInkStash {
                reviewInkStash = nil
                if stash.cardID == new {
                    inkRestore = stash.drawing
                    hasInk = true
                }
            }
            problemScroll.scrollTo(edge: .top)
            expandPanel()
        }
        .background {
            ChatCameraPresentation(isPresented: $isCameraPresented, hint: isPageCapture ? "1ページ全体を撮ってください" : nil) { data in
                if let card = store.current, store.isPageCard(card) {
                    Task { await store.submitPage(image: data) }
                } else {
                    Task { await store.submit(image: data) }
                }
            }
        }
        .background {
            // 見直し: 違った問題を 1 問ずつ、閉じずに続けて撮る。
            ChatCameraPresentation(isPresented: Binding(get: { store.isReviewCameraPresented }, set: { store.isReviewCameraPresented = $0 }),
                                   batch: ChatCameraBatch(limit: max(1, store.reviewCameraCards.count), doneTitle: "見直す",
                                                          guides: store.reviewCameraCards.map { [$0.prompt, TimelineMath.plain($0.math)].filter { !$0.isEmpty }.joined(separator: " ") }) { photos in
                Task { await store.finishReview(photos: photos) }
            })
        }
        #if STRUIS_TIME_ATTACK
        .fullScreenCover(item: $timeAttack) { session in
            TimeAttackFlowView(session: session) { timeAttack = nil }
        }
        #endif
        #if DEBUG
        // 表示の確かめ用: 起動したら単元の一覧(または単元ホーム)を開いておく(画面を撮るため)。
        .task {
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-layout-stress-pin") {
                // 小単元のいちばん多い単元に固定する(起動時の範囲は、モックを入れる前に読まれるため)。
                try? await Task.sleep(for: .seconds(2))
                if let unit = store.workbook.orderedUnits().max(by: { store.subunitMarks($0.id).count < store.subunitMarks($1.id).count }) {
                    await store.setScope(unit.id)
                }
            }
            guard arguments.contains("-timeline-open-scope") || arguments.contains("-timeline-open-units") else { return }
            try? await Task.sleep(for: .seconds(arguments.contains("-layout-stress-pin") ? 6 : 3))
            if arguments.contains("-timeline-open-units") { onOpenUnits() } else { store.isScopeSheetPresented = true }
        }
        #endif
        .sheet(isPresented: Binding(get: { store.isStopSheetPresented }, set: { store.isStopSheetPresented = $0 })) {
            TimelineStopSheet(store: store)
                .presentationDetents([.medium])
                .presentationBackground(Theme.card)
        }
    }

    /// iPad で区切りの結果のカードが出ている間、後ろのタイムラインをぼかすか。
    private var softensBehindGoalCard: Bool {
        guard layout.isPad, presentedGoal != nil else { return false }
        #if DEBUG
        // 見比べ用(`STRUIS_GOAL_BACKDROP=plain`): ぼかさず、標準の暗くするだけの後ろにする。
        if ProcessInfo.processInfo.environment["STRUIS_GOAL_BACKDROP"] == "plain" { return false }
        #endif
        return true
    }

    private func goalResultScreen(_ goal: TimelineGoalReached) -> some View {
        let solved = goal.cardID.flatMap { store.machine.cards[$0] } ?? store.current
        let next = store.goalUpcoming
        let unit = solved.flatMap { store.unitProgress(for: $0)?.title }
        let intro = TimelineGoalIntro(goal: goal, card: next, step: store.stepUp, machine: store.machine,
                                      unit: next.flatMap { store.unitProgress(for: $0)?.title })
        let demo = showsReviewPreview && goal.skillID == "quad.vertex_form"
        let reviewID = demo ? "quad.expand" : next.flatMap { store.reviewSkillID($0) }
        let review = demo || (next.map { store.isReviewProblem($0) } ?? false)
        return TimelineGoalResultScreen(
            goal: goal, unitTitle: unit, formula: TimelineGoalFormula(solved?.math ?? ""), intro: review ? nil : intro,
            announcesReview: review, reviewSkillID: reviewID, previewWater: demo,
            nextLine: next.map { stripSource(for: $0).replacingOccurrences(of: "\n", with: " ") } ?? ""
        ) {
            Task {
                await store.goNext()
                if store.isReviewWalkthrough { reviewStarted = true }
            }
        }
        .navigationTransition(.zoom(sourceID: Self.goalResultZoomID, in: goalResultZoom))
    }

    /// 問題の列の右の余白。文字サイズが「さらに大きな文字」の時は、問題文が長くなって右下のボタン(質問・飛ばす・撮る)の
    /// 下まで伸びるので、ボタンの列の幅を空けて重ならないようにする(文字は縮めない。入らない分はスクロールで読む)。
    private var contentTrailing: CGFloat {
        guard dynamicTypeSize.isAccessibilitySize else { return 24 }
        return 104
    }

    /// 問題の欄。iPhone は上の帯と下の帯の間の列。iPad は、紙の上に浮かぶ問題のパネル(#176)。パネルの下端は「次」の帯の
    /// すぐ上に留める(横向きは帯が問題の欄に重なるので帯の高さを空け、縦向きは帯が欄の下にあるので少し空けるだけ)。
    @ViewBuilder
    private var contentArea: some View {
        if layout.isPad {
            // パネルの形の場所(書く面の座標)を受け取り、書く面のその部分を抜く(パネルの上に書いた線が重ならないように)。
            TimelineProblemPanel(height: $panelHeight, collapsedLine: collapsedLine, onFrameChange: { panelFrame = $0 }) {
                content
                    .padding(.horizontal, TimelineLayout.panelInset)
                    .padding(.bottom, 10)
            }
            .padding(.leading, TimelineLayout.panelLeading)
            .padding(.top, 8)
            .padding(.bottom, layout.isPad ? stripHeight + 8 : 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        } else {
            // 目印を上に送っている間は、問題の中身だけが指に付いて上がる。問題が替わる時に上へ抜ける問題と一緒に、
            // 上の帯(単元・解く範囲)に重ならないように、問題の欄の外は描かない(前は欄ごと上がって帯に重なっていた)。
            ZStack(alignment: .topLeading) {
                problemColumn { content }
                    .offset(y: turnOffset)
                if let next = turnPreview {
                    problemColumn { nextProblemPreview(next) }
                        .offset(y: problemAreaHeight + turnOffset)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { problemAreaHeight = $0 }
            .clipped()
        }
    }

    /// 畳んだパネルの帯に出す 1 行: 太字の問い(問題文の最後の行。条件を改行して並べた問題文では、問いは最後の行に来る)。
    /// 計算のカードで式があれば、式も続ける。
    private var collapsedLine: String {
        guard let card = store.current else { return store.phase == .waiting ? "問題を用意しています" : "" }
        let asked: String = card.kind == "solve" && !card.question.isEmpty ? card.question : card.prompt
        let last: String = asked.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty } ?? ""
        let line: String = card.kind == "solve" ? TimelineCards.problemLine(prompt: last, math: card.math) : last
        return TimelineRichText.source(line)
    }

    /// 新しい問題と結果は、パネルを広げて出す(#176。前の問題で畳んでいても広げる。結果は、液体の ○ がパネルの中の印に降りるため)。
    private func expandPanel() {
        guard panelHeight != nil else { return }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.86)) { panelHeight = nil }
    }

    /// 書く面から、問題のパネルと、お知らせ・飛ばしたあとの帯を抜く。パネルは書く面より下にあるので、抜かないと書いた線が
    /// パネルの文に重なる。帯はレイアウトでは上の帯の下にあるが、iPad の書く面は画面全体に乗るので、抜かないと残った答案が
    /// お知らせの文字の上に出る(#172)。
    @ViewBuilder
    private func inkMask(size: CGSize) -> some View {
        if layout.isPad, panelFrame != nil || skipBannerFrame != nil || errorBannerFrame != nil {
            Rectangle()
                .fill(Color.black)
                .overlay(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        if let panel = panelFrame { inkHole(panel, radius: TimelineLayout.panelCorner) }
                        if let frame = skipBannerFrame { inkHole(frame, radius: 18) }
                        if let frame = errorBannerFrame { inkHole(frame, radius: 14) }
                    }
                    .blendMode(.destinationOut)
                }
                .compositingGroup()
                .frame(width: size.width, height: size.height)
        } else {
            Rectangle().frame(width: size.width, height: size.height)
        }
    }

    private func inkHole(_ frame: CGRect, radius: CGFloat) -> some View {
        let local = frame.offsetBy(dx: -inkOrigin.x, dy: -inkOrigin.y)
        return RoundedRectangle(cornerRadius: radius, style: .continuous)
            .frame(width: max(local.width, 0), height: max(local.height, 0))
            .offset(x: local.minX, y: local.minY)
    }

    // MARK: 上端

    private var topBar: some View {
        HStack {
            Button(action: onOpenUnits) {
                Label("単元", systemImage: TimelineSymbol.units)
                    .font(Typography.sans(size: 16, weight: .bold))
                    // 文字サイズを大きくしても「単」「元」で折らない(隣の「解く範囲」が縮む)。
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .foregroundStyle(Theme.primaryText)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .timelineInkPassThrough()
            .accessibilityIdentifier("timeline-units-button")
            scopeChip
            if layout.isPad {
                // iPad: 「今日」は「単元」の隣に置き、右上は書く道具にする。
                todayCount.padding(.leading, 16)
                goalDots.padding(.leading, 6)
                #if STRUIS_TIME_ATTACK
                timeAttackButton.padding(.leading, 8)
                #endif
                Spacer()
                if showsInkTools { inkTools }
            } else {
                Spacer()
                goalDots
                #if STRUIS_TIME_ATTACK
                timeAttackButton
                #endif
                todayCount
            }
        }
        // iPad: 書く道具(44pt)が出入りしても、上の帯の高さを変えない。
        .frame(minHeight: layout.isPad ? 44 : nil)
        .padding(.top, layout.isPad ? 8 : 0)
        // 下に引いたら、やめようとしたとみなしてシートを出す。
        // iPad で書く面を出している間は付けない。書く面は上の帯の上にも乗っていて、この引く操作が帯の中の触れを
        // 先に取ると、帯で書き始めた Apple Pencil の線が帯の下端から始まって見えた(2026-12-11、iPad mini 実機。
        // 線は上の帯の下端でそろって切れていた)。やめるシートは「今日 n問」から開ける。
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 30).onEnded { value in
            if value.translation.height > 80 { store.isStopSheetPresented = true }
        }, isEnabled: !(layout.isPad && showsInk))
    }

    #if STRUIS_TIME_ATTACK
    /// タイムアタック(#133): 今の分野のいちばん基礎の5問を、紙に解いて最後に1枚撮るまでの時間で競う。
    @ViewBuilder
    private var timeAttackButton: some View {
        if let unit = TimelineTurns.currentUnit(workbook: store.workbook, timeline: store.machine) {
            Button {
                let context = TimelineTurns.sharedContext(workbook: store.workbook, timeline: store.machine)
                timeAttack = TimeAttackSession(mode: .own(unitTitle: unit.title, context: context), transport: AppTimeAttackTransport())
            } label: {
                Image(systemName: "stopwatch")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .frame(width: 40, height: 40)
                    .background(Theme.card, in: Circle())
                    .overlay(Circle().stroke(Theme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .timelineInkPassThrough()
            .accessibilityLabel("タイムアタック")
            .accessibilityIdentifier("timeline-time-attack")
        }
    }
    #endif

    /// タイムアタックの画面を上に重ねているか(延期中は常に false)。
    private var isTimeAttackPresented: Bool {
        #if STRUIS_TIME_ATTACK
        TimeAttackPresence.shared.isPresented
        #else
        false
        #endif
    }

    /// 解く範囲のチップ: 「おまかせ ⌄」、固定中は銅の「微分積分 ✕」(✕ でおまかせに戻す)。
    @ViewBuilder
    private var scopeChip: some View {
        if let unit = store.pinnedUnit {
            HStack(spacing: 0) {
                Text(unit.displayTitle)
                    .font(Typography.sans(size: 15, weight: .bold))
                    .lineLimit(1)
                    .foregroundStyle(Theme.primaryText)
                    .padding(.leading, 14).padding(.trailing, 4)
                    .frame(height: 40)
                    .contentShape(Rectangle())
                    .timelinePullGesture(pullOut: pullOut, kind: .scope, isDragging: $isScopeDragging)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("解く範囲: \(unit.displayTitle)")
                    .accessibilityHint("タップまたは下に引いて開く")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { pullOut.open(.scope) }
                    .accessibilityIdentifier("timeline-scope-chip")
                Button { Task { await store.setScope(nil) } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 36, height: 40)
                }
                .accessibilityLabel("固定を外す")
                .accessibilityIdentifier("timeline-scope-clear")
            }
            .buttonStyle(.plain)
            // 下に引くと、このチップが単元の一覧の形まで伸びる。
            .glassEffect(.regular.tint(Theme.accentColor.opacity(0.22)).interactive(), in: Capsule())
            .timelinePullOrigin(.scope)
            .opacity(pullOut.active == .scope ? 0 : 1)
            .timelineInkPassThrough()
        } else {
            HStack(spacing: 4) {
                Text("おまかせ").lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
            }
            // 上の帯が詰まっても縮めない。縮むと「おま/かせ」と 2 行に折れた(2026-12-16)。
            .fixedSize()
            .font(Typography.sans(size: 15, weight: .medium))
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .glassEffect(.regular.tint(Theme.accentColor.opacity(0.10)).interactive(), in: Capsule())
            .timelinePullOrigin(.scope)
            .opacity(pullOut.active == .scope ? 0 : 1)
            .contentShape(Capsule())
            .timelinePullGesture(pullOut: pullOut, kind: .scope, isDragging: $isScopeDragging)
            .timelineInkPassThrough()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("解く範囲: おまかせ")
            .accessibilityHint("タップまたは下に引いて開く")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { pullOut.open(.scope) }
            .accessibilityIdentifier("timeline-scope-chip")
        }
    }

    /// 直近 5 問の ○×(2026-12-09)。区切りの判定(直近5問中4問 ○)は変えない。
    /// 押すと、知識グラフの画面が開く。カードのスキルが知識グラフに無い時は出さない。
    @ViewBuilder
    private var goalDots: some View {
        if let card: TimelineCardRecord = store.current, let dots: [TimelineGoalDot] = goalDotValues(card) {
            TimelineGoalDotsButton(dots: dots, unitTitle: store.unitProgress(for: card)?.title) { skillTree(card) }
                // 区切りの結果の画面は、この点の列から広がって開き、閉じる時はここへ戻る。
                .matchedTransitionSource(id: Self.goalResultZoomID, in: goalResultZoom)
        }
    }

    private static let goalResultZoomID: String = "timeline-goal-result"

    /// 区切りの結果の画面に出す材料。出していない時は nil。
    private var presentedGoal: TimelineGoalReached? { store.isGoalScreenPresented ? store.goalReached : nil }

    private func goalDotValues(_ card: TimelineCardRecord) -> [TimelineGoalDot]? {
        // スキルの名前を伏せるカード(不意打ちの確かめなど)は、解いている間は点を出さない(点を押すと、知識グラフでスキルの名前が見える)。
        if !isResult, store.hidesSkillIdentity(of: card) { return nil }
        // 答えた直後は、その答案で ○× が付いたスキルの点を出す(区切りに届いた時に、点が全部埋まって見える)。
        guard let dots: [TimelineGoalDot] = store.machine.goalDots(for: card, answeredBy: isResult ? store.lastAttempt?.id : nil) else { return nil }
        #if DEBUG
        if TimelineSkillDropsDemo.isEnabled { return TimelineSkillDropsDemo.goalDots }
        #endif
        return dots
    }

    /// 今のカードのスキルと、前提の線でつながるスキル全体(知識グラフの画面)。
    private func skillTree(_ card: TimelineCardRecord) -> TimelineSkillDropGraph? {
        guard let graph: TimelineSkillDropGraph = store.machine.skillDropGraph(for: card, wide: true) else { return nil }
        #if DEBUG
        if TimelineSkillDropsDemo.isEnabled { return TimelineSkillDropsDemo.apply(graph) }
        #endif
        return graph
    }

    private var todayCount: some View {
        Button { store.isStopSheetPresented = true } label: {
            Text("今日 \(store.answeredToday)問").font(Typography.sans(size: 15, weight: .medium)).foregroundStyle(Theme.secondaryText).monospacedDigit()
        }
        .buttonStyle(.plain)
        .timelineInkPassThrough()
        .accessibilityIdentifier("timeline-today-count")
    }

    /// iPad の右上の書く道具は、書ける間だけ出す(採点中・結果では書き足せない)。
    private var showsInkTools: Bool {
        guard showsInk else { return false }
        return store.phase == .solving
    }

    /// iPad の右上の書く道具: 「1つ戻す」・「全部消す」(書くまでは薄く押せない)。縮めた時は「元の大きさ」。
    /// 左端の「ペン/消しゴム」で持ち替える(標準の道具パレットは答案に重なるので出さない。`TimelineInkController`)。
    private var inkTools: some View {
        HStack(spacing: 10) {
            if layout.isPad {
                Button { ink.setErasing(!isErasing) } label: {
                    Image(systemName: isErasing ? TimelineSymbol.eraser : TimelineSymbol.pen)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isErasing ? Theme.onAccent : Theme.primaryText)
                        .frame(width: 44, height: 44)
                        .background(isErasing ? Theme.accentColor : Theme.card, in: Circle())
                        .overlay(Circle().stroke(Theme.hairline, lineWidth: 1))
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(isErasing ? "消しゴム" : "ペン")
                .accessibilityHint("押すとペンと消しゴムを持ち替える")
                .accessibilityIdentifier("timeline-ink-eraser")
            }
            if isInkZoomed {
                Button("元の大きさ") { ink.resetZoom() }
                    .font(Typography.sans(size: 13, weight: .bold))
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 14).frame(height: 44)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
                    .accessibilityIdentifier("timeline-ink-zoom-reset")
            }
            inkToolButton(symbol: TimelineSymbol.undo, label: "1つ戻す", identifier: "timeline-ink-undo") { ink.undo() }
            inkToolButton(symbol: TimelineSymbol.clear, label: "全部消す", identifier: "timeline-ink-clear") { ink.clear() }
        }
        .buttonStyle(.plain)
        .timelineInkPassThrough()
        .opacity(isDrawing ? 0.35 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-ink-tools")
    }

    private func inkToolButton(symbol: String, label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
                .frame(width: 44, height: 44)
                .background(Theme.card, in: Circle())
                .overlay(Circle().stroke(Theme.hairline, lineWidth: 1))
                .opacity(hasInk ? 1 : 0.4)
        }
        .disabled(!hasInk)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    /// iPad: まだ何も書いていない時、紙の真ん中に ✎「どこにでも書けます」(押せない飾り)。
    private var showsInkHint: Bool {
        layout.isPad && showsInkTools && !hasInk && !isInkZoomed
    }

    private var inkHint: some View {
        let hint = VStack(spacing: 8) {
            Image(systemName: TimelineSymbol.pencil).font(.system(size: 26, weight: .medium))
            Text("どこにでも書けます").font(Typography.sans(size: 15, weight: .medium))
        }
        .foregroundStyle(Theme.tertiaryText)
        // 縦向きも横向きも、問題のパネルの右の紙の真ん中(#176)。
        return hint.frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.leading, TimelineLayout.panelLeading + (panelFrame?.width ?? TimelineLayout.panelWidth))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline-ink-hint")
    }

    // MARK: 中身

    @ViewBuilder
    private var content: some View {
        switch store.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .guide:
            guide
        case .waiting:
            VStack(alignment: .leading, spacing: 12) {
                ProgressView()
                Text("問題を用意しています").font(Typography.sans(size: 17, weight: .bold)).foregroundStyle(Theme.primaryText)
                // AI が今していること(実際に届いた出来事)と、出来事が来ない時の事実。1 分を超えたら「止める」を出す。
                if let batchID = store.awaitedBatchID {
                    TurnLiveLine(keys: [TurnActivityKey.target(batchID)], onStop: { Task { await store.stopBatch() } })
                        .frame(maxWidth: 320, alignment: .leading)
                        .accessibilityIdentifier("timeline-waiting-live")
                }
            }
            .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-waiting")
        case .batchFailed(let reason):
            VStack(alignment: .leading, spacing: 12) {
                Text(TimelineTurns.batchFailure).font(Typography.sans(size: 17, weight: .bold)).foregroundStyle(Theme.primaryText)
                let shown: String = TimelineTurns.batchFailureReason(reason)
                if !shown.isEmpty { Text(shown).font(Typography.micro).foregroundStyle(Theme.secondaryText).lineLimit(3) }
                Button("もう一度") { Task { await store.retryBatch() } }.struisPrimaryButton().accessibilityIdentifier("timeline-batch-retry")
            }
            .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-batch-failed")
        case .limitReached(let denial):
            // 利用枠で止まった(#78): 新しいカードは出さず、案内のシートへ。閉じた後もここから開き直せる。
            VStack(alignment: .leading, spacing: 12) {
                Text(denial == .noPlan ? "お試しの3問を使い切りました" : "今週の利用枠を使い切りました")
                    .font(Typography.sans(size: 17, weight: .bold)).foregroundStyle(Theme.primaryText)
                Text(denial == .noPlan ? "続けるには、プランを選んでください。" : "枠が戻るか、プランを上げると、次の問題を出します。")
                    .font(Typography.micro).foregroundStyle(Theme.secondaryText)
                Button(denial == .noPlan ? "プランを選ぶ" : "利用枠を見る") { store.openUsageLimit() }
                    .struisPrimaryButton().accessibilityIdentifier("timeline-usage-limit-open")
            }
            .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-usage-limit")
        case .finished:
            VStack(alignment: .leading, spacing: 16) {
                Text("今日はここまで").font(Typography.sans(size: 26, weight: .bold))
                Text("✓ \(store.answeredToday) 問").font(Typography.sans(size: 17, weight: .medium)).foregroundStyle(Theme.secondaryText)
                Button("続ける") { store.resumeAfterFinish() }.struisPrimaryButton().accessibilityIdentifier("timeline-resume")
            }
            .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-finished")
        case .dip(_, let trigger):
            TimelineDipChoiceView(store: store, trigger: trigger)
        case .toy:
            TimelineToyView(store: store)
        case .howto:
            if let card = store.current { TimelineHowtoView(card: card, store: store) { ask(card) } }
        case .result:
            if let card = store.current, let attempt = store.lastAttempt {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        TimelineResultView(card: card, attempt: attempt, store: store)
                        // iPhone は結果の画面で書く面を出さないので、送った手書きに赤ペンを重ねてここに出す(赤ペンがある時だけ)。
                        // iPad は縦向きも横向きも、書いた線を問題のパネルの右の紙に残し、赤ペンもそこに重ねる(#176)。
                        if !layout.isPad, let answer = store.inkAnswer(attempt.id) {
                            let marks = store.redPen(attempt.id)
                            if !marks.isEmpty { TimelineRedPenPaper(answer: answer, marks: marks) }
                        }
                        if attempt.verdict == "wrong", store.isStuck(card) {
                            // 2日続けて同じ所で止まった: 直近の答案をすべて渡して、質問(チューターとの会話)で一緒に考える。
                            Button { askWithHistory(card) } label: {
                                Label("質問で一緒に考える", systemImage: TimelineSymbol.ask)
                            }
                            .struisSecondaryButton()
                            // iPad は結果の画面でも書く面が上に乗る(スクロールできる)ので、ボタンには指を通す。
                            .timelineInkPassThrough()
                            .accessibilityIdentifier("timeline-stuck-ask")
                        }
                    }
                    .padding(.trailing, layout.isPad ? 0 : 60).padding(.bottom, 24)
                }
                .scrollIndicators(isResultScrolling ? .visible : .hidden)
                .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height > $0.containerSize.height + 1 } action: { _, value in
                    isResultScrolling = value
                }
                // iPad は結果の画面でも書く面(見るだけ)が上に乗り、指を全部受けて紙のスクロールに使う。そのままだと結果の列が
                // 入りきらない時に解説の続きが読めない(2026-11-11)。入りきらない時だけ、列の上の指は書く面に渡さず列のスクロールに使う。
                // 結果の画面では書き足せないので、Apple Pencil も列に通してよい。書いた線が文に重なった時は、列を動かしてずらせる。
                .timelineInkPassThrough(isEnabled: isResultScrolling)
            }
        case .pageResult:
            // 全画面のカバー(`pageResultCover`)で出す。後ろは空けておく。
            Color.clear
        case .grading(let id) where store.machine.pages[id] != nil:
            TimelineCapturedPageView(capturePath: store.machine.pages[id]?.capturePath)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .solving, .grading:
            if let card = store.current {
                // 問題の列は、上の帯と下の帯の間にだけ置く(2026-11-10)。前は列が画面より高いと縦の並び全体がはみ出し、
                // 上の帯がステータスバーの下へ、下の帯が画面の下へ押し出された。文字サイズの設定(Dynamic Type)を大きくした人の
                // 文字は縮めず、入らない時は列の中をスクロールにする。スクロールしている間は、列の上の指は書く面に渡さずスクロールに
                // 使う(Apple Pencil はそのまま書ける。`TimelinePassThroughCanvas.fingerPassThrough`)。
                // 選んで答えるカード(間違い探し・次の一手 など)も同じ列に置く。前は列をスクロールにせず、問題文が長い時や文字サイズの
                // 設定が大きい時に、選ぶ行が下の帯の下に隠れて選べなかった(2026-11-14、元の問題文を太字にして高くなったのに合わせて直した)。
                // `scrollDisabled` は使わない。中の並べ替えのカードの List(高さを決めてあり、行が折り返すと中でスクロールする)まで
                // 止まり、下の手順を並べ替えられなくなる(Codex のレビューの指摘)。入りきる時は `.basedOnSize` で動かない。
                GeometryReader { proxy in
                    ScrollView {
                        solvingCard(card, height: proxy.size.height).frame(minHeight: proxy.size.height, alignment: .top)
                    }
                    // 収まる時は先頭のチップが押下で広がる分を切り取らない。
                    .scrollClipDisabled(!isProblemScrolling)
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(isProblemScrolling ? .visible : .hidden)
                    .scrollPosition($problemScroll)
                    .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height > $0.containerSize.height + 1 } action: { _, value in
                        isProblemScrolling = value
                    }
                    .onScrollGeometryChange(for: CGSize.self) { geometry in
                        CGSize(width: geometry.contentOffset.y, height: max(0, geometry.contentSize.height - geometry.containerSize.height))
                    } action: { _, value in
                        problemOffset = value.width
                        problemMaxOffset = value.height
                    }
                }
                .timelineInkFingerPassThrough(isEnabled: isProblemScrolling)
                // 問題が替わったら、前の問題は上へ抜け、次の問題は下から上がる(上に送ったと分かるように。2026-12-16、
                // 前は同じ場所で薄く入れ替わるだけで、送ったのか分かりにくかった)。動きを減らす設定では入れ替えるだけ。
                .id(card.id)
                .transition(problemTurn)
                .overlay {
                    if case .grading = store.phase {
                        Color.clear.contentShape(Rectangle())
                    }
                }
            }
        }
    }

    /// 書く面が受けた列の上の指の動きで、問題の列をスクロールする。指を離した時は、離した速さの分だけ滑らせる。
    private func scrollProblem(_ pan: TimelineColumnPan) {
        func clamp(_ y: CGFloat) -> CGFloat { min(max(0, y), problemMaxOffset) }
        switch pan {
        case .began:
            problemPanStart = problemOffset
        case .changed(let translation):
            problemScroll.scrollTo(y: clamp(problemPanStart - translation))
        case .ended(let translation, let velocity):
            let target: CGFloat = clamp(problemPanStart - translation - velocity * 0.25)
            withAnimation(.easeOut(duration: 0.35)) { problemScroll.scrollTo(y: target) }
        }
    }

    // MARK: 自分で丸付け(iPhone)

    /// 見直しのカードを出している(iPhone で付けた × は、iPad でも見直せる)。
    private var isReviewing: Bool { store.isReviewCardPresented && !store.reviewCards.isEmpty && !store.isInReview }

    /// 答えを見た後の ○× を出すか。
    private var showsSelfGradeBar: Bool {
        guard !layout.isPad, !isReviewing, case .solving = store.phase, store.isAnswerRevealed, let card = store.current else { return false }
        return store.canSelfGrade(card)
    }

    private var showsReviewChip: Bool { !store.usesPages && !store.reviewPendingIDs.isEmpty && !isReviewing && !store.isInReview }

    private var reviewChip: some View {
        TimelineReviewChip(count: store.reviewPendingIDs.count) { store.openReview() }
            // iPad では書く面が上の帯まで覆うので、チップは指を通す。
            .timelineInkPassThrough()
    }

    /// 目印を上に送っている間、指に付いて上がる量(iPad)。
    private var followOffset: CGFloat { min(0, dragOffset) * 0.35 }

    /// iPhone の問題の欄の余白と置き方(今の問題と、下から上がってくる次の問題で同じにする)。
    private func problemColumn<Content: View>(@ViewBuilder _ column: () -> Content) -> some View {
        column()
            .padding(.leading, 24)
            .padding(.trailing, contentTrailing)
            .padding(.top, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 下から指に付いて上がってくる次の問題(進めている間は、進める先として決めた問題)。次が無い時は出さない。
    private var turnPreview: TimelineCardRecord? {
        if let turningToID { return store.machine.cards[turningToID] }
        guard dragOffset < 0, canAdvance, let next = store.upcoming, next.id != store.currentID else { return nil }
        return next
    }

    /// iPhone: 今の問題が上がる量。次の問題がある時は指にそのまま付ける。無い時は少しだけ動かす(進めない手応え)。
    private var turnOffset: CGFloat {
        turnPreview == nil ? followOffset : min(0, dragOffset)
    }

    /// 下から上がってくる次の問題(解く時と同じ並び。押せない)。ページの間は次の番号を付ける。
    private func nextProblemPreview(_ next: TimelineCardRecord) -> some View {
        let number: Int? = isPageCardShown && !isPageLast ? (store.pageNumber ?? 0) + 1 : nil
        return VStack(alignment: .leading, spacing: 14) {
            TimelineProblemView(card: next, store: store, figureTrailing: 64, figureAvailableHeight: problemAreaHeight,
                                pageNumber: number, returnedFrom: nil)
            Spacer(minLength: 0)
        }
    }

    /// 問題が替わる時の動き(上へ送る向き)。
    private var problemTurn: AnyTransition {
        // 指で送りきった時は、次の問題はもう上がりきっているので、入れ替えるだけ。
        if turningToID != nil { return .identity }
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .offset(y: 160).combined(with: .opacity),
                           removal: .offset(y: -160).combined(with: .opacity))
    }

    private var problemTurnAnimation: Animation? {
        // 指で送りきった時は、入れ替えを動かさない(動かすと、前の問題が動きの間だけ残り、上がってきた問題に重なって見えた)。
        if turningToID != nil { return nil }
        return reduceMotion ? .easeInOut(duration: Theme.Duration.standard) : .spring(response: 0.42, dampingFraction: 0.88)
    }

    /// 解いている間の問題の列。
    private func solvingCard(_ card: TimelineCardRecord, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // 図は右下のボタンの列(質問・飛ばす・答え・撮る)と重なる高さに来るので、その幅を空ける(2026-11-19 の画面の確かめ)。
            TimelineProblemView(card: card, store: store, selfGrades: !layout.isPad && store.canSelfGrade(card),
                                figureTrailing: layout.isPad ? 0 : 64, figureAvailableHeight: height,
                                pageNumber: store.pageNumber, returnedFrom: store.returnedFromNumber)
            if !layout.isPad, store.isAnswerRevealed, store.canSelfGrade(card) {
                TimelineAnswerCard(text: store.answerText(card))
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            if TimelineCards.Kind(rawValue: card.kind)?.needsReading ?? true {
                if card.kind != "solve" { TimelineWritingPrompt(card: card) }
                Spacer(minLength: 0)
                footnote(card)
            } else {
                TimelineInteractiveCard(card: card, store: store).id(card.id).padding(.trailing, layout.isPad ? 0 : 64)
                Spacer(minLength: 0)
            }
        }
    }

    /// 左下: 前に解いた印(「↺ 2日前 ○」)。通し番号(「No. 7」)は、ほかのどこにも使っていない数字だったので外した。
    private func footnote(_ card: TimelineCardRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch store.badge {
            case .resume?:
                Label("昨日", systemImage: TimelineSymbol.past)
            case .history(let days)?:
                HStack(spacing: 6) {
                    Label(days <= 1 ? "昨日" : "\(days)日前", systemImage: TimelineSymbol.past)
                    TimelineMark(correct: true, size: 11)
                }
            default:
                EmptyView()
            }
        }
        .font(Typography.sans(size: 14, weight: .medium))
        .foregroundStyle(Theme.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, layout.isPad ? 0 : 90)
    }

    /// 指で書く面を出すか(読み取りで採点するカードを解いている間と、速攻)。
    private var showsInk: Bool {
        if isReviewing { return false }
        switch store.phase {
        case .solving, .grading:
            guard let card = store.current else { return false }
            return TimelineCards.Kind(rawValue: card.kind)?.needsReading ?? true
        case .result:
            // iPad は、送った手書きを結果の右にそのまま残す(書き足しはできない)。撮って送った時は書いた線が無いので出さない。
            guard layout.isPad, hasInk, let card = store.current else { return false }
            return TimelineCards.Kind(rawValue: card.kind)?.needsReading ?? true
        default:
            return false
        }
    }

    /// 書く面を置く。iPad は画面の上端から下端まで、端から端まで覆う(上の帯の横の余白やホームインジケータの所にも書ける)。
    /// iPhone の並びは、上の帯と下の帯の間(`inkArea`)。上の帯・右下の縦並び・下の帯のボタンと、問題の中のボタンには
    /// 指を通す(`timelineInkPassThrough`)。
    /// 並びで置き場所(ビューの木の位置)を変えない。Split View で幅を変えて iPad と iPhone の並びが入れ替わっても、
    /// 同じ書く面のまま大きさだけ変わるので、書いた答案が消えない(置き場所を分けると書く面が作り直され、線が消える)。
    /// GeometryReader で包み、書く面の大きさが画面の並びを押し広げないようにする(iPad から狭めた直後は `inkArea` に
    /// 前の幅が残っていて、そのまま置くと画面全体がウィンドウより広がり、その広さで測り直して戻らなくなった)。
    private var placedInkLayer: some View {
        GeometryReader { proxy in
            let area: CGRect = layout.isPad ? CGRect(origin: .zero, size: proxy.size) : inkArea
            inkLayer
                .frame(width: area.width, height: area.height)
                .mask { inkMask(size: area.size) }
                .position(x: area.midX, y: area.midY)
        }
        .ignoresSafeArea(edges: layout.isPad ? .all : [])
    }

    /// 書く面(枠は置かない)。iPhone の並びでは見えなく・触れなくしてある(2026-12-14)。
    private var inkLayer: some View {
        ZStack(alignment: .bottomLeading) {
            TimelineInkCanvas(hasInk: $hasInk, isDrawing: $isDrawing, isZoomed: $isInkZoomed, controller: ink,
                              passThrough: inkPassThrough.map { $0.offsetBy(dx: -inkOrigin.x, dy: -inkOrigin.y) },
                              fingerPassThrough: inkFingerPassThrough.map { $0.offsetBy(dx: -inkOrigin.x, dy: -inkOrigin.y) },
                              // 単元ホームやタイムアタックを上に重ねている間は、iPad の道具パレットを隠す(ウィンドウの一番上に出て操作を塞ぐため)。
                              showsToolPicker: layout.isPad && showsInkTools && !isCovered && !isTimeAttackPresented,
                              isReadOnly: isResult, restore: inkRestore)
                .id(inkGeneration)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // 結果の画面では、書き足しはできないがスクロールと拡大縮小はできる(採点中は触らせない)。
                .allowsHitTesting(!isGrading)
            // 結果の画面: 書く面の上に赤ペンの層(生徒の線とは別の層)。
            if isResult, let attempt = store.lastAttempt {
                TimelineRedPenLayer(marks: store.redPen(attempt.id), viewport: ink.viewport)
            }
        }
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named(TimelineInkSpace.name)).origin } action: { inkOrigin = $0 }
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 16) {
            TimelineChip(text: "はじめに", symbol: TimelineSymbol.new, tinted: true)
            Text("まず、勉強する単元を作りましょう").font(Typography.sans(size: 24, weight: .bold)).foregroundStyle(Theme.primaryText)
            Text("教科書のページや、いま習っている所を教えてください。そこから1問ずつ、タイムラインに出していきます。")
                .font(Typography.sans(size: 15, weight: .medium)).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button { coordinator.createUnit() } label: {
                Label("単元を作る", systemImage: "plus")
                    .font(Typography.sans(size: 16, weight: .bold))
                    .padding(.horizontal, 22).padding(.vertical, 14)
                    .foregroundStyle(Theme.onAccent)
                    .background(Theme.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline-guide-create-unit")
        }
        .padding(.trailing, 40)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-guide")
    }

    // MARK: 右下の縦並び

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 22) {
            switch store.phase {
            case .solving:
                if let card = store.current {
                    if TimelineCards.Kind(rawValue: card.kind)?.needsReading ?? true, layout.isPad {
                        // iPad は書くのが先: 「送る」を同じ場所に置いておき、書くまでは押せない。書いた後は 撮る・送る。
                        if !hasInk {
                            askPullButton
                            TimelineActionButton(symbol: TimelineSymbol.skip, label: "飛ばす", identifier: "timeline-skip") { Task { await store.skip() } }
                        }
                        cameraPullButton(prominent: false)
                        TimelineSendButton(liquid: liquid, diameter: TimelineLayout.sendDiameter, isEnabled: hasInk) { sendInk() }
                    } else if store.isPageCard(card) {
                        pageColumn(card)
                    } else if TimelineCards.Kind(rawValue: card.kind)?.needsReading ?? true {
                        askPullButton
                        if store.canSelfGrade(card) {
                            // 自分で丸付け: 答えを見るのが先。撮るのは、合っていても解説を見たい時に残す。
                            // 銅色の「答え」は列のいちばん下に置く(前は「撮る」の上で、主なボタンが列の途中に来ていた。結果の画面の
                            // 「次へ」や、撮るのが先のカードの「撮る」と同じ、いちばん下に揃える)。
                            if !store.isAnswerRevealed {
                                TimelineActionButton(symbol: TimelineSymbol.skip, label: "飛ばす", identifier: "timeline-skip") { Task { await store.skip() } }
                            }
                            cameraPullButton(prominent: false)
                            if !store.isAnswerRevealed {
                                TimelineActionButton(symbol: TimelineSymbol.answer, label: "答え", prominent: true, identifier: "timeline-answer") {
                                    withAnimation(.easeInOut(duration: Theme.Duration.standard)) { store.revealAnswer() }
                                }
                            }
                        } else {
                            TimelineActionButton(symbol: TimelineSymbol.skip, label: "飛ばす", identifier: "timeline-skip") { Task { await store.skip() } }
                            cameraPullButton(prominent: true)
                        }
                    } else {
                        askPullButton
                        TimelineActionButton(symbol: TimelineSymbol.skip, label: "飛ばす", identifier: "timeline-skip") { Task { await store.skip() } }
                    }
                }
            case .grading:
                VStack(alignment: .trailing, spacing: 14) {
                    // AI が今考えていることの見出し(チャットと同じ仕組み)。1 分を超えたら「止める」を出す。
                    // 高さを固定すると、止めるボタンが 44pt の中に入らず押せない(2026-12-08)。
                    // TurnLiveLine は横いっぱいに広がるので、幅に上限を付けて右に寄せる。上限が無いと、この列が画面の
                    // 幅いっぱいに広がり、文が画面の左端(iPad では問題のカードの下)に出ていた(2026-12-11)。
                    if let attemptID = store.lastAttemptID ?? store.phase.pageGradingID {
                        // ページは、読み取りの後に答案ごとの採点へ分かれる。その採点の動きも拾う(止めるもそこから出す)。
                        let pageAttempts: [String] = store.phase.pageGradingID.map { id in
                            store.machine.pageAttempts(id).filter { $0.verdict == "grading" }.map(\.id)
                        } ?? []
                        TurnLiveLine(keys: ([attemptID] + pageAttempts).map(TurnActivityKey.target), onStop: { Task { await store.stopGrading() } },
                                     font: Typography.micro, alignment: .trailing)
                            .multilineTextAlignment(.trailing)
                            .frame(width: layout.isPad ? 280 : 220)
                            .frame(minHeight: 44, alignment: .bottomTrailing)
                    }
                    // 送るボタンが横に伸びた「採点中」のカプセル(形は液体の層が描く)。場所は送るボタンと同じにする
                    // (下に「送る」の文字の分を空ける)。押すとぷるんと揺れる。
                    VStack(spacing: 6) {
                        Text("採点中")
                            .font(Typography.sans(size: 13, weight: .bold))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: slotDiameter, height: slotDiameter)
                            .timelineLiquidSlot()
                            // 押すとぷるんと揺れるだけにする。前は、つまんで引っぱるとかけらがちぎれて画面に残った。iPad では
                            // 採点中も書き続けるので、ペンの線がこのボタンの周り(押せる範囲を 18pt 広げていた)を通るだけで
                            // かけらがちぎれ、カプセルの左上が膨らみ、上に銅色の丸が浮いたままになった(2026-12-12 の実機)。
                            .onTapGesture { liquid.poke() }
                        Text("送る").font(Typography.sans(size: 12, weight: .bold)).hidden()
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("timeline-grading")
            case .result:
                if let card = store.current {
                    // 結果の画面の「質問」: 問題について質問するか、判定に納得できないと伝えるか(後者は見直しに回す)。
                    TimelineActionButton(symbol: TimelineSymbol.ask, label: "質問", identifier: "timeline-ask") { isResultAskPresented = true }
                        .confirmationDialog("質問", isPresented: $isResultAskPresented, titleVisibility: .hidden) {
                            Button("この問題について質問する") { ask(card) }
                            if store.lastAttempt?.capturePath != nil {
                                Button("判定に納得できない") { disputeDraft = ""; isDisputePresented = true }
                            }
                            Button("やめる", role: .cancel) {}
                        }
                        .sheet(isPresented: $isDisputePresented) {
                            TimelineDisputeSheet(draft: $disputeDraft) { text, images in Task { await store.dispute(text, images: images) } }
                        }
                    // 撮る・書くカードはいつでも、選ぶ・並べる・仕分けるカードは間違えた時に「解説」を出す。
                    if showsExplain(card) {
                        TimelineActionButton(symbol: TimelineSymbol.explain, label: "解説", identifier: "timeline-explain") { explain(card) }
                    }
                    // 採点中のカプセルが丸く戻って「次へ」になる(戻りきるまでは、円は液体の層が描く)。
                    TimelineActionButton(symbol: TimelineSymbol.next, label: "次へ", prominent: true, liquidSlot: true,
                                         hidesDisc: liquid.isActive, identifier: "timeline-next") { Task { await store.goNext() } }
                }
            default:
                EmptyView()
            }
        }
    }

    // MARK: 下の帯

    /// 下の目印: 上にスワイプすると次へ進めることを示す。2026-12-16 から次の問題の中身は出さない(持ち主の判断。1 行に
    /// 押し込んだ式が崩れやすく、先の問題が見えているのも邪魔だった)。ここを上に送ると進む(結果の後と、⑴〜⑷)。
    private var nextStrip: some View {
        VStack(spacing: 4) {
            if isPageLast && showsReviewPreview {
                Text("採点して結果を見る")
            } else if isPageLast {
                // ⑸: 撮ると次のページへ。上に送っても進まない。
                Label("撮ると次のページ", systemImage: TimelineSymbol.camera)
                    .accessibilityIdentifier("timeline-strip-capture-next")
            } else if canAdvance {
                TimelineSwipeHint(animated: !reduceMotion)
                Text(store.phase == .result ? "上にスワイプで次へ" : "上にスワイプで次の問題")
            } else {
                Text("用意しています")
            }
        }
        .font(Typography.sans(size: 13, weight: .bold))
        .foregroundStyle(Theme.secondaryText)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        // 帯を上に送るのは「次へ」だけ(答えは送るボタンを上に引いて送る。帯で送ると、送る方法が2つになり誤って送りやすい)。
        .gesture(swipeUp, isEnabled: canAdvance)
        // iPad は書く面が帯の上にも重なるので、帯(ホームインジケータの下の面まで)には指を通す。
        .timelineInkPassThrough(toScreenBottom: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline-next-strip")
        .accessibilityActions {
            if canAdvance { Button("次へ") { Task { await advance() } } }
        }
    }

    /// 下の目印を出す時: 上に送って進める時、⑸(撮ると次のページ)、次の問題を用意している間。
    private var showsNextStrip: Bool {
        canAdvance || isPageLast || store.phase == .waiting
    }

    private var isGrading: Bool { if case .grading = store.phase { true } else { false } }
    private var isResult: Bool { if case .result = store.phase { true } else { false } }

    /// 次の問題の 1 行(ゴールの結果の画面で使う)。問題文の改行(条件ごとの改行、#176)は空白にして 1 行に続ける(改行のままだと帯の中で 2 行目が切れる)。
    private var stripLine: String {
        stripSource.replacingOccurrences(of: "\n", with: " ")
    }

    private var stripSource: String {
        guard let next = store.upcoming else { return store.phase == .waiting ? "用意しています" : "" }
        return stripSource(for: next)
    }

    private func stripSource(for next: TimelineCardRecord) -> String {
        // 式は数式として描く(LaTeX を文字のまま出さない)。式がある時は式だけ(問いの文まで並べると 1 行に入らず、2 行目が切れる)。
        if next.kind == "solve", !next.math.isEmpty { return "$" + next.math + "$" }
        // 組み替えたカードの `prompt` は「誰かの答案です。間違っている行を選びなさい。」のような、どの問題でも同じ指示なので、
        // 帯には元の問題を出す(指示だけでは、次が何の問題か分からなかった。2026-11-14)。
        if next.kind != "solve", let problem = next.payload["problem"]?.stringValue, !problem.isEmpty,
           !next.prompt.contains(problem) {
            return TimelineRichText.source(problem)
        }
        let text = next.kind == "solve" && !next.question.isEmpty ? next.question : next.prompt
        return TimelineRichText.source(text)
    }

    /// 下の帯のカードが「区切りの直後の 1 枚」なら、そのカードで新しく使うスキルの名前。
    private func stepUpSkillName(_ next: TimelineCardRecord) -> String? {
        guard let step: TimelineStepUp = store.stepUp, step.cardID == next.id else { return nil }
        return store.machine.skills[step.skillID].map { MathPlainText.preview($0.name) }
    }

    private var swipeUp: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard turningToID == nil else { return }
                dragOffset = value.translation.height
            }
            .onEnded { value in
                guard turningToID == nil else { return }
                let turns: Bool = value.translation.height < -70 || value.predictedEndTranslation.height < -240
                // iPhone で次の問題が指に付いて上がっている時: 上まで送りきってから進める(進めた後の問題は、上がってきた問題と
                // 同じ位置に出るので、入れ替わりは見えない)。
                if turns, !layout.isPad, let next = turnPreview, problemAreaHeight > 0 {
                    turningToID = next.id
                    Task {
                        await slideDrag(to: -problemAreaHeight, seconds: reduceMotion ? 0.12 : 0.24)
                        await advance()
                        var settle = Transaction()
                        settle.disablesAnimations = true
                        withTransaction(settle) {
                            dragOffset = 0
                            turningToID = nil
                        }
                    }
                    return
                }
                if layout.isPad {
                    withAnimation(.spring) { dragOffset = 0 }
                } else {
                    Task { await slideDrag(to: 0, seconds: 0.2) }
                }
                if turns { Task { await advance() } }
            }
    }

    /// 指を離した後の残りを、コマごとに動かす(SwiftUI の動きにすると、式(KaTeX の UIKit の面)だけが先に行き先へ飛んで、
    /// ほかの文とずれて見えた)。
    private func slideDrag(to target: CGFloat, seconds: Double) async {
        let start: CGFloat = dragOffset
        let frames: Int = max(1, Int(seconds * 60))
        for frame in 1...frames {
            try? await Task.sleep(for: .milliseconds(16))
            let t: CGFloat = CGFloat(frame) / CGFloat(frames)
            let eased: CGFloat = 1 - pow(1 - t, 3)
            dragOffset = start + (target - start) * eased
        }
    }

    // MARK: 動作

    /// 帯を上に送って次の問題へ進める時(結果の後だけ)。
    private var canAdvance: Bool {
        switch store.phase {
        case .result: true
        // iPhone のページの間は、⑴〜⑷ は帯を上に送って次の番号へ(採点を待たない)。⑸ は撮るまで進まない。
        case .solving: isPageCardShown && !isPageLast
        default: false
        }
    }

    private func advance() async {
        switch store.phase {
        case .result:
            await store.goNext()
        case .solving where isPageCardShown && !isPageLast:
            await store.advanceInPage()
        default:
            break
        }
    }

    // MARK: ページ単位の撮影(iPhone)

    private var isPageCardShown: Bool { store.current.map { store.isPageCard($0) } ?? false }
    /// ⑸(撮る)を出している。撮り直し・もう一度の時も。
    private var isPageLast: Bool { isPageCardShown && store.isPageReadyToCapture }
    private var isPageCapture: Bool { isPageCardShown && store.phase == .solving }
    private var pageResultID: String? { if case .pageResult(let id) = store.phase, !layout.isPad { id } else { nil } }
    private var shortcutForCover: TimelineShortcutRequest? {
        guard let request = store.shortcutRequest, let card = store.machine.cards[request.cardID],
              TimelineShortcut(card.payload["shortcut"]) != nil else { return nil }
        return request
    }

    /// 右下の縦並び(iPhone のページの間): 質問・あとで・ページの器(⑸ では銅色の「撮る」)。
    @ViewBuilder
    private func pageColumn(_ card: TimelineCardRecord) -> some View {
        askPullButton
        if let status = store.pageRetryStatus, status == "failed" {
            TimelineActionButton(symbol: "arrow.clockwise", label: "もう一度", identifier: "timeline-page-retry") { Task { await store.retryPage() } }
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                TimelineLaterButton(showsNudge: store.showsNudge(card)) { Task { await store.postponeInPage() } }
            }
        }
        ZStack {
            if isPageLast {
                if showsReviewPreview {
                    TimelineActionButton(symbol: "checkmark", label: "採点する", prominent: true, isEnabled: !submittingPreview,
                                         identifier: "review-preview-submit") {
                        #if DEBUG && targetEnvironment(simulator)
                        guard !submittingPreview, let paper = ChatCameraPresentation.previewPaper else { return }
                        submittingPreview = true
                        Task {
                            defer { submittingPreview = false }
                            await store.submitPage(image: paper)
                            if await waitForPreviewResult(retry: false), store.goalReached != nil {
                                await store.goNext()
                            }
                        }
                        #endif
                    }
                } else {
                    cameraPullButton(prominent: true)
                        .transition(.scale(scale: TimelineLayout.buttonDiameter / TimelineLayout.prominentDiameter).combined(with: .opacity))
                }
            } else {
                TimelinePageVessel(number: store.pageNumber ?? 1,
                                   reviewLevel: store.reviewWaterLevel(card))
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.6), value: isPageLast)
    }

    @State private var reviewStarted = false
    @State private var submittingPreview = false
    private var showsReviewPreview: Bool { store.isReviewWalkthrough && !reviewStarted }

    @ViewBuilder
    private func pageResultCover(_ pageID: String) -> some View {
        Group {
            if let request = store.shortcutRequest, let card = store.machine.cards[request.cardID],
               let shortcut = TimelineShortcut(card.payload["shortcut"]) {
                TimelineShortcutScreen(card: card, shortcut: shortcut, source: request.source,
                                       onClose: { store.shortcutRequest = nil },
                                       onFinish: { Task { await store.finishShortcut(request) } })
                    .transition(.opacity)
            } else if let goal = presentedGoal {
                goalResultScreen(goal)
                    .transition(.opacity)
            } else if showsReviewPreview && store.goalReached != nil {
                Theme.ground.ignoresSafeArea()
            } else {
                TimelinePageResultScreen(
                    rows: store.pageRows(pageID),
                    onOpen: { row in
                        // 採点の出た問題だけ、その問題の結果(答案・赤ペン・解き方)を開く。
                        guard let attempt = row.attempt, attempt.verdict == "correct" || attempt.verdict == "wrong" else { return }
                        pageDetailAttemptID = attempt.id
                    },
                    onShortcut: { row in store.openShortcut(cardID: row.card.id, source: .result) },
                    onNext: { Task { await store.goNext() } }
                )
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: store.shortcutRequest)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: store.isGoalScreenPresented)
        .sheet(item: Binding<TimelinePageDetail?>(get: { pageDetailAttemptID.map(TimelinePageDetail.init) },
                                                  set: { if $0 == nil { pageDetailAttemptID = nil } })) { item in
            pageDetailSheet(item.id)
        }
    }

    private func shortcutScreen(_ request: TimelineShortcutRequest) -> some View {
        Group {
            if let card = store.machine.cards[request.cardID], let shortcut = TimelineShortcut(card.payload["shortcut"]) {
                TimelineShortcutScreen(card: card, shortcut: shortcut, source: request.source,
                                       onClose: { store.shortcutRequest = nil },
                                       onFinish: { Task { await store.finishShortcut(request) } })
            }
        }
    }

    /// このページの結果の行・ウォームアップのカプセルから開く、1 問の結果。
    @ViewBuilder
    private func pageDetailSheet(_ attemptID: String) -> some View {
        if let attempt = store.attempt(attemptID), let card = store.machine.cards[attempt.cardId] {
            let isWarmup = card.origin == TimelineWarmup.origin
            // ナビゲーションの帯は使わず、「閉じる」は中身の一番上の行に置く。前は帯の高さの分だけ問題の上が空き、帯の高さを
            // 見込んで足した分が下にも余っていた(2026-12-16 の Dev Box の画面)。
            ScrollView {
                VStack(spacing: 0) {
                    HStack {
                        Spacer(minLength: 0)
                        Button(isWarmup ? backLabel : "閉じる") {
                            pageDetailAttemptID = nil
                            if isWarmup { store.dismissWarmupPill() }
                        }
                        .font(Typography.sans(size: 16, weight: .bold))
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("timeline-page-detail-close")
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    // 問題は TimelineResultView が上に出す(ここでも出すと 2 回並んだ。2026-12-14 の Dev Box の画面)。
                    TimelineResultView(card: card, attempt: attempt, store: store)
                        .padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 16)
                    // 撮った答案の判定に納得できない: 見直しに回す(1 問ずつの結果の画面の「判定に納得できない」と同じ)。
                    if attempt.capturePath != nil, attempt.dispute == nil, attempt.verdict == "correct" || attempt.verdict == "wrong" {
                        Button { disputeDraft = ""; isDisputePresented = true } label: {
                            Label("判定に納得できない", systemImage: "exclamationmark.bubble")
                                .font(Typography.sans(size: 16, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .struisSecondaryButton()
                        .padding(.horizontal, 24)
                        .padding(.bottom, 8)
                        .accessibilityIdentifier("timeline-page-detail-dispute")
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageDetailContentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .sheet(isPresented: $isDisputePresented) {
                TimelineDisputeSheet(draft: $disputeDraft) { text, images in Task { await store.dispute(text, images: images, attemptID: attemptID) } }
            }
            // 中身の高さ + 少しの余白(シートは下の安全域を自分で足す。34pt 足すと下が 68pt 空いた)。長い時はシステムが画面の
            // 高さで止め、中はスクロールする。
            .presentationDetents([.height(max(200, pageDetailContentHeight + 12))])
            .presentationDragIndicator(.visible)
            .presentationBackground(Theme.ground)
        }
    }

    /// ウォームアップの判定のシートの、問題へ戻るボタン(「⑵ に戻る」)。
    private var backLabel: String {
        (store.warmupPage?.returnNumber).map { "\(TimelinePageRules.numeral($0)) に戻る" } ?? "戻る"
    }

    private var askPullButton: some View {
        TimelinePullButton(pullOut: pullOut, kind: .ask, symbol: TimelineSymbol.ask, label: "質問", identifier: "timeline-ask")
    }

    private func cameraPullButton(prominent: Bool) -> some View {
        TimelinePullButton(pullOut: pullOut, kind: .camera, symbol: TimelineSymbol.camera, label: "撮る", prominent: prominent,
                           identifier: "timeline-capture")
    }

    /// 送るボタン・採点中・次へ の円の直径(iPad の「送る」は 64pt)。
    private var slotDiameter: CGFloat { layout.isPad ? TimelineLayout.sendDiameter : TimelineLayout.prominentDiameter }

    @discardableResult
    private func sendInk() -> Bool {
        let wrote = ink.hasMeaningfulInk
        guard let answer = ink.answer() else {
            // 線はあるのに画像を作れなかった: 黙って終わらせず、画面で知らせる。
            if wrote { Task { await store.noteInkExportFailed() } }
            return false
        }
        Task { await store.submit(image: answer.data, ink: answer) }
        return true
    }

    private func clearInk() {
        inkRestore = nil
        ink.clear()
        hasInk = false
        isDrawing = false
        isInkZoomed = false
        inkGeneration += 1
    }

    private func showsExplain(_ card: TimelineCardRecord) -> Bool {
        guard let kind: TimelineCards.Kind = TimelineCards.Kind(rawValue: card.kind) else { return false }
        if kind.needsReading { return true }
        switch kind {
        case .guide, .ask, .notice: return false
        default: return store.lastAttempt?.verdict == "wrong"
        }
    }

    /// 質問・解説に添える問題。式は `$…$` で囲む(送った後の吹き出しで数式として組まれる)。選ぶカードは選択肢も付ける。
    private func problemText(_ card: TimelineCardRecord) -> String {
        TimelineCards.problemLines(card).joined(separator: "\n")
    }

    /// 解説に添える答え。正しい答え(撮る・書くカードは答えの式、選ぶ・並べる・仕分けるカードは正しい選択肢)と、
    /// 間違えた時は本人の答えを、どちらの答えか分かる見出しを付けて渡す(見出しが「答え」だけだと、本人が正解したものとして説明される)。
    private func answerText(_ card: TimelineCardRecord) -> String {
        let attempt: TimelineAttemptRecord? = store.lastAttempt
        let wrong: Bool = attempt?.verdict == "wrong"
        let shown: (learner: String?, correct: String)? = TimelineCards.shownAnswers(card, chosen: attempt?.checkpointResults.arrayValue?.first)
        let correct: String = shown?.correct ?? (card.answerKey.isEmpty ? "" : TimelineRichText.answerSource(card.answerKey))
        let written: String = attempt?.learnerAnswer ?? ""
        let learner: String = shown?.learner ?? (written.isEmpty ? "" : TimelineRichText.answerSource(written))
        var lines: [String] = []
        if !correct.isEmpty { lines.append("正しい答え: " + correct) }
        if wrong, !learner.isEmpty { lines.append("自分の答え(誤答): " + learner) }
        return lines.joined(separator: "\n")
    }

    #if DEBUG && targetEnvironment(simulator)
    // 3問目と4問目の間など、手元のカードが尽きる時は次の出題を待つ。
    private func waitForProblem(number: Int? = nil) async -> Bool {
        for _ in 0..<400 {
            if Task.isCancelled { return false }
            if let card = store.current, store.phase == .solving,
               number == nil || store.pageNumber == number,
               store.machine.cards[card.id]?.status == "shown" { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    /// 普段と同じ台帳更新、採点、次の問題への遷移を通し、選んだ場面で操作を渡す。
    private func openPreview(_ screen: String) async -> Bool {
        guard ProcessInfo.processInfo.environment["STRUIS_START_SCREEN"] == nil,
              !screen.hasPrefix("on-") else { return false }
        if ["guide", "settled", "shortcut", "warmup"].contains(screen) { return true }
        guard await waitForProblem(), let card = store.current else { return false }
        switch screen {
        case "first", "returning": return true
        case "finished": store.stopForToday(); return true
        case "howto":
            if let example = store.toyCard { store.show(example.id) }
            store.openHowto()
            return true
        case "ask": ask(card); return true
        case "explain": explain(card); return true
        case "scope": store.isScopeSheetPresented = true; return true
        case "stop": store.isStopSheetPresented = true; return true
        default: break
        }
        if store.usesPages {
            let target = ["second": 2, "third": 3, "fourth": 4, "later": 3][screen] ?? 5
            for number in 1..<target {
                guard !Task.isCancelled, store.pageNumber == number else { return false }
                if number == 2 && !["second", "third", "fourth", "fifth", "shoot"].contains(screen) {
                    await store.postponeInPage()
                } else {
                    await store.advanceInPage()
                }
                guard await waitForProblem(number: number + 1) else { return false }
            }
            if ["second", "third", "fourth", "fifth", "later"].contains(screen) { return true }
            guard store.isPageReadyToCapture else { return false }
        }
        if screen == "shoot" { isCameraPresented = true; return true }
        guard let paper = ChatCameraPresentation.previewPaper else { return false }
        // 1問ずつ採点するiPadでは、最初の答えだけの照合ではスキルの判定が
        // 付かないことがある。既存の画面テストと同じく、必要なら次の1問まで解く。
        let wantsGoal = screen == "goal" || screen == "intro"
        let submissions = wantsGoal && !store.usesPages ? 2 : 1
        for index in 0..<submissions {
            if index > 0 {
                guard store.phase == .result, store.goalReached == nil else { break }
                await store.goNext()
                guard await waitForProblem() else { return false }
            }
            if store.usesPages { await store.submitPage(image: paper) }
            else { await store.submit(image: paper) }
            if screen == "grading" {
                if case .grading = store.phase { return true }
                return false
            }
            guard await waitForPreviewResult(retry: screen == "retry") else { return false }
            if screen == "retry" { return true }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return false }
        }
        if wantsGoal || screen == "next" {
            await store.goNext()
            if wantsGoal {
                if showsReviewPreview && ProcessInfo.processInfo.environment["STRUIS_REVIEW_ENTRY"] == "problem" {
                    guard store.isGoalScreenPresented else { return false }
                    await store.goNext()
                    reviewStarted = true
                    guard await waitForProblem(number: store.usesPages ? 1 : nil) else { return false }
                    return store.current?.origin == "review"
                }
                return store.isGoalScreenPresented
            }
            return await waitForProblem(number: 1)
        } else if case .pageResult(let id) = store.phase, screen != "results" {
            let number = screen == "correct" ? 1 : screen == "partial" ? 4 : 3
            guard let attemptID = store.pageRows(id).first(where: { $0.number == number })?.attempt?.id else { return false }
            pageDetailAttemptID = attemptID
        }
        if screen == "dispute" {
            try? await Task.sleep(for: .milliseconds(620))
            guard !Task.isCancelled else { return false }
            isDisputePresented = true
        }
        return true
    }

    private func waitForPreviewResult(retry: Bool) async -> Bool {
        for _ in 0..<240 {
            if Task.isCancelled { return false }
            if retry {
                if store.phase == .solving && store.pageRetryStatus == "unreadable" { return true }
            } else if store.usesPages {
                if case .pageResult = store.phase { return true }
            } else if store.phase == .result && store.decided != nil {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
    #endif

    private func ask(_ card: TimelineCardRecord) {
        coordinator.ask(questionContext(card))
    }

    private func questionContext(_ card: TimelineCardRecord) -> WorkbookQuestionContext {
        WorkbookQuestionContext(subunitId: card.subunitId, setId: nil, title: "タイムライン", stageLabel: nil,
                                initialDraft: nil, attachedProblem: problemText(card))
    }

    /// 質問・撮る・単元のチップを、引っぱって開く(質問の画面は AppRootView も使うので、店に置く)。
    private var pullOut: TimelinePullOut { store.pullOut }

    private func askWithHistory(_ card: TimelineCardRecord) {
        coordinator.ask(WorkbookQuestionContext(subunitId: card.subunitId, setId: nil, title: "タイムライン", stageLabel: nil,
                                                initialDraft: nil,
                                                attachedProblem: problemText(card) + "\n\nこれまでの答案:\n" + store.recentAnswers(for: card),
                                                autoSendText: "同じところで2日続けて止まっています。一緒に考えてください。"))
    }

    private func explain(_ card: TimelineCardRecord) {
        let answer: String = answerText(card)
        coordinator.ask(WorkbookQuestionContext(subunitId: card.subunitId, setId: nil, title: "タイムライン", stageLabel: nil,
                                                initialDraft: nil,
                                                attachedProblem: problemText(card) + (answer.isEmpty ? "" : "\n" + answer),
                                                autoSendText: "この問題の解き方を説明してください。"))
    }

    @ViewBuilder private var skipReasonButtons: some View {
        Button("難しそう") { Task { await store.setSkipReason("too_hard") } }
            .accessibilityIdentifier("timeline-skip-too-hard")
        Button("簡単すぎる") { Task { await store.setSkipReason("too_easy") } }
            .accessibilityIdentifier("timeline-skip-too-easy")
        // 問題は AI が作るので、問題文や答えがおかしいこともある。難しさの 2 つに押し込めると、難しさを下げる手がかりとして伝わってしまう。
        Button("問題がおかしい") { Task { await store.setSkipReason("broken") } }
            .accessibilityIdentifier("timeline-skip-broken")
    }

    private func actionErrorBanner(_ error: String) -> some View {
        // 採点の講評がそのまま入ることがあり、`$…$` の数式を含む。文字のまま出さずに数式として描く。
        TimelineRichText(text: error, size: 14)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .onTapGesture { store.dismissError() }
            .accessibilityIdentifier("timeline-error")
    }

    private var skipBanner: some View {
        VStack(spacing: 10) {
            Text("飛ばしました").font(Typography.sans(size: 15, weight: .bold))
            // 3 つが横に入らない幅(文字を大きくした iPhone など)では縦に並べる。文字は縮めない。
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { skipReasonButtons }
                VStack(spacing: 8) { skipReasonButtons }
            }
            .struisSecondaryButton()
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-skip-banner")
    }
}

/// やめようとしたとき(画面 7)。「あと 1 つ」と「今日はここまで」を同じ大きさで並べる。
struct TimelineStopSheet: View {
    let store: TimelineStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let summary = store.stopSummary
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                Label("\(summary.count) 問", systemImage: "checkmark").accessibilityIdentifier("timeline-stop-count")
                Label("\(summary.minutes)分", systemImage: TimelineSymbol.clock)
            }
            .font(Typography.sans(size: 20, weight: .bold))
            if let next = summary.next {
                VStack(alignment: .leading, spacing: 8) {
                    Label(TimelineRules.chainPosition(next) != nil ? "続き" : "次の1問", systemImage: TimelineSymbol.chain).font(Typography.sans(size: 13, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                    TimelineRichText(text: TimelineMath.richPreviewLine(next), size: 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if summary.total > 0 {
                        HStack(spacing: 8) {
                            TimelineMark(correct: true, size: 11)
                            Text("\(summary.done) / \(summary.total)").font(Typography.sans(size: 14, weight: .bold)).monospacedDigit()
                            ProgressView(value: Double(summary.done), total: Double(summary.total)).tint(Theme.accentColor)
                        }
                    }
                }
                .padding(14)
                .background(Theme.ground, in: RoundedRectangle(cornerRadius: 16))
            }
            // 2 つのボタンは同じ大きさで並べる。文字サイズが大きくて 1 行に入らない時は、文字を縮めたり折ったりせず縦に並べる。
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { stopButtons }
                VStack(spacing: 10) { stopButtons }
            }
            .font(Typography.sans(size: 16, weight: .bold))
        }
        .padding(24)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-stop-sheet")
    }

    @ViewBuilder
    private var stopButtons: some View {
        Button { dismiss() } label: {
            Text("あと 1 つ").lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 14)
        }
        .struisPrimaryButton()
        .accessibilityIdentifier("timeline-one-more")
        Button { store.stopForToday() } label: {
            Text("今日はここまで").lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 14)
        }
        .struisSecondaryButton()
        .accessibilityIdentifier("timeline-stop-today")
    }
}

/// このページの結果の全画面に渡す ID。
private struct TimelinePageResultID: Identifiable {
    let id: String
}

/// このページの結果の行から開く、1 問の結果(答案の ID)。
private struct TimelinePageDetail: Identifiable {
    let id: String
}

/// 上にスワイプできることを示す、上向きの山形 2 つ。動きを減らす設定の時は止めておく。
private struct TimelineSwipeHint: View {
    let animated: Bool
    @State private var raised = false

    var body: some View {
        VStack(spacing: -6) {
            Image(systemName: "chevron.compact.up").opacity(0.45)
            Image(systemName: "chevron.compact.up")
        }
        .font(.system(size: 22, weight: .semibold))
        .offset(y: raised ? -5 : 0)
        .onAppear {
            guard animated else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { raised = true }
        }
        .accessibilityHidden(true)
    }
}

/// 判定に納得できない時に、答案を見直しに回す画面。前は通知(alert)の 1 行の欄で、字も欄も小さく書きにくかった(2026-12-16、
/// 持ち主の指摘)。シートも入力欄も Liquid Glass で、後ろの結果がうっすら透ける。どこが違うと思うかは書かなくても送れる。
/// 書き直した紙や参考書の解答などの画像も添えられる(見直しの依頼に付く)。
struct TimelineDisputeSheet: View {
    @Binding var draft: String
    let onSend: (String, [Data]) -> Void
    static let maxImages = 4

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var images: [DisputeImage] = []
    @State private var isLoadingImages = false

    struct DisputeImage: Identifiable {
        let id = UUID()
        let preview: UIImage
        let jpeg: Data
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("判定に納得できない")
                    .font(Typography.sans(size: 22, weight: .bold))
                    .foregroundStyle(Theme.primaryText)
                Text("この答案を見直します。見直した結果は、区切りのよいところでお知らせします。")
                    .font(Typography.sans(size: 16))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                editor
                attachments
                // 2 つのボタンは同じ大きさで並べる。文字サイズが大きくて入らない時は縦に並べる。
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { buttons }
                    VStack(spacing: 10) { buttons }
                }
                .font(Typography.sans(size: 17, weight: .bold))
            }
            .padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
        // シートの面は Liquid Glass にして、後ろの結果をうっすら透かす。iOS 26 のシートは、高さいっぱいに広げると
        // (キーボードを出すと広がる)不透明な面になるので、面は自分で敷く。
        .presentationBackground {
            Rectangle().fill(.clear)
                .glassEffect(.clear.tint(Theme.ground.opacity(0.18)), in: .rect(cornerRadius: 34, style: .continuous))
                .ignoresSafeArea()
        }
        // 高さは半分で止める(高さいっぱいにすると、後ろの結果が隠れて透ける意味が無い)。キーボードが出ても広げない。
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.disabled)
        .onChange(of: pickerItems) { _, items in Task { await load(items) } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline-dispute-sheet")
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $draft)
                .font(Typography.sans(size: 17))
                .scrollContentBackground(.hidden)
                .focused($focused)
                .padding(10)
                .accessibilityIdentifier("timeline-dispute-text")
            if draft.isEmpty {
                Text("どこが違うと思うか(書かなくても送れます)")
                    .font(Typography.sans(size: 17))
                    .foregroundStyle(Theme.secondaryText.opacity(0.7))
                    .padding(.horizontal, 15)
                    .padding(.vertical, 18)
                    .allowsHitTesting(false)
            }
        }
        .frame(minHeight: 130, maxHeight: 200)
        .glassEffect(.clear.tint(Color.white.opacity(0.12)).interactive(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// 添えた画像の小さな絵と、画像を足すボタン。
    private var attachments: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(images) { image in
                    Image(uiImage: image.preview)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            Button { images.removeAll { $0.id == image.id } } label: {
                                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24)
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.circle)
                            .offset(x: 6, y: -6)
                            .accessibilityLabel("この画像を外す")
                        }
                        .padding(.top, 6)
                }
                if images.count < Self.maxImages {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: Self.maxImages - images.count, matching: .images) {
                        Label(images.isEmpty ? "画像を添える" : "足す", systemImage: isLoadingImages ? "hourglass" : "photo.badge.plus")
                            .font(Typography.sans(size: 15, weight: .bold))
                            .padding(.horizontal, 16)
                            .frame(height: 48)
                    }
                    .buttonStyle(.glass)
                    .disabled(isLoadingImages)
                    .padding(.top, 6)
                    .accessibilityIdentifier("timeline-dispute-add-image")
                }
            }
            .padding(.trailing, 8)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        Button { dismiss() } label: {
            Text("やめる").lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 14)
        }
        .struisSecondaryButton()
        .accessibilityIdentifier("timeline-dispute-cancel")
        Button {
            let text = draft
            let data = images.map(\.jpeg)
            dismiss()
            onSend(text, data)
        } label: {
            Text("見直してもらう").lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 14)
        }
        .struisPrimaryButton()
        .disabled(isLoadingImages)
        .accessibilityIdentifier("timeline-dispute-send")
    }

    /// 選んだ写真を読み、長い辺を縮めた JPEG にする(見直しの依頼でも同じ大きさに縮める)。
    private func load(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        isLoadingImages = true
        defer { isLoadingImages = false; pickerItems = [] }
        for item in items where images.count < Self.maxImages {
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { continue }
            let scaled = Self.downscaled(image, maxDimension: CGFloat(TimelineCaptureImage.requestMaxDimension))
            guard let jpeg = scaled.jpegData(compressionQuality: 0.85) else { continue }
            images.append(DisputeImage(preview: scaled, jpeg: jpeg))
        }
    }

    static func downscaled(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
