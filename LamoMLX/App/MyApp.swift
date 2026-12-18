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
        if CommandLine.arguments.contains("--perf-bench") {
            let path = Self.argument(after: "--perf-bench")
            let allowDebug = CommandLine.arguments.contains("--allow-debug")
            Task { @MainActor in
                await PerfRunner.run(configPath: path, allowDebug: allowDebug)
            }
        }
        if CommandLine.arguments.contains("--parity-check") {
            let input = Self.argument(after: "--parity-check")
            let output = Self.argument(after: "--out")
            let maxTokens = Self.argument(after: "--max-tokens").flatMap(Int.init) ?? 512
            Task { @MainActor in
                await PerfRunner.runParityCheck(
                    inputPath: input, outputPath: output, maxTokens: maxTokens)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(LAMColor.textPrimary)
        }
    }

    /// Value after a flag, or nil when the flag is absent or followed by
    /// another flag.
    private static func argument(after flag: String) -> String? {
        guard let index = CommandLine.arguments.firstIndex(of: flag),
            index + 1 < CommandLine.arguments.count
        else { return nil }
        let value = CommandLine.arguments[index + 1]
        return value.hasPrefix("--") ? nil : value
    }
}
