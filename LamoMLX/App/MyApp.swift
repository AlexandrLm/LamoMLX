import SwiftUI

@main struct MyApp: App {
    init() {
        #if DEBUG
            if CommandLine.arguments.contains("--memory-smoke-test") {
                Task { await MemorySmokeTest.run() }
            }
            if CommandLine.arguments.contains("--memory-download-smoke") {
                Task { await MemorySmokeTest.downloadOnly() }
            }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(LAMColor.textPrimary)
        }
    }
}
