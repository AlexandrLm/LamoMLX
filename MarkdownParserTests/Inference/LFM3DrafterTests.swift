import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN
import Testing

@testable import LamoMLX

/// Runs the real decoding loop on a tiny LFM3 with random weights. A drafter
/// may only change the speed, so every token has to match plain decoding,
/// even though random drafts are rejected all the time.
@Suite(.serialized)
struct LFM3DrafterTests {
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
        _ architecture: DraftModel.Architecture, penalty: Float?
    ) throws -> (LFM3Model, LFM3DraftTarget) {
        MLXRandom.seed(7)
        let base = LFM3Model(
            try JSONDecoder().decode(LFM3Configuration.self, from: Data(targetJSON.utf8)))
        let drafter = try LFM3Drafter(configuration(drafterJSON(architecture)))
        eval(base.parameters(), drafter.parameters())
        return (
            base,
            try LFM3DraftTarget(
                base: base, drafter: drafter, repetitionPenalty: penalty,
                repetitionContextSize: 12)
        )
    }

    private static func prompt(_ length: Int) -> LMInput {
        LMInput(text: .init(tokens: MLXArray((0 ..< length).map { Int32(($0 * 7 + 5) % 24) })))
    }

    @Test(arguments: DraftModel.Architecture.allCases)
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

    @Test(arguments: DraftModel.Architecture.allCases, [nil, 1.3] as [Float?])
    func draftsNeverChangeTheAnswer(
        _ architecture: DraftModel.Architecture, penalty: Float?
    ) throws {
        let (base, target) = try Self.makeModels(architecture, penalty: penalty)
        for length in [1, 21] {
            var plain = try TokenIterator(
                input: Self.prompt(length), model: base,
                parameters: GenerateParameters(
                    maxTokens: 32, temperature: 0, repetitionPenalty: penalty,
                    repetitionContextSize: 12))
            var expected = [Int]()
            while let token = plain.next() { expected.append(token) }

            for sizing in [MTPBlockSizing.fixed, .adaptive] {
                var drafted = try MTPSpeculativeTokenIterator(
                    input: Self.prompt(length), mainModel: target, drafter: target.drafter,
                    parameters: GenerateParameters(maxTokens: 32, temperature: 0),
                    blockSize: 6, blockSizing: sizing)
                var tokens = [Int]()
                while let token = drafted.next() { tokens.append(token) }
                #expect(tokens == expected)
                #expect(drafted.passthroughReason == nil)
                #expect(drafted.proposedDraftTokens > 0)
            }
        }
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
        MLXRandom.seed(7)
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
