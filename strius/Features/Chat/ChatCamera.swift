import AVFoundation
import SwiftUI
import UIKit
import os

private let cameraLog = Logger(subsystem: "com.digiloglab.strius", category: "camera")

/// A recognizer cancels the button's touch on recognition, so releasing a long
/// press cannot also open the attachment palette.
struct ChatAttachmentButton: UIViewRepresentable {
    let expanded: Bool
    let enabled: Bool
    let tint: UIColor
    let onTap: () -> Void
    let onCamera: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "plus", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)), for: .normal)
        button.accessibilityLabel = "添付"
        button.accessibilityIdentifier = "chat-attachment-button"
        button.addTarget(context.coordinator, action: #selector(Coordinator.prepareFeedback), for: .touchDown)
        button.addTarget(context.coordinator, action: #selector(Coordinator.tap), for: .touchUpInside)
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0.5
        button.addGestureRecognizer(press)
        button.accessibilityCustomActions = [UIAccessibilityCustomAction(
            name: "カメラを開く", target: context.coordinator, selector: #selector(Coordinator.camera))]
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.parent = self
        button.isEnabled = enabled
        button.tintColor = tint
        button.setImage(UIImage(systemName: expanded ? "xmark" : "plus", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)), for: .normal)
    }

    final class Coordinator: NSObject {
        var parent: ChatAttachmentButton
        private let feedback = UIImpactFeedbackGenerator(style: .medium)
        init(_ parent: ChatAttachmentButton) { self.parent = parent }
        @objc func prepareFeedback() { feedback.prepare() }
        @objc func tap() { parent.onTap() }
        @objc func press(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, parent.enabled else { return }
            feedback.impactOccurred()
            _ = camera()
        }
        @objc func camera() -> Bool {
            guard parent.enabled else { return false }
            parent.onCamera()
            return true
        }
    }
}

/// The camera overlays the chat. While the keyboard is hidden, an equal safe
/// area inset preserves the existing chat viewport and scroll position.
struct ChatCameraPresentation: UIViewRepresentable {
    #if DEBUG && targetEnvironment(simulator)
    static var previewPaper: Data? { ChatCameraController.simulatorPaper }
    #endif
    @Binding var isPresented: Bool
    /// まとめて撮る(一括採点)。シャッターの後もカメラを閉じずに撮った写真を束ね、「採点する」で全部を渡す。
    var batch: ChatCameraBatch? = nil
    /// 1 枚だけ撮る時に、上に出す案内(ページ単位の撮影の「1ページ全体を撮ってください」)。
    var hint: String? = nil
    var onPhoto: (Data) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ anchor: UIView, context: Context) {
        if !isPresented {
            context.coordinator.close()
            return
        }
        guard context.coordinator.window == nil, let scene = anchor.window?.windowScene else { return }
        let coordinator = context.coordinator
        let window = UIWindow(windowScene: scene)
        let controller = ChatCameraController()
        controller.onClose = { isPresented = false }
        controller.hint = hint
        controller.onPhoto = { data in
            onPhoto(data)
            isPresented = false
        }
        if let batch {
            controller.batch = batch
            controller.onPhotos = { photos in
                batch.onPhotos(photos)
                isPresented = false
            }
        }
        window.rootViewController = controller
        window.backgroundColor = .clear
        window.windowLevel = .alert + 1
        coordinator.window = window
        coordinator.suspendKeyboard(from: anchor)
        window.isHidden = false
    }
    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.close() }
    final class Coordinator {
        var window: UIWindow?
        private weak var chatController: UIViewController?
        private weak var responder: UIView?
        private var originalInsets: UIEdgeInsets?
        private var scrollOffsets: [(UIScrollView, CGPoint)] = []
        private var closing = false

        func suspendKeyboard(from anchor: UIView) {
            guard let chatWindow = anchor.window else { return }
            func descendants(_ view: UIView) -> [UIView] {
                [view] + view.subviews.flatMap(descendants)
            }
            func owningController(of view: UIView) -> UIViewController? {
                var next: UIResponder? = view
                while let current = next {
                    if let controller = current as? UIViewController { return controller }
                    next = current.next
                }
                return nil
            }
            // A presented question sheet is outside the presenting root view's
            // subtree. Find its focused view in the actual window, then preserve
            // the keyboard inset on that view's controller, not the app root.
            let firstResponder = descendants(chatWindow).first(where: \.isFirstResponder)
            guard let root = owningController(of: firstResponder ?? anchor) else { return }
            scrollOffsets = descendants(root.view).compactMap { view in
                guard let scroll = view as? UIScrollView else { return nil }
                return (scroll, scroll.contentOffset)
            }
            guard let firstResponder else { return }
            let guide = root.view.keyboardLayoutGuide
            root.view.layoutIfNeeded()
            let keyboardInset = max(0, root.view.bounds.maxY - guide.layoutFrame.minY - root.view.safeAreaInsets.bottom)
            chatController = root
            responder = firstResponder
            originalInsets = root.additionalSafeAreaInsets
            UIView.performWithoutAnimation {
                root.additionalSafeAreaInsets.bottom += keyboardInset
                root.view.layoutIfNeeded()
                firstResponder.resignFirstResponder()
            }
        }

        func close() {
            guard window != nil, !closing else { return }
            closing = true
            (window?.rootViewController as? ChatCameraController)?.stop()
            if let responder, let root = chatController, let insets = originalInsets {
                responder.becomeFirstResponder()
                // Keep the overlay until the keyboard has restored its inset.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [self] in
                    UIView.performWithoutAnimation {
                        root.additionalSafeAreaInsets = insets
                        root.view.layoutIfNeeded()
                        finishClosing()
                    }
                }
            } else {
                finishClosing()
            }
        }

        private func finishClosing() {
            for (scroll, offset) in scrollOffsets { scroll.setContentOffset(offset, animated: false) }
            scrollOffsets = []
            window?.isHidden = true
            window = nil
            responder = nil
            chatController = nil
            originalInsets = nil
            closing = false
        }
    }
}

/// 写真の下端を暗くする縦のぼかし(上は透明)。
private final class ChatCameraScrimView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    override init(frame: CGRect) {
        super.init(frame: frame)
        let gradient = layer as! CAGradientLayer
        gradient.colors = [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(0.55).cgColor]
        gradient.locations = [0, 0.6]
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// まとめて撮る時の設定。`existingCount` は束に既にある枚数(撮り足す時)、`limit` は束の上限。
struct ChatCameraBatch {
    var existingCount = 0
    var limit = 8
    /// 束を渡すボタンの文字(答案は「採点する」、資料は「終える」)。
    var doneTitle = "採点する"
    /// 1 枚ずつ撮ってほしいもの(見直しの問題文の 1 行)。空でなければ、上に「2 / 2 問目」とその行を出し、
    /// この数だけ撮るまで束を渡すボタンを出さない。
    var guides: [String] = []
    let onPhotos: ([Data]) -> Void
}

/// The preview is the view's backing layer so UIKit keeps its bounds in sync
/// throughout rotation, including the final layout after the transition.
private final class ChatCameraPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

/// カメラを先に起こしておく(タイムラインの「撮る」を引き始めた時)。枠が開いた時に、もう映っているように。
/// カメラは一度に1つしか開かないので、撮る画面はどれもこのセッションを使う。
/// 許可をまだ聞いていない時(初回)は起こさない。カメラを動かそうとした時点で許可のダイアログが出るため、
/// ダイアログは枠が開いてから(撮る画面の `authorize` で)出す。
@MainActor
final class ChatCameraWarmup {
    static let shared = ChatCameraWarmup()

    nonisolated(unsafe) let session = AVCaptureSession()
    nonisolated(unsafe) let output = AVCapturePhotoOutput()
    let queue = DispatchQueue(label: "com.struis.chat-camera")
    /// 組み立て済みのカメラ(組み立てに失敗したら nil)。
    private(set) var device: AVCaptureDevice?
    private var configured = false
    /// 撮る画面が開いている(この間は止めない)。
    var isInUse = false
    private var idleStop: Task<Void, Never>?

    /// 許可済みなら、カメラを組み立てて動かし始める。
    func prepare() {
        idleStop?.cancel()
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        start { _ in }
    }

    /// 引いたけれど開かなかった: しばらく待って、撮る画面が開いていなければ止める。
    func cancelSoon() {
        idleStop?.cancel()
        idleStop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled, !self.isInUse else { return }
            self.stop {}
        }
    }

    /// 組み立てて動かす(許可済みの時だけ呼ぶ)。組み立てたカメラを返す(組み立てられなければ nil)。
    func start(_ completion: @escaping @MainActor (AVCaptureDevice?) -> Void) {
        idleStop?.cancel()
        let needsConfiguration = !configured
        configured = true
        let session = session, output = output
        queue.async {
            var configuredDevice: AVCaptureDevice?
            if needsConfiguration {
                session.beginConfiguration()
                session.sessionPreset = .photo
                if let device = ChatCameraController.backCamera(),
                   let input = try? AVCaptureDeviceInput(device: device),
                   session.canAddInput(input), session.canAddOutput(output) {
                    session.addInput(input)
                    session.addOutput(output)
                    // 映り始めた時から 1 倍・近距離のピントにしておく(開いた後に画角が跳ねないように)。
                    ChatCameraController.prepareLens(device)
                    configuredDevice = device
                }
                session.commitConfiguration()
            }
            let hasInput = !session.inputs.isEmpty
            if hasInput, !session.isRunning { session.startRunning() }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if needsConfiguration { self.device = configuredDevice }
                    if !hasInput { self.configured = false }
                    completion(hasInput ? self.device : nil)
                }
            }
        }
    }

    func stop(_ completion: @escaping () -> Void) {
        let session = session
        queue.async {
            if session.isRunning { session.stopRunning() }
            DispatchQueue.main.async(execute: completion)
        }
    }
}

private final class ChatCameraController: UIViewController, AVCapturePhotoCaptureDelegate {
    var onClose: (() -> Void)?
    var onPhoto: ((Data) -> Void)?
    var batch: ChatCameraBatch?
    var hint: String?
    var onPhotos: (([Data]) -> Void)?
    private var shots: [Data] = []
    private let strip = UIStackView()
    private let done = UIButton(type: .system)
    private let counter = UILabel()
    private var session: AVCaptureSession { ChatCameraWarmup.shared.session }
    private var output: AVCapturePhotoOutput { ChatCameraWarmup.shared.output }
    private var queue: DispatchQueue { ChatCameraWarmup.shared.queue }
    private let panel = UIView()
    private let previewView = ChatCameraPreviewView()
    private var preview: AVCaptureVideoPreviewLayer { previewView.previewLayer }
    private let shutter = UIButton(type: .system)
    private let message = UILabel()
    private let focusIndicator = UIView()
    private var device: AVCaptureDevice?
    private var lensObservation: NSKeyValueObservation?
    private var cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var closed = false
    private var capturing = false
    private var processedPhoto: Data?
    /// 撮影の途中でアプリが裏に回った: 写真の処理が終わったら、渡してから閉じる。
    private var deliversWhenProcessed: Bool = false

    #if DEBUG && targetEnvironment(simulator)
    // Simulator has no capture device. Opt-in UI tests supply only the sensor
    // image; JPEG processing, completion, attachment and HTTP sending stay real.
    // 画像を渡さずに起動した時(シミュレータのパネル・Xcode から起動した時)は、アプリの中で作った仮の答案を撮った体にする。
    // `STRUIS_TEST_CAMERA_IMAGE=real` なら、本物のカメラの経路(許可を聞く・カメラが無いと出す)を通る。
    private var testPhoto: Data? {
        switch ProcessInfo.processInfo.environment["STRUIS_TEST_CAMERA_IMAGE"] {
        case "real": return nil
        case let path?: return try? Data(contentsOf: URL(fileURLWithPath: path))
        case nil: return Self.simulatorPaper
        }
    }

    /// 撮ってから撮影の完了までの秒数。画像を渡した UI テストは、撮影の途中の競合を確かめるので既定 3 秒。
    /// 仮の答案(手で触って確かめる時)は待たせない。
    private var testCaptureFinishSeconds: Double {
        let environment = ProcessInfo.processInfo.environment
        if let seconds = environment["STRUIS_TEST_CAPTURE_FINISH_SECONDS"].flatMap(Double.init) { return seconds }
        return environment["STRUIS_TEST_CAMERA_IMAGE"] == nil ? 0.3 : 3
    }

    /// 仮の答案: 罫線の入った紙に、⑴〜⑸ の答えを書いた体の画像(A4 の縦長)。モックの採点は中身を読まない。
    fileprivate static let simulatorPaper: Data? = {
        let size = CGSize(width: 1240, height: 1754)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.98, green: 0.97, blue: 0.94, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.78, green: 0.84, blue: 0.92, alpha: 1).setStroke()
            for y in stride(from: 180.0, to: size.height - 80, by: 64) {
                let line = UIBezierPath()
                line.move(to: CGPoint(x: 70, y: y))
                line.addLine(to: CGPoint(x: size.width - 70, y: y))
                line.lineWidth = 2
                line.stroke()
            }
            let ink = UIColor(red: 0.12, green: 0.14, blue: 0.22, alpha: 1)
            let font = UIFont(name: "Noteworthy-Bold", size: 46) ?? .systemFont(ofSize: 46)
            let answers = ["(1)  y = 2(x - 2)² - 5", "      最大値 3 (x = 0)、最小値 -5 (x = 2)",
                           "(2)  a < 2 のとき 2a² - 8a + 3", "(3)  -5", "(4)  x = 2", "(5)  2a² - 4a - 3"]
            for (index, text) in answers.enumerated() {
                (text as NSString).draw(at: CGPoint(x: 100, y: 230 + Double(index) * 192), withAttributes: [.font: font, .foregroundColor: ink])
            }
            ("シミュレータの仮の答案" as NSString).draw(at: CGPoint(x: 100, y: 80),
                                                    withAttributes: [.font: UIFont.systemFont(ofSize: 30), .foregroundColor: UIColor.gray])
        }
        return image.jpegData(compressionQuality: 0.85)
    }()
    #endif

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        panel.backgroundColor = .black
        panel.layer.cornerRadius = 24
        panel.clipsToBounds = true
        panel.accessibilityIdentifier = "chat-camera-panel"
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        previewView.translatesAutoresizingMaskIntoConstraints = false
        previewView.clipsToBounds = true
        previewView.accessibilityIdentifier = "chat-camera-preview"
        panel.addSubview(previewView)
        preview.videoGravity = .resizeAspectFill
        preview.session = session
        previewView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(focus(_:))))
        focusIndicator.frame = CGRect(x: 0, y: 0, width: 72, height: 72)
        focusIndicator.layer.borderWidth = 1.5
        focusIndicator.layer.borderColor = UIColor.systemYellow.cgColor
        focusIndicator.isUserInteractionEnabled = false
        focusIndicator.alpha = 0
        previewView.addSubview(focusIndicator)

        let close = UIButton(type: .system)
        var configuration = UIButton.Configuration.glass()
        configuration.title = "キャンセル"
        // 明るい答案の上でも文字が白飛びしないよう、ボタンだけ明るいガラスと黒い文字に固定する。
        close.overrideUserInterfaceStyle = .light
        configuration.baseForegroundColor = .black
        close.configuration = configuration
        close.tintColor = .black
        close.addTarget(self, action: #selector(cancel), for: .touchUpInside)
        close.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(close)
        shutter.layer.cornerRadius = 32
        shutter.layer.borderWidth = 3
        shutter.layer.borderColor = UIColor.white.cgColor
        let shutterCenter = UIView()
        shutterCenter.backgroundColor = .white
        shutterCenter.layer.cornerRadius = 25
        shutterCenter.isUserInteractionEnabled = false
        shutterCenter.translatesAutoresizingMaskIntoConstraints = false
        shutter.addSubview(shutterCenter)
        NSLayoutConstraint.activate([
            shutterCenter.centerXAnchor.constraint(equalTo: shutter.centerXAnchor),
            shutterCenter.centerYAnchor.constraint(equalTo: shutter.centerYAnchor),
            shutterCenter.widthAnchor.constraint(equalToConstant: 50),
            shutterCenter.heightAnchor.constraint(equalToConstant: 50)
        ])
        shutter.tintColor = .white
        shutter.accessibilityLabel = "撮影"
        shutter.accessibilityIdentifier = "chat-camera-shutter"
        shutter.isEnabled = false
        shutter.addTarget(self, action: #selector(capture), for: .touchUpInside)
        shutter.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(shutter)
        message.textColor = .white
        message.numberOfLines = 0
        message.textAlignment = .center
        message.font = .preferredFont(forTextStyle: .body)
        message.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(message)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            panel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panel.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 0.65),
            close.centerYAnchor.constraint(equalTo: shutter.centerYAnchor),
            close.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 16),
            close.heightAnchor.constraint(equalToConstant: 44),
            previewView.topAnchor.constraint(equalTo: panel.topAnchor),
            previewView.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            previewView.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            previewView.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            shutter.centerXAnchor.constraint(equalTo: panel.centerXAnchor),
            shutter.widthAnchor.constraint(equalToConstant: 64),
            shutter.heightAnchor.constraint(equalToConstant: 64),
            shutter.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            message.centerYAnchor.constraint(equalTo: previewView.centerYAnchor),
            message.leadingAnchor.constraint(equalTo: previewView.leadingAnchor, constant: 12),
            message.trailingAnchor.constraint(equalTo: previewView.trailingAnchor, constant: -12)
        ])
        layoutCameraControls()
        ChatCameraWarmup.shared.isInUse = true
        NotificationCenter.default.addObserver(self, selector: #selector(enteredBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        Task { await authorize() }
    }

    /// 1 枚だけ撮る時の案内(写真の上に、まとめて撮る時の何枚目かと同じ形で出す)。
    private func layoutHint(_ hint: String) {
        let label = UILabel()
        label.text = "  \(hint)  "
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        label.textAlignment = .center
        label.layer.cornerRadius = 14
        label.clipsToBounds = true
        label.accessibilityIdentifier = "chat-camera-hint"
        label.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: previewView.topAnchor, constant: 14),
            label.centerXAnchor.constraint(equalTo: previewView.centerXAnchor),
            label.heightAnchor.constraint(equalToConstant: 28),
            label.widthAnchor.constraint(lessThanOrEqualTo: previewView.widthAnchor, constant: -32),
        ])
    }

    /// 撮影枚数によらず、映像の上に操作ボタンを重ねる。
    private func layoutCameraControls() {
        // 写真の下端だけを暗くして、上に置いた白いシャッターと撮った写真を読めるようにする。
        let scrim = ChatCameraScrimView()
        scrim.isUserInteractionEnabled = false
        scrim.translatesAutoresizingMaskIntoConstraints = false
        panel.insertSubview(scrim, aboveSubview: previewView)
        NSLayoutConstraint.activate([
            scrim.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            scrim.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            scrim.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
        ])
        guard batch != nil else {
            scrim.topAnchor.constraint(equalTo: shutter.topAnchor, constant: -40).isActive = true
            if let hint, !hint.isEmpty { layoutHint(hint) }
            return
        }

        strip.axis = .horizontal
        strip.spacing = 8
        strip.alignment = .center
        strip.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(strip)
        panel.addSubview(scroll)
        var configuration = UIButton.Configuration.prominentGlass()
        configuration.baseForegroundColor = .white
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
        done.tintColor = UIColor(Theme.Palette.accentLight)
        done.configuration = configuration
        done.accessibilityIdentifier = "chat-camera-done"
        done.addTarget(self, action: #selector(finishBatch), for: .touchUpInside)
        done.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(done)
        counter.font = .preferredFont(forTextStyle: .footnote)
        counter.textColor = .white
        counter.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        counter.textAlignment = .center
        counter.layer.cornerRadius = 14
        counter.clipsToBounds = true
        counter.accessibilityIdentifier = "chat-camera-counter"
        counter.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(counter)
        NSLayoutConstraint.activate([
            scrim.topAnchor.constraint(equalTo: scroll.topAnchor, constant: -40),
            scroll.bottomAnchor.constraint(equalTo: shutter.topAnchor, constant: -14),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -16),
            scroll.heightAnchor.constraint(equalToConstant: 60),
            strip.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            strip.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            strip.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            strip.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            done.centerYAnchor.constraint(equalTo: shutter.centerYAnchor),
            done.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -16),
            counter.topAnchor.constraint(equalTo: previewView.topAnchor, constant: 14),
            counter.centerXAnchor.constraint(equalTo: previewView.centerXAnchor),
            (batch?.guides.isEmpty ?? true)
                ? counter.heightAnchor.constraint(equalToConstant: 28)
                : counter.heightAnchor.constraint(greaterThanOrEqualToConstant: 56),
            counter.widthAnchor.constraint(lessThanOrEqualTo: previewView.widthAnchor, constant: -32),
        ])
        updateBatchControls()
    }

    private var batchTotal: Int { (batch?.existingCount ?? 0) + shots.count }

    private func updateBatchControls() {
        guard let batch else { return }
        let total = batchTotal
        done.isHidden = total == 0
        let title = batch.doneTitle
        done.configuration?.attributedTitle = AttributedString("\(title) \(total)", attributes: AttributeContainer([
            .font: UIFont.systemFont(ofSize: 15, weight: .semibold)
        ]))
        done.accessibilityLabel = title == "採点する" ? "\(total) 枚を採点する" : "\(total) 枚で\(title)"
        if !batch.guides.isEmpty {
            let count = batch.guides.count
            done.isHidden = total < count
            let index = min(total, count - 1)
            counter.numberOfLines = 2
            counter.text = total >= count ? "  \(count) 問とも撮れました  " : "  \(index + 1) / \(count) 問目  \n  \(batch.guides[index])  "
            counter.isHidden = false
            if total >= count { shutter.isEnabled = false }
            return
        }
        let full = total >= batch.limit
        counter.text = full ? "  \(batch.limit) 枚まで撮れます  " : "  \(total + 1) 枚目  "
        counter.isHidden = total == 0
        if full { shutter.isEnabled = false }
    }

    private func appendShot(_ data: Data) {
        shots.append(data)
        let thumb = UIImageView(image: UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 120, height: 160)))
        thumb.contentMode = .scaleAspectFill
        thumb.clipsToBounds = true
        thumb.layer.cornerRadius = 6
        thumb.layer.borderWidth = 1
        thumb.layer.borderColor = UIColor.white.withAlphaComponent(0.4).cgColor
        thumb.accessibilityIdentifier = "chat-camera-shot-\(shots.count)"
        thumb.translatesAutoresizingMaskIntoConstraints = false
        let number = UILabel()
        number.text = "\((batch?.existingCount ?? 0) + shots.count)"
        number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        number.textColor = .white
        number.textAlignment = .center
        number.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        number.layer.cornerRadius = 8
        number.clipsToBounds = true
        number.translatesAutoresizingMaskIntoConstraints = false
        thumb.addSubview(number)
        NSLayoutConstraint.activate([
            thumb.widthAnchor.constraint(equalToConstant: 44),
            thumb.heightAnchor.constraint(equalToConstant: 58),
            number.leadingAnchor.constraint(equalTo: thumb.leadingAnchor, constant: 3),
            number.bottomAnchor.constraint(equalTo: thumb.bottomAnchor, constant: -3),
            number.heightAnchor.constraint(equalToConstant: 16),
            number.widthAnchor.constraint(greaterThanOrEqualToConstant: 16),
        ])
        strip.addArrangedSubview(thumb)
        // 撮れたことを、写真が一瞬暗くなることで伝える。
        previewView.alpha = 0.25
        UIView.animate(withDuration: 0.3) { self.previewView.alpha = 1 }
        updateBatchControls()
    }

    @objc private func finishBatch() {
        guard !closed, !capturing, batchTotal > 0 else { return }
        let photos = shots
        stop { [self] in onPhotos?(photos) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updatePreviewOrientation()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.updatePreviewOrientation()
        }
    }

    private func updatePreviewOrientation() {
        guard !capturing else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let connection = preview.connection {
            let angle: CGFloat
            switch view.window?.windowScene?.effectiveGeometry.interfaceOrientation {
            case .landscapeLeft: angle = 180
            case .landscapeRight: angle = 0
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
        CATransaction.commit()
    }

    private func authorize() async {
        #if DEBUG && targetEnvironment(simulator)
        if let data = testPhoto, let image = UIImage(data: data) {
            let imageView = UIImageView(image: image)
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.frame = previewView.bounds
            imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            previewView.addSubview(imageView)
            shutter.isEnabled = true
            updateBatchControls()
            return
        }
        #endif
        let authorized: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: authorized = true
        case .notDetermined: authorized = await AVCaptureDevice.requestAccess(for: .video)
        default: authorized = false
        }
        guard !closed else { return }
        guard authorized else {
            message.text = "カメラを使うには、設定でStruisのカメラへのアクセスを許可してください。"
            return
        }
        // 「撮る」を引いている間に起こしてあれば、そのまま使う(もう映っている)。
        ChatCameraWarmup.shared.start { [weak self] device in
            guard let self else { return }
            guard let device else {
                self.message.text = "カメラを起動できませんでした。"
                return
            }
            guard !self.closed else { self.stop(); return }
            self.configureFocus(device)
            self.device = device
            self.shutter.isEnabled = true
            self.updateBatchControls()
            self.view.setNeedsLayout()
        }
    }

    /// Notes are shot close up. On multi-camera iPhones the wide lens alone
    /// cannot focus that near, so prefer a virtual device that switches to the
    /// ultra wide (macro) lens automatically, as the system Camera app does.
    nonisolated static func backCamera() -> AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera],
            mediaType: .video, position: .back).devices.first
    }

    /// 画角とピントの初期値(ノートを近くで撮る)。カメラを組み立てた時に、映り始める前に決める。
    nonisolated static func prepareLens(_ device: AVCaptureDevice) {
        do { try device.lockForConfiguration() } catch { return }
        defer { device.unlockForConfiguration() }
        if device.isVirtualDevice, let wide = device.virtualDeviceSwitchOverVideoZoomFactors.first {
            device.videoZoomFactor = CGFloat(truncating: wide)
        }
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
        if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
    }

    private func configureFocus(_ device: AVCaptureDevice) {
        do { try device.lockForConfiguration() } catch { return }
        defer { device.unlockForConfiguration() }
        // Virtual devices start at the ultra wide's field of view; start at
        // the wide lens like the Camera app's 1x.
        if device.isVirtualDevice, let wide = device.virtualDeviceSwitchOverVideoZoomFactors.first {
            device.videoZoomFactor = CGFloat(truncating: wide)
        }
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
        if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
        device.isSubjectAreaChangeMonitoringEnabled = true
        cameraLog.info("camera \(device.deviceType.rawValue, privacy: .public) zoom=\(device.videoZoomFactor) focus=\(device.focusMode.rawValue) near=\(device.autoFocusRangeRestriction.rawValue) minFocus=\(device.minimumFocusDistance)")
        lensObservation = device.observe(\.activePrimaryConstituent, options: [.initial, .new]) { device, _ in
            guard let lens = device.activePrimaryConstituent else { return }
            cameraLog.info("camera lens \(lens.deviceType.rawValue, privacy: .public) minFocus=\(lens.minimumFocusDistance)")
        }
        NotificationCenter.default.addObserver(self, selector: #selector(subjectAreaDidChange),
            name: AVCaptureDevice.subjectAreaDidChangeNotification, object: device)
    }

    @objc private func focus(_ gesture: UITapGestureRecognizer) {
        guard let device, !capturing else { return }
        let location = gesture.location(in: previewView)
        let point = preview.captureDevicePointConverted(fromLayerPoint: location)
        queue.async {
            do { try device.lockForConfiguration() } catch { return }
            defer { device.unlockForConfiguration() }
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = point
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.autoExpose) {
                device.exposurePointOfInterest = point
                device.exposureMode = .autoExpose
            }
        }
        focusIndicator.layer.removeAllAnimations()
        focusIndicator.center = location
        focusIndicator.transform = CGAffineTransform(scaleX: 1.3, y: 1.3)
        focusIndicator.alpha = 1
        UIView.animate(withDuration: 0.2) { self.focusIndicator.transform = .identity }
        UIView.animate(withDuration: 0.3, delay: 1.2) { self.focusIndicator.alpha = 0 }
    }

    /// After a tap-to-focus, return to continuous focus once the scene moves.
    @objc private func subjectAreaDidChange() {
        queue.async { [self] in
            guard let device = session.inputs.compactMap({ ($0 as? AVCaptureDeviceInput)?.device }).first else { return }
            do { try device.lockForConfiguration() } catch { return }
            defer { device.unlockForConfiguration() }
            let center = CGPoint(x: 0.5, y: 0.5)
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = center }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = center }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
        }
    }

    @objc private func capture() {
        #if DEBUG && targetEnvironment(simulator)
        if let data = testPhoto, !closed, !capturing {
            capturing = true
            shutter.isEnabled = false
            processedPhoto = nil
            processPhoto(data)
            // Leave a deterministic interval between processing and completion
            // to exercise immediate-send races without a physical camera.
            // `STRUIS_TEST_CAPTURE_FINISH_SECONDS` lengthens it for a test that must act inside the interval
            // (on a slow CI runner, XCUITest's next tap can take more than 3 s to land).
            DispatchQueue.main.asyncAfter(deadline: .now() + testCaptureFinishSeconds) { [self] in
                finishCapture(error: nil)
            }
            return
        }
        #endif
        guard !closed, !capturing, session.isRunning,
              let connection = output.connection(with: .video) else { return }
        // Coordinates are in the unrotated sensor space. Keep the still photo
        // unrotated while cropping, then preserve the preview's orientation.
        cropRect = preview.metadataOutputRectConverted(fromLayerRect: preview.bounds)
        connection.videoRotationAngle = preview.connection?.videoRotationAngle ?? 90
        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
        shutter.isEnabled = false
        message.text = nil
        capturing = true
        processedPhoto = nil
        output.capturePhoto(with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]), delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        DispatchQueue.main.async { [self] in
            guard !closed else { return }
            guard error == nil, let data = photo.fileDataRepresentation() else {
                processedPhoto = nil
                return
            }
            processPhoto(data)
        }
    }

    private func processPhoto(_ data: Data) {
        guard let image = UIImage(data: data), let cgImage = image.cgImage else {
            return
        }
        let rect = CGRect(x: cropRect.minX * CGFloat(cgImage.width),
                          y: cropRect.minY * CGFloat(cgImage.height),
                          width: cropRect.width * CGFloat(cgImage.width),
                          height: cropRect.height * CGFloat(cgImage.height)).integral
            .intersection(CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        guard let cropped = cgImage.cropping(to: rect) else { return }
        let oriented = UIImage(cgImage: cropped, scale: 1, orientation: image.imageOrientation)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let normalized = UIGraphicsImageRenderer(size: oriented.size, format: format).image { _ in
            oriented.draw(in: CGRect(origin: .zero, size: oriented.size))
        }
        guard let jpeg = normalized.jpegData(compressionQuality: 0.95) else { return }
        // Processing finishes before the capture itself has finished.
        // Keep the bytes private until didFinishCaptureFor and stopRunning
        // have completed, so the composer cannot send during teardown.
        processedPhoto = jpeg
        // 撮影の途中でアプリが裏に回っていた時は、ここで渡して閉じる(`stop` がカメラを止めてから渡す)。
        if deliversWhenProcessed, batch == nil, !closed {
            deliversWhenProcessed = false
            processedPhoto = nil
            stop { [self] in onPhoto?(jpeg) }
        }
    }

    private func captureFailed() {
        capturing = false
        processedPhoto = nil
        if deliversWhenProcessed {
            // 裏に回っている間に撮影が失敗した: 渡す写真が無いので、いつもどおり閉じる。
            deliversWhenProcessed = false
            close()
            return
        }
        updatePreviewOrientation()
        shutter.isEnabled = true
        message.text = "撮影できませんでした。もう一度お試しください。"
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        DispatchQueue.main.async { [self] in
            finishCapture(error: error)
        }
    }

    private func finishCapture(error: Error?) {
        guard !closed else { return }
        guard error == nil, let data = processedPhoto else {
            captureFailed()
            return
        }
        processedPhoto = nil
        if batch != nil {
            // まとめて撮る: カメラを閉じずに次を撮れるようにする。
            capturing = false
            updatePreviewOrientation()
            shutter.isEnabled = true
            appendShot(data)
            return
        }
        stop { [self] in onPhoto?(data) }
    }

    /// アプリが裏に回ったらカメラを閉じる。ただし、シャッターを押した直後で写真がまだ届いていない時は、
    /// その 1 枚を捨てずに渡してから閉じる(撮った答案が黙って消えないように)。
    @objc private func enteredBackground() {
        guard capturing, batch == nil, !closed else {
            cancel()
            return
        }
        if let data: Data = processedPhoto {
            processedPhoto = nil
            stop { [self] in onPhoto?(data) }
        } else {
            // 写真の処理が終わるのを待つ(`processPhoto` が渡す。撮影に失敗したら `captureFailed` が閉じる)。
            deliversWhenProcessed = true
        }
    }

    @objc private func cancel() {
        // まとめて撮った写真がある時は、捨ててよいかを確かめる(アプリが裏に回った時は確かめずに閉じる)。
        if !shots.isEmpty, UIApplication.shared.applicationState == .active, presentedViewController == nil {
            let alert = UIAlertController(title: "撮った \(shots.count) 枚を破棄しますか", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "撮影を続ける", style: .cancel))
            alert.addAction(UIAlertAction(title: "破棄", style: .destructive) { [weak self] _ in self?.close() })
            present(alert, animated: true)
            return
        }
        close()
    }

    private func close() {
        onPhoto = nil
        onPhotos = nil
        onClose?()
    }

    func stop(completion: @escaping () -> Void = {}) {
        closed = true
        ChatCameraWarmup.shared.isInUse = false
        ChatCameraWarmup.shared.stop(completion)
    }
}
