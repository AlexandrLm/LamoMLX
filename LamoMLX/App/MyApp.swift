import SwiftUI

@main struct MyApp: App {
    #if os(macOS)
        @NSApplicationDelegateAdaptor private var quitting: QuitHandler
    #endif

    init() {
        if CommandLine.arguments.contains("--perf-bench") {
            let path = Self.argument(after: "--perf-bench")
            let allowDebug = CommandLine.arguments.contains("--allow-debug")
            Task { @MainActor in
                await PerfRunner.run(configPath: path, allowDebug: allowDebug)
            }
        }
        if CommandLine.arguments.contains("--draft-bench") {
            let path = Self.argument(after: "--draft-bench")
            Task { @MainActor in
                await DraftBench.run(configPath: path)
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
        if CommandLine.arguments.contains("--notebook-eval") {
            let options = NotebookEval.Options(
                bundle: Self.argument(after: "--notebook-eval"),
                output: Self.argument(after: "--out"),
                configurations: Self.argument(after: "--configs"),
                generates: CommandLine.arguments.contains("--generate"),
                shard: Self.argument(after: "--shard"),
                downloads: CommandLine.arguments.contains("--download"))
            Task { @MainActor in await NotebookEval.run(options) }
        }
        #if DEBUG
            Self.runSmokeTests()
        #endif
    }

    #if DEBUG
        /// Not tied to a window: a process started from a terminal may never
        /// get one.
        private static func runSmokeTests() {
            let arguments = Set(CommandLine.arguments)
            Task { @MainActor in
                if arguments.contains("--smoke-test") {
                    await AppServices.shared.model.runSmokeTest()
                }
                if arguments.contains("--tools-smoke-test") { await AgentTools.runSmokeTest() }
                if arguments.contains("--search-smoke-test") { await SearchSmokeTest.run() }
                if arguments.contains("--download-smoke-test") { await DownloadSmokeTest.run() }
                if arguments.contains("--vl-smoke-test") {
                    await InferenceEngine().runVisionSmokeTest()
                }
                if arguments.contains("--notebook-smoke-test") { await NotebookSmokeTest.run() }
                if arguments.contains("--audio-overview-smoke-test") {
                    await AudioOverviewSmokeTest.run()
                }
                if arguments.contains("--voice-smoke-test") { await VoiceCallSmokeTest.run() }
                if arguments.contains("--agent-smoke-test") { await AgentSmokeTest.run() }
                if arguments.contains("--chat-context-smoke-test") {
                    await ChatContextSmokeTest.run()
                }
            }
        }
    #endif

    @State private var services = AppServices.shared

    var body: some Scene {
        #if os(macOS)
            // One window on purpose: there is one model and one open chat.
            Window("LamoMLX", id: "main") {
                root
            }
            .defaultSize(width: 1_080, height: 760)
            .commands { AppCommands(services: services) }

            WindowGroup(id: MiniAppWindow.id, for: MiniApp.ID.self) { $id in
                MiniAppWindow(services: services, id: id)
            }
            .defaultSize(width: 420, height: 760)
            .windowResizability(.contentMinSize)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.suppressed)
            .commandsRemoved()
        #else
            WindowGroup {
                root
            }
            // The system wakes the app when model files have arrived.
            .backgroundTask(.urlSession(ModelDownloader.Network.unmetered.sessionIdentifier)) {
                await ModelDownloader.shared.finishBackgroundEvents(
                    identifier: ModelDownloader.Network.unmetered.sessionIdentifier)
            }
            .backgroundTask(.urlSession(ModelDownloader.Network.any.sessionIdentifier)) {
                await ModelDownloader.shared.finishBackgroundEvents(
                    identifier: ModelDownloader.Network.any.sessionIdentifier)
            }
        #endif
    }

    @ViewBuilder
    private var root: some View {
        #if DEBUG
            if let screen = ScreenGallery.requested {
                ScreenGallery(screen: screen).tint(LAMColor.textPrimary)
            } else {
                mainScreen
            }
        #else
            mainScreen
        #endif
    }

    private var mainScreen: some View {
        ContentView(services: services)
            .tint(LAMColor.textPrimary)
            .onAppear { services.start() }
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
