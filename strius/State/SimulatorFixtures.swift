import Foundation

/// DEBUG + simulator の既定フィクスチャの共通ゲート。
/// `STRUIS_IOS_USE_FIXTURES=0` で無効。`STRUIS_API_BASE_URL` でバックエンドを指した起動では
/// 明示的に `STRUIS_IOS_USE_FIXTURES=1` を渡さない限り実経路を使う (固定データで実経路を偽らない)。
enum SimulatorFixtures {
    static var isEnabled: Bool {
        #if DEBUG && targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        if environment["STRUIS_IOS_USE_FIXTURES"] == "0" {
            return false
        }
        if (environment["STRUIS_API_BASE_URL"] != nil || hasDebugAPIArgument), environment["STRUIS_IOS_USE_FIXTURES"] != "1" {
            return false
        }
        return true
        #else
        return false
        #endif
    }

    #if DEBUG && targetEnvironment(simulator)
    private static var hasDebugAPIArgument: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-struis-api-base-url")
    }
    #else
    private static var hasDebugAPIArgument: Bool { false }
    #endif
}

#if DEBUG
extension SimulatorFixtures {
    #if targetEnvironment(simulator)
    /// scripts/dev/preview が専用端末で使う。永続台帳・実 AI での自動操作を許さない。
    static let previewScreen: String? = {
        let env = ProcessInfo.processInfo.environment
        guard isEnabled, env["STRUIS_LEDGER"] == "memory",
              env["STRUIS_DEVICE_TURNS"] == "mock", env["STRUIS_DEVICE_RUNTIME"] == "0" else { return nil }
        return env["STRUIS_PREVIEW_SCREEN"]
    }()

    #else
    static let previewScreen: String? = nil
    #endif

    #if targetEnvironment(simulator)
    static let previewSettingsDetails: Set<String> = ["icloud", "records", "developer", "account", "files", "model"]

    /// 「ファイル」では、同じお試し問題と撮影用答案をメモリ上だけで参照する。
    @MainActor static let previewWorkspace: [(entry: WorkspaceEntryDTO, data: Data?)]? = {
        guard previewScreen == "files" else { return nil }
        var files: [(WorkspaceEntryDTO, Data?)] = []
        let now = Date()
        func append(_ path: String, _ kind: WorkspaceEntryDTO.PreviewKind, _ data: Data? = nil) {
            let entry = WorkspaceEntryDTO(name: (path as NSString).lastPathComponent, path: path,
                kind: kind == .directory ? .directory : .file, category: .file, sizeBytes: data?.count,
                modifiedAt: now, contentType: kind == .image ? "image/jpeg" : kind == .text ? "text/plain" : nil,
                previewKind: kind, downloadable: data != nil)
            files.append((entry, data))
        }
        if let paper = ChatCameraPresentation.previewPaper {
            append("答案", .directory)
            append("答案/二次関数.jpg", .image, paper)
        }
        for problem in TrialProblem.problems(grade: "中3") {
            let text = [problem.label, problem.prompt, problem.math].joined(separator: "\n")
            append(problem.unit + ".txt", .text, Data(text.utf8))
        }
        return files
    }()

    /// 撮影・操作の準備ができた起動だけに通知する。
    static func previewReady() {
        guard previewScreen != nil,
              let token = ProcessInfo.processInfo.environment["STRUIS_PREVIEW_CAPTURE"] else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("struis-ready")
        try? token.write(to: file, atomically: true, encoding: .utf8)
    }
    #endif
}
#endif
