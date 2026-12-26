import Foundation

extension SystemModelEngine {
    /// The system model end to end: a chat with a follow-up question, a tool,
    /// a picture, a title and a question longer than the window. It needs a
    /// device with Apple Intelligence switched on:
    ///
    ///     LAMOMLX_VARIANT_ID=apple.system-language-model LamoMLX.app/Contents/MacOS/LamoMLX --smoke-test
    ///
    /// Asks in English: the model has no Russian. `LAMOMLX_SMOKE_RUSSIAN=1`
    /// shows what it does with a Russian question.
    func runSmokeTest() async {
        #if DEBUG
            print("SMOKE: system model is \(SystemModel.state.rawValue)")
            guard SystemModel.isAvailable else { exit(2) }
            print(
                "SMOKE: \(SystemModel.versionName ?? "unnamed"), window \(SystemModel.contextTokens), languages \(SystemModel.languageCodes.sorted().joined(separator: " "))"
            )
            let settings = ModelVariant.system.recommendedSettings()
            do {
                try await load(
                    model: .system, settings: settings, history: [], toolsEnabled: false,
                    progress: { _ in })

                if ProcessInfo.processInfo.environment["LAMOMLX_SMOKE_RUSSIAN"] == "1" {
                    _ = try await ask("Столица Австралии? Ответь одним предложением.")
                    print("SMOKE OK")
                    exit(0)
                }

                let capital = try await ask("What is the capital of Australia? One sentence.")
                Self.expect("canberra", in: capital)
                let population = try await ask("About how many people live there? One sentence.")
                Self.expect(nil, in: population)

                if let image = InferenceEngine.makeTestImage() {
                    let shape = try await ask(
                        "What shape and color is in this picture? One sentence.", images: [image])
                    Self.expect("red", in: shape)
                }

                let title = try await complete(
                    UtilityRequest(
                        prompt: ChatContextPlanner.titlePrompt(
                            question: "What is the capital of Australia?", answer: capital),
                        maxTokens: ChatContextPlanner.titleMaxTokens, contextTokens: 2_048))
                print("SMOKE TITLE: \(title)")
                Self.expect(nil, in: title)

                await setToolsEnabled(true)
                let weather = try await ask("What is the weather in Berlin right now?")
                Self.expect(nil, in: weather)
                await setToolsEnabled(false)

                // Longer than what is left of the window but not than the
                // window itself: the old turns have to go.
                let filler = String(
                    repeating: "The harbour was quiet and the boats did not move. ",
                    count: settings.contextTokens / 14)
                _ = try await ask("Remember this text: \(filler)")
                let second = try await ask(
                    "\(filler)\n\nHow does this text describe the boats? One sentence.")
                Self.expect(nil, in: second)
            } catch {
                print("SMOKE FAILED: \(error)")
                exit(1)
            }
            print("SMOKE OK")
            exit(0)
        #endif
    }

    #if DEBUG
        private func ask(_ prompt: String, images: [Data] = []) async throws -> String {
            print("\nSMOKE ASK: \(prompt.prefix(80))")
            var answer = ""
            var pieces = 0
            for try await event in stream(prompt: prompt, images: images) {
                switch event {
                case .text(let piece):
                    answer += piece
                    pieces += 1
                case .restartText:
                    answer = ""
                    print("SMOKE: the text starts again")
                case .tool(let activity):
                    print("SMOKE TOOL: \(activity.name) \(activity.state) \(activity.detail)")
                case .info(let info):
                    print(
                        String(
                            format: "SMOKE INFO: %d + %d cached in %.2f s, %d out, %.1f tok/s, ",
                            info.promptTokens, info.cachedPromptTokens, info.promptSeconds,
                            info.generatedTokens, info.tokensPerSecond) + "\(info.stopReason)")
                case .reasoning:
                    break
                }
            }
            print("SMOKE ANSWER in \(pieces) pieces: \(answer)")
            return answer
        }

        private nonisolated static func expect(_ word: String?, in answer: String) {
            let found = word.map { answer.localizedCaseInsensitiveContains($0) } ?? true
            guard !answer.isEmpty, found else {
                print("SMOKE FAILED: expected \(word ?? "an answer")")
                exit(1)
            }
        }
    #endif
}
