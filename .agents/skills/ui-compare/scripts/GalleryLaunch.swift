import SwiftUI
import os

#if !targetEnvironment(simulator)
#error("This development host only runs on iOS Simulator.")
#endif

nonisolated enum GalleryLaunch {
    struct Options: Decodable, Sendable {
        var env: [String:String]
        var flags: [String]
    }
    static let scenes: [String:Options] = {
        let data = #"__ROUTES__"#
        return try! JSONDecoder().decode([String:Options].self, from: Data(data.utf8))
    }()
    private static let state = OSAllocatedUnfairLock(initialState: Options(env: [:], flags: []))
    static var environment: [String:String] { state.withLock { $0.env } }
    static var arguments: [String] { state.withLock { $0.flags } }
    static func select(_ route: String) {
        guard var options = scenes[route] else { preconditionFailure(route) }
        let system = ProcessInfo.processInfo
        options.env = system.environment.filter { !$0.key.hasPrefix("STRUIS_") }.merging(options.env) { _, fixture in fixture }
        if let token = system.environment["STRUIS_PREVIEW_CAPTURE"] {
            options.env["STRUIS_PREVIEW_CAPTURE"] = token
        }
        if route.hasPrefix("pad/") { options.env["STRUIS_GALLERY_PAD"] = "1" }
        options.flags = [system.arguments.first ?? "Struis"] + options.flags
        state.withLock { $0 = options }
    }
}

struct GalleryScene: View {
    private let route: String
    init(_ key: String, tablet: Bool = false) {
        route = (tablet || UIDevice.current.userInterfaceIdiom == .pad ? "pad/" : "phone/") + key
        if GalleryLaunch.scenes[route] != nil { GalleryLaunch.select(route) }
    }
    var body: some View {
        if GalleryLaunch.scenes[route] != nil {
            GalleryRoot().id(route)
        } else {
            Text("iPhoneで開いてください")
        }
    }
}

@main
struct GalleryPreviewApp: App {
    var body: some Scene {
        WindowGroup {
            if let key = ProcessInfo.processInfo.environment["STRUIS_PREVIEW_SCREEN"] {
                GalleryScene(key)
            } else {
                Color.clear
            }
        }
    }
}
