#if DEBUG
    /// A finished answer for previews and tests.
    nonisolated extension AnswerMetrics {
        static func sample(
            speed: Double, tokens: Int = 120, modelID: String? = nil, reading: Double = 0.4,
            reasoning: Double = 0, other: Double = 0, prompt: Int = 320, cached: Int = 1_480
        ) -> AnswerMetrics {
            let generation = Double(tokens) / speed
            return AnswerMetrics(
                modelID: modelID, steps: other > 0 ? 2 : 1, generatedTokens: tokens,
                generationSeconds: generation, promptTokens: prompt, cachedPromptTokens: cached,
                promptSeconds: reading, reasoningSeconds: reasoning,
                firstOutputSeconds: reading + 0.1,
                totalSeconds: reading + generation + other)
        }
    }
#endif
