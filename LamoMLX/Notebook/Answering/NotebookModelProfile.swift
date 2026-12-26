import Foundation

/// Everything in the notebook that depends on the model. The rest of the
/// pipeline is shared by all families; this is where a 1B model and a 4B
/// model get different amounts and shapes of context.
///
/// Values are starting points per tier; the notebook eval matrix tunes each
/// family (`--notebook-eval`).
nonisolated struct NotebookModelProfile: Sendable, Equatable {
    nonisolated enum Tier: String, Sendable {
        /// 3–4B: Qwen3.5-4B, Spark-X2.6-4B, Nanbeige4.3-3B.
        case large
        /// 1.7–2B: Qwen3.5-2B, LFM3-VL-2B, LFM3-1.7B, MiniCPM5-2B, Spark-1.7B.
        case medium
        /// ≈1B: MiniCPM5-1B.
        case small
    }

    nonisolated enum PassageOrder: String, Sendable {
        /// Passages in the order they appear in the documents.
        case documentOrder
        /// Weakest first, best right before the question: small models lean
        /// on the end of the context.
        case bestLast
    }

    let familyID: String
    let tier: Tier
    let maxPassages: Int
    let passageOrder: PassageOrder
    /// Reasoning for comparison questions. Overviews never think: in the
    /// smoke runs Qwen3.5-4B and Nanbeige spent the whole 3K budget
    /// thinking about a summary and returned nothing.
    let thinksOnGlobalQuestions: Bool
    /// All selected sources may go into the prompt. MiniCPM5-1B loses the
    /// question in a long system prompt and repeats passage headers, so it
    /// always answers from retrieved passages. So does the system model: whole
    /// sources stand in the instructions, which it trusts more than anything.
    let allowsFullMode: Bool
    /// Passages carry their "Title · p. 2 › Section" header.
    let labelsPassages: Bool
    let hasReasoningChannel: Bool
    /// A worked example of a cited answer in the instructions.
    let usesExample: Bool
    /// Page images a vision model may receive per answer.
    let pageImages: Int
    /// Sampling for answers from sources: steadier than the chat presets.
    let groundedSampling: ModelSamplingPreset
    /// Sampling when reasoning is on.
    let thinkingSampling: ModelSamplingPreset
    /// The family's card declares English and Chinese only.
    let limitedRussian: Bool
    /// Map-reduce over sections when summaries are missing.
    let mapReduce: Bool
    /// Prefill speed used until the device has measured one, tokens/s.
    let defaultPrefillTokensPerSecond: Double

    static func profile(for variant: ModelVariant) -> NotebookModelProfile {
        let family = variant.familyID
        let tier = tier(for: family)
        let isMac: Bool = {
            #if os(macOS)
                true
            #else
                false
            #endif
        }()

        let reasoning = variant.chatTemplateContext?["enable_thinking"] != nil
        let thinksOnGlobal: Bool
        switch tier {
        case .large:
            // Nanbeige's looped layers double every token's cost; on a phone
            // a long thought would take minutes.
            thinksOnGlobal = reasoning && (isMac || family != ModelFamily.nanbeigeThreeBID)
        case .medium, .small:
            thinksOnGlobal = false
        }

        let basePrefill: Double
        switch (tier, isMac) {
        case (.large, true): basePrefill = 700
        case (.medium, true): basePrefill = 1_500
        case (.small, true): basePrefill = 2_500
        case (.large, false): basePrefill = 180
        case (.medium, false): basePrefill = 400
        case (.small, false): basePrefill = 700
        }
        let prefill = family == ModelFamily.nanbeigeThreeBID ? basePrefill * 0.5 : basePrefill

        return NotebookModelProfile(
            familyID: family,
            tier: tier,
            maxPassages: tier == .large ? 8 : (tier == .medium ? 6 : 3),
            passageOrder: tier == .large ? .documentOrder : .bestLast,
            thinksOnGlobalQuestions: thinksOnGlobal,
            allowsFullMode: tier != .small && !variant.isSystem,
            labelsPassages: tier != .small,
            hasReasoningChannel: reasoning,
            usesExample: tier != .large,
            pageImages: variant.supportsImages ? (tier == .large ? 2 : 1) : 0,
            groundedSampling: groundedSampling(for: family),
            thinkingSampling: thinkingSampling(for: variant),
            limitedRussian: variant.prefersEnglishInstructions && !variant.isSystem,
            mapReduce: tier == .large,
            defaultPrefillTokensPerSecond: prefill)
    }

    static func tier(for familyID: String) -> Tier {
        switch familyID {
        case ModelFamily.qwen35FourBID, ModelFamily.sparkFourBID, ModelFamily.nanbeigeThreeBID:
            return .large
        case ModelFamily.miniCPM5OneBID:
            return .small
        default:
            return .medium
        }
    }

    /// Non-thinking presets from the model cards where they exist; otherwise
    /// a lower temperature than the chat preset. Grounded answers reward
    /// staying close to the passages over variety.
    static func groundedSampling(for familyID: String) -> ModelSamplingPreset {
        switch familyID {
        case ModelFamily.textID, ModelFamily.visionID:
            return ModelSamplingPreset(
                temperature: 0.1, topP: 1.0, topK: 50, repetitionPenalty: 1.05)
        case ModelFamily.qwen35FourBID, ModelFamily.qwen35TwoBID:
            return ModelSamplingPreset(
                temperature: 0.7, topP: 0.8, topK: 20, repetitionPenalty: 1.0)
        case ModelFamily.miniCPM5OneBID:
            // Low temperature and a firmer penalty: at 0.6 the 1B copies
            // whole passages in a loop.
            return ModelSamplingPreset(
                temperature: 0.3, topP: 0.8, topK: 20, repetitionPenalty: 1.1)
        case ModelFamily.miniCPM5TwoBID:
            return ModelSamplingPreset(
                temperature: 0.6, topP: 0.8, topK: 0, repetitionPenalty: 1.02)
        case ModelFamily.sparkFourBID:
            return ModelSamplingPreset(
                temperature: 0.6, topP: 0.9, topK: 0, repetitionPenalty: 1.0)
        case ModelFamily.sparkOnePointSevenBID:
            // At 0.6 the 1.7B often stops after a lone "[1]" or wanders off
            // the question; near-greedy decoding keeps it on the passage.
            return ModelSamplingPreset(
                temperature: 0.2, topP: 0.9, topK: 20, repetitionPenalty: 1.05)
        case ModelFamily.nanbeigeThreeBID:
            return ModelSamplingPreset(
                temperature: 0.5, topP: 0.9, topK: 20, repetitionPenalty: 1.0)
        default:
            return ModelSamplingPreset(
                temperature: 0.3, topP: 0.9, topK: 40, repetitionPenalty: 1.05)
        }
    }

    /// With reasoning on, the card presets apply; Qwen3.5-4B's 1.0 is kept
    /// below its thinking default because long sources make loops likelier.
    static func thinkingSampling(for variant: ModelVariant) -> ModelSamplingPreset {
        let card = variant.recommendedSampling
        return ModelSamplingPreset(
            temperature: min(card.temperature, 0.8), topP: card.topP, topK: card.topK,
            repetitionPenalty: card.repetitionPenalty)
    }
}

// MARK: - Budget

/// How much the model may read this turn, from two limits: memory for the
/// KV cache and the time to the first token on this device.
nonisolated struct NotebookBudget: Sendable, Equatable {
    /// KV window of the notebook session.
    let contextTokens: Int
    /// Tokens the answer (and its reasoning) may generate.
    let answerTokens: Int
    /// Prompt tokens per turn that keep the time to first token on target.
    let turnPromptTokens: Int
    /// The whole selected source set fits as a stable prefix.
    let fullModeTokens: Int

    #if os(macOS)
        static let targetFirstTokenSeconds = 4.0
        /// First turn of full mode reads every source; later turns are cheap.
        static let fullModeFirstTurnSeconds = 25.0
        static let maxNotebookContext = 65_536
    #else
        static let targetFirstTokenSeconds = 10.0
        static let fullModeFirstTurnSeconds = 40.0
        static let maxNotebookContext = 32_768
    #endif

    static func make(
        variant: ModelVariant,
        profile: NotebookModelProfile,
        thinking: Bool,
        prefillTokensPerSecond: Double?,
        extraResidentBytes: Int = 0,
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory),
        availableBytes: Int? = GenerationMemoryBudget.availableBytes
    ) -> NotebookBudget {
        // A 1B model that has not stopped by 512 tokens is copying passages.
        let answer = thinking ? 3_072 : (profile.tier == .small ? 512 : 1_280)

        // Largest context the weights, the KV cache and the other resident
        // models leave room for.
        var window = 4_096
        for option in [4_096, 8_192, 16_384, 32_768, 65_536]
        where option <= min(maxNotebookContext, variant.maxContextTokens) {
            let fits = GenerationMemoryBudget.fits(
                weightsBytes: variant.weightsBytes + extraResidentBytes,
                geometry: variant.geometry,
                contextTokens: option,
                physicalMemory: physicalMemory)
            var runtimeFits = true
            if let availableBytes {
                // The weights are already resident; only the cache must fit.
                let kv = variant.geometry.kvCacheBytes(contextTokens: option)
                runtimeFits = kv + GenerationMemoryBudget.runtimeReserveBytes <= availableBytes
            }
            if fits && runtimeFits { window = option }
        }

        let speed = max(50, prefillTokensPerSecond ?? profile.defaultPrefillTokensPerSecond)
        let turnPrompt = Int(speed * targetFirstTokenSeconds)
        let fullFirstTurn = Int(speed * fullModeFirstTurnSeconds)
        // Room for instructions, compact history and the question.
        let overhead = 1_500
        let fullMode = max(0, min(window - answer - overhead, fullFirstTurn))

        return NotebookBudget(
            contextTokens: window,
            answerTokens: answer,
            turnPromptTokens: max(1_200, min(turnPrompt, window - answer - overhead)),
            fullModeTokens: fullMode)
    }

    /// Passage tokens for a retrieval turn.
    func passageTokens(instructionsTokens: Int, historyTokens: Int, questionTokens: Int) -> Int {
        let fixed = questionTokens + 200
        let windowLeft = contextTokens - answerTokens - instructionsTokens - historyTokens - fixed
        return max(600, min(turnPromptTokens - fixed, windowLeft))
    }
}

/// Measured prefill speed per checkpoint on this device. Every notebook turn
/// updates a moving average, so budgets follow the real hardware.
nonisolated enum PrefillSpeedStore {
    private static func key(_ variantID: String) -> String {
        "notebook.prefillTPS.v1." + variantID
    }

    static func speed(for variantID: String) -> Double? {
        let value = UserDefaults.standard.double(forKey: key(variantID))
        return value > 0 ? value : nil
    }

    static func record(_ info: InferenceInfo, variantID: String) {
        guard let measured = info.prefillTokensPerSecond, measured.isFinite else { return }
        let previous = speed(for: variantID)
        // Weight the new sample by its size: a 4K-token prefill says more
        // than a 100-token one.
        let weight = min(0.5, Double(info.promptTokens) / 8_000)
        let next = previous.map { $0 * (1 - weight) + measured * weight } ?? measured
        UserDefaults.standard.set(next, forKey: key(variantID))
    }
}
