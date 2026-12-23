import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN
import MLXVLM
import Testing

@testable import LamoMLX

/// Runs the real decoding loop on a tiny LFM3 with random weights. A drafter
/// may only change the speed, so every token has to match plain decoding,
/// even though most random drafts are rejected.
///
/// Off the main actor, so the rest of the tests do not wait for the models. In
/// order, because MLX schedules work under one lock and parallel cases only
/// get in each other's way.
@Suite(.serialized)
nonisolated struct LFM3DrafterTests {
    private static let targetJSON = """
        {"model_type": "lfm3", "vocab_size": 24, "hidden_size": 32, "num_hidden_layers": 5,
         "num_attention_heads": 4, "num_key_value_heads": 2, "head_dim": 8,
         "intermediate_size": 48, "norm_eps": 1e-5, "conv_bias": false, "conv_L_cache": 4,
         "layer_types": ["conv", "sliding_attention", "conv", "full_attention", "conv"],
         "sliding_window": 16, "use_sandwich_norm": true, "tie_word_embeddings": true,
         "rope_parameters": {
            "full_attention": {"rope_theta": 1000000.0, "partial_rotary_factor": 0.5},
            "sliding_attention": {"rope_theta": 10000}}}
        """

    private static func drafterJSON(
        _ architecture: DraftModel.Architecture, taps: String = "[1, 3]", extra: String = ""
    ) -> String {
        """
        {"architectures": ["\(architecture.configurationName)"], "hidden_size": 32,
         "intermediate_size": 48, "num_hidden_layers": 2, "num_attention_heads": 4,
         "num_key_value_heads": 2, "head_dim": 8, "vocab_size": 24, "rms_norm_eps": 1e-5,
         "rope_theta": 1000000.0, "rope_is_neox_style": false, "block_size": 6,
         \(architecture == .dspark ? "\"markov_rank\": 8," : "")\(extra)
         "dflash_config": {"mask_token_id": 3, "target_layer_ids": \(taps)
         \(architecture == .dflash2
            ? ", \"conv_kernel_size\": 2, \"conv_group_size\": 8, \"selector_rank\": 8, \"selector_top_k\": 4"
            : "")}}
        """
    }

    private static func configuration(_ json: String) throws -> LFM3DrafterConfiguration {
        try JSONDecoder().decode(LFM3DrafterConfiguration.self, from: Data(json.utf8))
    }

    private static func makeModels(
        _ architecture: DraftModel.Architecture, penalty: Float?, turnStart: Int? = nil
    ) throws -> (LFM3Model, LFM3DraftTarget) {
        // A generator of its own: the global one is shared with other tests.
        let (base, drafter) = try withRandomState(MLXRandom.RandomState(seed: 7)) {
            (
                LFM3Model(
                    try JSONDecoder().decode(
                        LFM3Configuration.self, from: Data(targetJSON.utf8))),
                try LFM3Drafter(configuration(drafterJSON(architecture)))
            )
        }
        eval(base.parameters(), drafter.parameters())
        return (
            base,
            try LFM3DraftTarget(
                base: base, drafter: drafter, repetitionPenalty: penalty,
                repetitionContextSize: 12, checkpoint: PromptCheckpoint(turnStart: turnStart))
        )
    }

    private static func prompt(_ length: Int) -> LMInput {
        LMInput(text: .init(tokens: MLXArray((0 ..< length).map { Int32(($0 * 7 + 5) % 24) })))
    }

    @Test(arguments: DraftModel.Architecture.lfm3)
    func wrapperRepeatsTheLibraryModel(_ architecture: DraftModel.Architecture) throws {
        let (base, target) = try Self.makeModels(architecture, penalty: nil)
        let ids = Self.prompt(30).text.tokens[.newAxis]
        #expect(allClose(base(ids, cache: nil), target(ids, cache: nil), atol: 1e-5).item(Bool.self))

        // In pieces, past the sliding window.
        let baseCache = try base.newCache(parameters: nil)
        let cache = try target.newCache(parameters: nil)
        #expect(cache.count == baseCache.count + 2)
        for piece in [0 ..< 9, 9 ..< 10, 10 ..< 24, 24 ..< 30] {
            let part = ids[0..., piece]
            #expect(
                allClose(base(part, cache: baseCache), target(part, cache: cache), atol: 1e-4)
                    .item(Bool.self))
        }
        #expect(cache.suffix(2).map(\.offset) == [30, 30])
    }

    @Test(arguments: DraftModel.Architecture.lfm3, [nil, 1.3] as [Float?])
    func draftsNeverChangeTheAnswer(
        _ architecture: DraftModel.Architecture, penalty: Float?
    ) throws {
        let (base, target) = try Self.makeModels(architecture, penalty: penalty)
        // Both cross the sliding window of 16, the second one in its prompt.
        for (length, sizing) in [(1, MTPBlockSizing.adaptive), (21, .fixed)] {
            var plain = try TokenIterator(
                input: Self.prompt(length), model: base,
                parameters: GenerateParameters(
                    maxTokens: 18, temperature: 0, repetitionPenalty: penalty,
                    repetitionContextSize: 12))
            var expected = [Int]()
            while let token = plain.next() { expected.append(token) }

            var drafted = try MTPSpeculativeTokenIterator(
                input: Self.prompt(length), mainModel: target, drafter: target.drafter,
                parameters: GenerateParameters(maxTokens: 18, temperature: 0),
                blockSize: 6, blockSizing: sizing)
            var tokens = [Int]()
            while let token = drafted.next() { tokens.append(token) }
            #expect(tokens == expected)
            #expect(drafted.passthroughReason == nil)
            #expect(drafted.proposedDraftTokens > 0)
        }
    }

    /// The next prompt of a chat leaves out the reasoning, so it parts from the
    /// cache where the model's turn began and continues from the checkpoint.
    @Test(arguments: zip(DraftModel.Architecture.lfm3, [1.3, nil] as [Float?]))
    func aLaterPromptContinuesFromTheCheckpoint(
        _ architecture: DraftModel.Architecture, penalty: Float?
    ) throws {
        // Token 23 opens a turn; the texts below never contain it.
        func text(_ length: Int, _ step: Int) -> [Int32] {
            (0 ..< length).map { Int32(($0 * step + 5) % 23) }
        }
        let first = text(150, 7) + [23] + text(3, 2)
        let second = Array(first.prefix(152)) + text(40, 3) + [23] + text(2, 2)
        let unrelated = text(140, 5) + [23] + text(3, 2)

        func answer(_ prompt: [Int32], from target: LFM3DraftTarget) throws -> [Int] {
            var iterator = try MTPSpeculativeTokenIterator(
                input: LMInput(tokens: MLXArray(prompt)), mainModel: target,
                drafter: target.drafter,
                parameters: GenerateParameters(maxTokens: 7, temperature: 0), blockSize: 6)
            var tokens = [Int]()
            while let token = iterator.next() { tokens.append(token) }
            #expect(iterator.passthroughReason == nil)
            return tokens
        }
        let (base, target) = try Self.makeModels(architecture, penalty: penalty, turnStart: 23)
        let fresh = try LFM3DraftTarget(
            base: base, drafter: target.drafter, repetitionPenalty: penalty,
            repetitionContextSize: 12)
        // Some prompts twice: the first use must not change the checkpoint.
        for (prompt, restored) in [(first, [0]), (second, [150, 192]), (unrelated, [0, 140])] {
            let expected = try answer(prompt, from: fresh)
            #expect(fresh.checkpoint.restoredTokenCount == 0)
            for count in restored {
                #expect(try answer(prompt, from: target) == expected)
                #expect(target.checkpoint.restoredTokenCount == count)
            }
        }
    }

    @Test func restoredTokensCountAsCached() {
        let info = InferenceInfo(
            tokensPerSecond: 50, generatedTokens: 10, stopReason: .stop, promptTokens: 900,
            cachedPromptTokens: 0)
        #expect(info.counting(restored: 850).promptTokens == 50)
        #expect(info.counting(restored: 850).cachedPromptTokens == 850)
        #expect(info.counting(restored: 0) == info)
    }

    @Test func aDrafterRefusesAnotherTarget() throws {
        let (base, target) = try Self.makeModels(.dspark, penalty: nil)
        let (_, other) = try Self.makeModels(.dspark, penalty: nil)
        try target.drafter.validateCompatibility(with: target)
        #expect(throws: (any Error).self) { try target.drafter.validateCompatibility(with: base) }
        #expect(throws: (any Error).self) { try target.drafter.validateCompatibility(with: other) }
    }

    @Test func repetitionPenaltyLowersRecentTokensOnce() {
        let logits = MLXArray([4, -2, 6, 3, -1] as [Float], [1, 5])
        // Token 2 left the window, token 0 is in it twice.
        var penalty = DraftRepetitionPenalty(
            penalty: 2, contextSize: 3, recent: MLXArray([2, 0, 1, 0] as [Int32]))
        #expect(penalty.apply(to: logits).asArray(Float.self) == [2, -4, 6, 3, -1])

        // The selector of DFlash2 scores a few candidates, not the vocabulary.
        let candidates = MLXArray([3, 0, 1] as [Int32])
        let scores = MLXArray([3, 4, -2] as [Float])
        #expect(
            penalty.apply(to: scores, candidates: candidates).asArray(Float.self) == [3, 2, -4])

        penalty.append(MLXArray([3] as [Int32]))
        #expect(penalty.apply(to: logits).asArray(Float.self) == [2, -4, 6, 1.5, -1])
    }

    @Test func unusableConfigurationsAreRejected() throws {
        let valid = try Self.configuration(Self.drafterJSON(.dflash2))
        #expect(try valid.resolvedArchitecture() == .dflash2)
        for json in [
            Self.drafterJSON(.dspark).replacingOccurrences(
                of: "Lfm2DSparkDraftModel", with: "SomethingElse"),
            Self.drafterJSON(.dspark, taps: "[3, 1]"),
            Self.drafterJSON(.dspark, taps: "[]"),
            Self.drafterJSON(.dspark).replacingOccurrences(of: "\"markov_rank\": 8,", with: ""),
            Self.drafterJSON(.dflash2).replacingOccurrences(
                of: "\"selector_top_k\": 4", with: "\"selector_top_k\": 99"),
        ] {
            let configuration = try Self.configuration(json)
            #expect(throws: DrafterError.self) { try configuration.resolvedArchitecture() }
        }
        // A tap beyond the last layer of the model.
        let base = LFM3Model(
            try JSONDecoder().decode(LFM3Configuration.self, from: Data(Self.targetJSON.utf8)))
        let drafter = try LFM3Drafter(
            Self.configuration(Self.drafterJSON(.dspark, taps: "[1, 9]")))
        #expect(throws: DrafterError.self) {
            try LFM3DraftTarget(
                base: base, drafter: drafter, repetitionPenalty: nil, repetitionContextSize: 0)
        }
    }
}

/// The same promise for LFM3-VL, whose prompts may have images.
@Suite(.serialized)
nonisolated struct LFM3VisionDrafterTests {
    private static let imageToken: Int32 = 22

    private static let targetJSON = """
        {"model_type": "lfm3_vl", "image_token_id": 22, "video_token_id": 23,
         "downsample_factor": 2, "projector_hidden_size": 24, "projector_bias": true,
         "projector_layer_norm_eps": 1e-5, "projector_hidden_act": "gelu",
         "text_config":
            {"model_type": "lfm3", "vocab_size": 24, "hidden_size": 32, "num_hidden_layers": 5,
             "num_attention_heads": 4, "num_key_value_heads": 2, "head_dim": 8,
             "intermediate_size": 48, "norm_eps": 1e-5, "conv_bias": false, "conv_L_cache": 4,
             "layer_types": ["conv", "sliding_attention", "conv", "full_attention", "conv"],
             "sliding_window": 16, "use_sandwich_norm": true, "tie_word_embeddings": true,
             "rope_parameters": {
                "full_attention": {"rope_theta": 1000000.0, "partial_rotary_factor": 0.5},
                "sliding_attention": {"rope_theta": 10000}}},
         "vision_config":
            {"hidden_size": 16, "intermediate_size": 24, "num_attention_heads": 2,
             "num_key_value_heads": 1, "patch_size": 2, "temporal_patch_size": 2,
             "spatial_merge_size": 2, "in_channels": 3, "conv_kernel_size": 3, "norm_eps": 1e-5,
             "num_hidden_layers": 2, "layer_types": ["conv", "full_attention"],
             "rope_parameters": {"rope_type": "axial", "rope_theta": 1000000}}}
        """

    private static let drafterJSON = """
        {"architectures": ["Lfm2DSparkDraftModel"], "hidden_size": 32,
         "intermediate_size": 48, "num_hidden_layers": 2, "num_attention_heads": 4,
         "num_key_value_heads": 2, "head_dim": 8, "vocab_size": 24, "rms_norm_eps": 1e-5,
         "rope_theta": 1000000.0, "rope_is_neox_style": false, "block_size": 6,
         "markov_rank": 8, "dflash_config": {"mask_token_id": 3, "target_layer_ids": [1, 3]}}
        """

    private static func makeModels(
        penalty: Float?
    ) async throws -> (any LanguageModel, LFM3DraftTarget) {
        let (base, drafter) = try await withRandomState(MLXRandom.RandomState(seed: 11)) {
            (
                try await VLMModelFactory.shared.typeRegistry.createModel(
                    configuration: Data(targetJSON.utf8), modelType: "lfm3_vl"),
                try LFM3Drafter(
                    JSONDecoder().decode(
                        LFM3DrafterConfiguration.self, from: Data(drafterJSON.utf8)))
            )
        }
        eval(base.parameters(), drafter.parameters())
        return (
            base,
            try LFM3DraftTarget(
                base: base, drafter: drafter, repetitionPenalty: penalty,
                repetitionContextSize: 12)
        )
    }

    /// `parts` are runs of text of that length, with an image of four tokens
    /// between them.
    private static func prompt(_ parts: [Int]) -> LMInput {
        var tokens = [Int32]()
        for (index, length) in parts.enumerated() {
            if index > 0 { tokens += Array(repeating: imageToken, count: 4) }
            tokens += (0 ..< length).map { Int32(($0 * 7 + 5 + index) % 20) }
        }
        let images = parts.count - 1
        return LMInput(
            text: .init(tokens: MLXArray(tokens)[.newAxis]),
            image: images == 0
                ? nil
                : .init(
                    pixels: MLXRandom.normal([16 * images, 24], key: MLXRandom.key(3)),
                    frames: Array(repeating: THW(1, 4, 4), count: images)))
    }

    private struct FixedProcessor: UserInputProcessor, @unchecked Sendable {
        let input: LMInput
        func prepare(input: UserInput) async throws -> LMInput { self.input }
    }

    private static func parameters(step: Int, penalty: Float? = nil) -> GenerateParameters {
        var parameters = GenerateParameters(
            maxTokens: 18, temperature: 0, repetitionPenalty: penalty, repetitionContextSize: 12)
        parameters.prefill.stepSize = step
        return parameters
    }

    private static func answer(
        _ input: LMInput, base: any LanguageModel, penalty: Float?
    ) throws -> [Int] {
        var plain = try TokenIterator(
            input: input, model: base, parameters: parameters(step: 512, penalty: penalty))
        var tokens = [Int]()
        while let token = plain.next() { tokens.append(token) }
        return tokens
    }

    private static func draftedAnswer(
        _ input: LMInput, target: LFM3DraftTarget, cache: [KVCache]? = nil, step: Int
    ) throws -> [Int] {
        var drafted = try MTPSpeculativeTokenIterator(
            input: input, mainModel: target, drafter: target.drafter, mainCache: cache,
            parameters: parameters(step: step), blockSize: 6, blockSizing: .fixed)
        var tokens = [Int]()
        while let token = drafted.next() { tokens.append(token) }
        #expect(drafted.passthroughReason == nil)
        #expect(drafted.proposedDraftTokens > 0)
        return tokens
    }

    @Test func wrapperRepeatsTheLibraryModel() async throws {
        let (base, target) = try await Self.makeModels(penalty: nil)
        let ids = Self.prompt([30]).text.tokens
        #expect(allClose(base(ids, cache: nil), target(ids, cache: nil), atol: 1e-5).item(Bool.self))
        #expect(target.loraLayers.count == 5)
        #expect(target.toolCallFormat == base.toolCallFormat)
    }

    @Test(arguments: zip([[21], [7, 5], [3, 9, 14]], [nil, 1.3, nil] as [Float?]))
    func draftsNeverChangeTheAnswer(_ parts: [Int], penalty: Float?) async throws {
        let (base, target) = try await Self.makeModels(penalty: penalty)
        let input = Self.prompt(parts)
        let expected = try Self.answer(input, base: base, penalty: penalty)
        // Pieces of three split the images.
        for step in [512, 3] {
            // What `ChatSession` gets: a prompt without images.
            let prepared = try await DraftMediaProcessor(
                base: FixedProcessor(input: input), media: target.media
            ).prepare(input: UserInput(prompt: ""))
            #expect(prepared.image == nil)
            #expect(try Self.draftedAnswer(prepared, target: target, step: step) == expected)
            // And with the image in place.
            if input.image != nil {
                #expect(try Self.draftedAnswer(input, target: target, step: step) == expected)
            }
        }
        // The library's model still works after its layer was replaced.
        #expect(try Self.answer(input, base: base, penalty: penalty) == expected)
    }

    @Test(arguments: [3, 8, 12])
    func imagesInTheCacheAreNotReadAgain(cached: Int) async throws {
        let (base, target) = try await Self.makeModels(penalty: nil)
        let input = Self.prompt([3, 9, 14])
        let expected = try Self.answer(input, base: base, penalty: nil)
        let ids = input.text.tokens

        // The first image is tokens 3 to 6.
        let pixels = try #require(input.image?.pixels)
        let cache = try target.newCache(parameters: nil)
        if cached > 3 {
            let first = LMInput(
                text: .init(tokens: ids[0..., ..<cached]),
                image: .init(pixels: pixels[..<16], frames: [THW(1, 4, 4)]))
            guard
                case .tokens(let last) = try target.prepare(
                    first, cache: cache, state: nil, prefill: PrefillParameters())
            else {
                Issue.record("The iterator needs the last token")
                return
            }
            eval(target(last.tokens[.newAxis], cache: cache))
        } else {
            eval(target(ids[0..., ..<cached], cache: cache))
        }

        let processor = DraftMediaProcessor(
            base: FixedProcessor(input: input), media: target.media)
        _ = try await processor.prepare(input: UserInput(prompt: ""))
        let rest = LMInput(tokens: ids[0..., cached...])
        #expect(
            try Self.draftedAnswer(rest, target: target, cache: cache, step: 512) == expected)
    }

    @Test func imagesOfAnotherPromptAreRefused() async throws {
        let (_, target) = try await Self.makeModels(penalty: nil)
        _ = try await DraftMediaProcessor(
            base: FixedProcessor(input: Self.prompt([7, 5])), media: target.media
        ).prepare(input: UserInput(prompt: ""))
        #expect(throws: DrafterError.self) {
            try target.prepare(
                Self.prompt([6]), cache: try target.newCache(parameters: nil), state: nil,
                prefill: PrefillParameters())
        }
        // The next prompt is not affected.
        #expect(try Self.draftedAnswer(Self.prompt([6]), target: target, step: 512).count == 18)
    }
}
