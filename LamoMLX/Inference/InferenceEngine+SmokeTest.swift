import Foundation

#if canImport(Darwin)
    import Darwin
#endif

extension InferenceEngine {
    func runSmokeTest() async {
        #if DEBUG
            do {
                try await load(
                    modelID: ModelCatalog.defaultVariant.id,
                    settings: .defaults,
                    history: [],
                    progress: { _ in }
                )
            } catch {
                print("SMOKE FAILED: model is not ready: \(error)")
                exit(1)
            }

            guard session != nil else {
                print("SMOKE FAILED: model is not ready")
                exit(1)
            }

            print("SMOKE: model loaded")

            let prompts = [
                "Столица Австралии? Ответь одним предложением.",
                "А сколько примерно людей там живёт? Ответь одним предложением.",
            ]

            for (turn, prompt) in prompts.enumerated() {
                var reasoning = ""
                var answer = ""
                var tokensPerSecond: Double?

                do {
                    for try await event in stream(prompt: prompt) {
                        switch event {
                        case .reasoning(let chunk):
                            reasoning += chunk
                        case .text(let chunk):
                            answer += chunk
                        case .info(let speed):
                            tokensPerSecond = speed
                        case .tool:
                            break
                        }
                    }
                } catch {
                    print("SMOKE FAILED on turn \(turn + 1): \(error)")
                    exit(1)
                }

                let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                print("SMOKE REASONING \(turn + 1): \(reasoning.count) chars")
                print("SMOKE ANSWER \(turn + 1): \(trimmed.count) chars")
                if let tokensPerSecond {
                    print(
                        String(
                            format: "SMOKE SPEED %d: %.1f tok/s", turn + 1,
                            tokensPerSecond))
                }
                print(trimmed)

                guard !trimmed.isEmpty else {
                    print(
                        "SMOKE FAILED on turn \(turn + 1): answer is empty, the model likely ran out of tokens while reasoning"
                    )
                    exit(1)
                }
                guard !trimmed.contains(" thinking"), !trimmed.contains("</think>") else {
                    print("SMOKE FAILED on turn \(turn + 1): reasoning tags leaked into the answer")
                    exit(1)
                }
                guard Self.containsCyrillic(trimmed), Self.containsCyrillic(reasoning) else {
                    print("SMOKE FAILED on turn \(turn + 1): expected Russian answer and reasoning")
                    exit(1)
                }
            }

            print("SMOKE OK")
            exit(0)
        #endif
    }

    #if DEBUG
        nonisolated private static func containsCyrillic(_ text: String) -> Bool {
            text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        }
    #endif
}
