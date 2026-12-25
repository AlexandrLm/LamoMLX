import Foundation

#if canImport(Darwin)
    import Darwin
#endif
import CoreGraphics
import ImageIO

extension InferenceEngine {
    func runSmokeTest() async {
        #if DEBUG
            let variant = Self.smokeVariant() ?? ModelCatalog.defaultVariant
            do {
                try await load(
                    model: variant,
                    settings: Self.smokeSettings(for: variant),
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

            let english = ProcessInfo.processInfo.environment["LAMOMLX_SMOKE_ENGLISH"] == "1"
            let prompts =
                english
                ? [
                    "What is the capital of Australia? Answer in one sentence.",
                    "About how many people live there? Answer in one sentence.",
                ]
                : [
                    "Столица Австралии? Ответь одним предложением.",
                    "А сколько примерно людей там живёт? Ответь одним предложением.",
                ]

            for (turn, prompt) in prompts.enumerated() {
                var reasoning = ""
                var answer = ""
                var tokensPerSecond: Double?
                var draft: DraftStatistics?

                do {
                    for try await event in stream(prompt: prompt) {
                        switch event {
                        case .reasoning(let chunk):
                            reasoning += chunk
                        case .text(let chunk):
                            answer += chunk
                        case .info(let info):
                            tokensPerSecond = info.tokensPerSecond
                            draft = info.draft
                        case .tool, .restartText:
                            break
                        }
                    }
                } catch is GPUWorkInterrupted {
                    // The app is quitting and ends the process itself.
                    print("SMOKE INTERRUPTED on turn \(turn + 1)")
                    return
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
                if let draft {
                    print(String(format: "SMOKE DRAFTER %d: %.2f tokens per pass", turn + 1, draft.tokensPerPass))
                }
                print(trimmed)

                guard !trimmed.isEmpty else {
                    print(
                        "SMOKE FAILED on turn \(turn + 1): answer is empty, the model likely ran out of tokens while reasoning"
                    )
                    print("SMOKE REASONING HEAD: \(reasoning.prefix(400))")
                    print("SMOKE REASONING TAIL: \(reasoning.suffix(1200))")
                    exit(1)
                }
                guard !trimmed.contains(" thinking"), !trimmed.contains("</think>") else {
                    print("SMOKE FAILED on turn \(turn + 1): reasoning tags leaked into the answer")
                    exit(1)
                }
                if !english {
                    guard Self.containsCyrillic(trimmed) else {
                        print("SMOKE FAILED on turn \(turn + 1): expected a Russian answer")
                        exit(1)
                    }
                }
            }

            print("SMOKE OK")
            exit(0)
        #endif
    }

    /// Vision smoke test: one image turn followed by a text-only turn. Run
    /// with `LAMOMLX_VL_MODEL_DIR` pointing at a downloaded checkpoint.
    func runVisionSmokeTest() async {
        #if DEBUG
            let visionVariant =
                Self.smokeVariant(where: \.supportsImages) ?? ModelVariant.visionOptiQ4Bit
            do {
                try await load(
                    model: visionVariant,
                    settings: Self.smokeSettings(for: visionVariant),
                    history: [],
                    progress: { _ in }
                )
            } catch {
                print("VL SMOKE FAILED: model is not ready: \(error)")
                exit(1)
            }

            guard session != nil else {
                print("VL SMOKE FAILED: model is not ready")
                exit(1)
            }
            print("VL SMOKE: model loaded")

            guard let image = Self.makeTestImage() else {
                print("VL SMOKE FAILED: could not render the test image")
                exit(1)
            }

            let turns: [(String, [Data])] = [
                ("Что изображено на этой картинке? Ответь по-русски одним предложением.", [image]),
                ("Какого цвета фигура? Ответь одним словом.", []),
            ]

            for (turn, (prompt, images)) in turns.enumerated() {
                var reasoning = ""
                var answer = ""
                var draft: DraftStatistics?

                do {
                    for try await event in stream(prompt: prompt, images: images) {
                        switch event {
                        case .reasoning(let chunk):
                            reasoning += chunk
                        case .text(let chunk):
                            answer += chunk
                        case .info(let info):
                            draft = info.draft
                        case .tool, .restartText:
                            break
                        }
                    }
                } catch {
                    print("VL SMOKE FAILED on turn \(turn + 1): \(error)")
                    exit(1)
                }

                let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                print("VL SMOKE REASONING \(turn + 1): \(reasoning.count) chars")
                print("VL SMOKE ANSWER \(turn + 1): \(trimmed)")
                if let draft {
                    print(
                        String(
                            format: "VL SMOKE DRAFTER %d: %.2f tokens per pass", turn + 1,
                            draft.tokensPerPass))
                }
                guard !trimmed.isEmpty else {
                    print("VL SMOKE FAILED on turn \(turn + 1): empty answer")
                    exit(1)
                }
                guard !trimmed.contains(" thinking"), !trimmed.contains("</think>") else {
                    print("VL SMOKE FAILED on turn \(turn + 1): reasoning tags leaked")
                    exit(1)
                }
                if turn == 1 {
                    guard trimmed.lowercased().contains("красн") else {
                        print(
                            "VL SMOKE FAILED on turn 2: expected the red shape, got \(trimmed)"
                        )
                        exit(1)
                    }
                }
            }

            print("VL SMOKE OK")
            exit(0)
        #endif
    }

    #if DEBUG
        /// Keeps routine smoke runs under the production token budget while
        /// allowing a short cap for debugging a single checkpoint.
        nonisolated private static func smokeSettings(for variant: ModelVariant) -> GenerationSettings {
            var settings = variant.adaptedSettings(.defaults)
            let environment = ProcessInfo.processInfo.environment
            if let raw = environment["LAMOMLX_SMOKE_MAX_TOKENS"],
                let maxTokens = Int(raw), maxTokens > 0
            {
                settings.maxTokens = maxTokens
            }
            if let raw = environment["LAMOMLX_SMOKE_TEMPERATURE"],
                let temperature = Float(raw)
            {
                settings.temperature = temperature
            }
            if let raw = environment["LAMOMLX_SMOKE_TOP_P"],
                let topP = Float(raw)
            {
                settings.topP = topP
            }
            if environment["LAMOMLX_SMOKE_THINKING"] == "0" {
                settings.thinkingEnabled = false
            }
            settings.draftModelID = environment["LAMOMLX_DRAFT_ID"]
            if let prompt = environment["LAMOMLX_SMOKE_SYSTEM_PROMPT"] {
                settings.systemPrompt = prompt
            }
            return settings
        }

        /// An explicit `LAMOMLX_VARIANT_ID` lets the CLI smoke tests cover any
        /// catalog checkpoint without changing the default chat selection.
        nonisolated static func smokeVariant(
            where predicate: (ModelVariant) -> Bool = { _ in true }
        ) -> ModelVariant? {
            guard
                let id = ProcessInfo.processInfo.environment["LAMOMLX_VARIANT_ID"],
                let variant = ModelCatalog.variants.first(where: { $0.id == id }),
                predicate(variant)
            else { return nil }
            return variant
        }

        nonisolated private static func containsCyrillic(_ text: String) -> Bool {
            text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        }

        /// A white square with a red circle, encoded as PNG.
        nonisolated private static func makeTestImage() -> Data? {
            let side = 512
            guard
                let context = CGContext(
                    data: nil, width: side, height: side, bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }

            context.setFillColor(
                CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.setFillColor(
                CGColor(red: 0.85, green: 0.12, blue: 0.12, alpha: 1))
            context.fillEllipse(
                in: CGRect(x: 156, y: 156, width: 200, height: 200))

            guard let image = context.makeImage() else { return nil }
            let output = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    output, "public.png" as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return output as Data
        }
    #endif
}
