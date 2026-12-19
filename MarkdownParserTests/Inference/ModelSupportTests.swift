import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import Testing

@testable import LamoMLX

struct ModelGeometryTests {
    @Test func lfm3EstimateIncludesConvStateAndAttention() {
        let geometry = ModelGeometry.lfm3
        #expect(geometry.layerCount == 24)
        #expect(
            geometry.kvCacheBytes(contextTokens: 8192)
                == (6 * 8192 + 5 * 256) * 2048 + 13 * 24_576)
        #expect(geometry.kvCacheBytes(contextTokens: 0) == 0)
    }

    @Test func qwen35CountsFullAttentionAndLinearState() {
        let fourB = ModelGeometry.qwen35FourB
        #expect(fourB.layerCount == 32)
        #expect(fourB.fullAttentionLayers == 8)
        #expect(fourB.linearAttentionLayers == 24)
        #expect(fourB.kvBytesPerTokenPerLayer == 4096)
        #expect(
            fourB.kvCacheBytes(contextTokens: 8192)
                == 8 * 4096 * 8192 + 24 * (49_152 + 2_097_152))

        let twoB = ModelGeometry.qwen35TwoB
        #expect(twoB.layerCount == 24)
        #expect(twoB.fullAttentionLayers == 6)
        #expect(twoB.linearAttentionLayers == 18)
        #expect(twoB.kvBytesPerTokenPerLayer == 2048)
        #expect(
            twoB.kvCacheBytes(contextTokens: 8192)
                == 6 * 2048 * 8192 + 18 * (36_864 + 1_048_576))
    }

    @Test func miniCPM5UsesEveryLayerAsFullAttention() {
        let oneB = ModelGeometry.miniCPM5OneB
        #expect(oneB.layerCount == 24)
        #expect(oneB.fullAttentionLayers == 24)
        #expect(oneB.kvBytesPerTokenPerLayer == 1024)
        #expect(oneB.kvCacheBytes(contextTokens: 8192) == 24 * 1024 * 8192)

        let twoB = ModelGeometry.miniCPM5TwoB
        #expect(twoB.layerCount == 42)
        #expect(twoB.kvCacheBytes(contextTokens: 8192) == 42 * 1024 * 8192)
    }

    @Test func nanbeigeCountsBothLoopedPassesInTheKVCache() {
        let geometry = ModelGeometry.nanbeigeThreeB
        #expect(geometry.layerCount == 44)
        #expect(geometry.fullAttentionLayers == 44)
        #expect(geometry.kvBytesPerTokenPerLayer == 4096)
        #expect(
            geometry.kvCacheBytes(contextTokens: 8192)
                == 44 * 4096 * 8192)
        #expect(geometry.kvCacheBytes(contextTokens: 0) == 0)
    }

    @Test func sparkCapsSlidingLayersAtTheirWindow() {
        let fourB = ModelGeometry.sparkFourB
        #expect(fourB.layerCount == 36)
        #expect(fourB.fullAttentionLayers == 9)
        #expect(fourB.slidingAttentionLayers == 27)
        #expect(fourB.slidingWindow == 512)
        #expect(fourB.kvBytesPerTokenPerLayer == 4096)
        #expect(
            fourB.kvCacheBytes(contextTokens: 8192)
                == 9 * 4096 * 8192 + 27 * 4096 * 512)
        // Beyond the window only the nine full layers keep growing.
        #expect(
            fourB.kvCacheBytes(contextTokens: 1024)
                - fourB.kvCacheBytes(contextTokens: 512)
                == 9 * 4096 * 512)

        let small = ModelGeometry.sparkOnePointSevenB
        #expect(small.layerCount == 28)
        #expect(small.fullAttentionLayers == 7)
        #expect(small.slidingAttentionLayers == 21)
        #expect(
            small.kvCacheBytes(contextTokens: 8192)
                == 7 * 2048 * 8192 + 21 * 2048 * 512)
    }

    @Test func onlyHeavyCachesUseLongContextCompression() {
        // Light caches save tens of megabytes; not worth the slower decode.
        #expect(!ModelGeometry.lfm3.benefitsFromKVCompression)
        #expect(!ModelGeometry.qwen35TwoB.benefitsFromKVCompression)
        #expect(!ModelGeometry.sparkOnePointSevenB.benefitsFromKVCompression)

        #expect(ModelGeometry.miniCPM5OneB.benefitsFromKVCompression)
        #expect(ModelGeometry.miniCPM5TwoB.benefitsFromKVCompression)
        #expect(ModelGeometry.qwen35FourB.benefitsFromKVCompression)
        #expect(ModelGeometry.sparkFourB.benefitsFromKVCompression)
        #expect(ModelGeometry.nanbeigeThreeB.benefitsFromKVCompression)

        var settings = GenerationSettings.defaults
        #expect(ModelVariant.nanbeigeThreeB4Bit.usesKVCompression(settings))
        #expect(!ModelVariant.sparkOnePointSevenB6Bit.usesKVCompression(settings))
        settings.compressLongContext = false
        #expect(!ModelVariant.nanbeigeThreeB4Bit.usesKVCompression(settings))
    }

    @Test func compressionShrinksOnlyLongFullAttentionHistory() {
        let start = KVCompression.startTokens
        let spark = ModelGeometry.sparkFourB
        // Short chats stay fp16.
        #expect(
            spark.compressedKVCacheBytes(contextTokens: start)
                == spark.kvCacheBytes(contextTokens: start))

        let tokens = 32_768
        let full = 9 * 4096 * tokens
        let sliding = 27 * 4096 * 512
        #expect(spark.kvCacheBytes(contextTokens: tokens) == full + sliding)
        #expect(
            spark.compressedKVCacheBytes(contextTokens: tokens)
                == Int((Double(full) / KVCompression.ratio).rounded(.up)) + sliding)

        // Ineligible families report the fp16 size.
        let lfm3 = ModelGeometry.lfm3
        #expect(
            lfm3.compressedKVCacheBytes(contextTokens: tokens)
                == lfm3.kvCacheBytes(contextTokens: tokens))
    }

    @Test func longContextCacheIsUncappedTurboQuant() throws {
        let configuration = try #require(InferenceEngine.longContextKVCache)
        #expect(configuration.strategy.identifier == .turboQuant)
        // A capacity would make MLX build uncompressible rotating caches.
        #expect(configuration.capacity == nil)
        #expect(configuration.compatibility == .requireAtLeastOneLayer)
    }

    @Test func conversationStatsUseTheVariantGeometry() {
        let messages = [ChatMessage(role: .assistant, text: String(repeating: "a", count: 4000))]
        let spark = ConversationStats(
            messages: messages,
            systemPrompt: nil,
            contextLimit: 8192,
            geometry: .sparkFourB
        )
        let lfm = ConversationStats(
            messages: messages,
            systemPrompt: nil,
            contextLimit: 8192
        )

        #expect(spark.geometry == .sparkFourB)
        #expect(lfm.geometry == .lfm3)
        #expect(spark.maxKVCacheBytes == ModelGeometry.sparkFourB.kvCacheBytes(contextTokens: 8192))
        #expect(lfm.maxKVCacheBytes == ModelGeometry.lfm3.kvCacheBytes(contextTokens: 8192))
        #expect(spark.maxKVCacheBytes != lfm.maxKVCacheBytes)
    }
}

struct ModelRuntimeSupportTests {
    private static let tinySparkConfig = """
        {
          "model_type": "spark2_5",
          "hidden_size": 32,
          "num_hidden_layers": 4,
          "intermediate_size": 64,
          "num_attention_heads": 2,
          "num_key_value_heads": 1,
          "head_dim": 16,
          "vocab_size": 64,
          "max_position_embeddings": 1024,
          "rms_norm_eps": 1e-6,
          "sliding_window": 8,
          "tie_word_embeddings": true,
          "layer_types": [
            "sliding_attention", "sliding_attention",
            "sliding_attention", "full_attention"
          ],
          "rope_parameters": {
            "full_attention": {"partial_rotary_factor": 0.25, "rope_theta": 5000000},
            "sliding_attention": {"partial_rotary_factor": 1.0, "rope_theta": 10000}
          }
        }
        """

    @Test func sparkConfigurationDecodesAndFallsBackToTheSchedule() throws {
        let data = Data(Self.tinySparkConfig.utf8)
        let configuration = try JSONDecoder.json5().decode(Spark25Configuration.self, from: data)
        #expect(configuration.headDim == 16)
        #expect(configuration.resolvedLayerTypes.filter { $0 == "full_attention" }.count == 1)
        #expect(configuration.ropeParameters.fullAttention.partialRotaryFactor == 0.25)
        #expect(configuration.ropeParameters.slidingAttention.ropeTheta == 10_000)

        var fallback = configuration
        fallback.layerTypes = []
        #expect(fallback.resolvedLayerTypes == [
            "sliding_attention", "sliding_attention", "sliding_attention", "full_attention",
        ])
    }

    @Test func sparkModelRegistersAndDeclaresConventions() async throws {
        await ModelRuntimeSupport.registerIfNeeded()
        let data = Data(Self.tinySparkConfig.utf8)
        let model = try await LLMTypeRegistry.shared.createModel(
            configuration: data, modelType: ModelRuntimeSupport.sparkModelType)
        let spark = try #require(model as? Spark25Model)
        #expect(spark.toolCallFormat == .glm4)
        let reasoning = try #require(spark.reasoningConfig)
        #expect(reasoning.startDelimiter == "<think>")
        #expect(reasoning.endDelimiter == "</think>")
        #expect(reasoning.promptStrategy == .templateFlag(key: "enable_thinking", defaultOn: true))
        #expect(reasoning.implicitEndDelimiters == ["<tool_call>"])
    }

    @Test func miniCPM5ConventionsOverrideTheLlamaDefault() async {
        await ModelRuntimeSupport.registerIfNeeded()
        let registry = ChatConventionsRegistry.shared
        #expect(
            registry.toolCallFormat(
                modelId: "openbmb/MiniCPM5-2B-MLX", modelType: "llama") == .miniCPM5)
        let reasoning = registry.reasoningConfig(
            modelId: "mlx-community/MiniCPM5-1B-8bit", modelType: "llama")
        #expect(reasoning?.startDelimiter == "<think>")
        #expect(reasoning?.endDelimiter == "</think>")
        #expect(reasoning?.promptStrategy == .templateFlag(key: "enable_thinking", defaultOn: true))
        #expect(
            registry.toolCallFormat(
                modelId: "LiquidAI/LFM3-1.7B-MLX-4bit", modelType: "lfm3") == nil)
    }

    @Test func sparkModelBuildsTheExpectedModulePathsAndCaches() throws {
        let configuration = try JSONDecoder.json5().decode(
            Spark25Configuration.self, from: Data(Self.tinySparkConfig.utf8))
        let model = Spark25Model(configuration)
        let modules = model.namedModules().map { $0.0 }
        for expected in [
            "model.embedding",
            "model.layers.0.self_attn.q_k_v_proj",
            "model.layers.0.self_attn.g_proj",
            "model.layers.0.self_attn.out_proj",
            "model.layers.0.mlp.gate_proj",
            "model.layers.0.mlp.up_proj",
            "model.layers.0.mlp.down_proj",
            "model.layers.0.input_layernorm",
            "model.norm",
        ] {
            #expect(modules.contains { $0.hasSuffix(expected) }, "Missing module \(expected)")
        }

        let parameters = GenerateParameters(maxKVSize: 64)
        let caches = try model.newCache(parameters: parameters)
        #expect(caches.count == configuration.hiddenLayers)
    }

    @Test func sparkSanitizeDropsTiedHeadAndRotaryFrequencies() throws {
        let configuration = try JSONDecoder.json5().decode(
            Spark25Configuration.self, from: Data(Self.tinySparkConfig.utf8))
        let model = Spark25Model(configuration)
        let weights: [String: MLXArray] = [
            "model.embedding.weight": MLXArray.zeros([64, 32]),
            "model.layers.0.self_attn.rotary_emb.inv_freq": MLXArray.zeros([8]),
            "lm_head.weight": MLXArray.zeros([64, 32]),
            "model.norm.weight": MLXArray.zeros([32]),
        ]
        let sanitized = try model.sanitize(weights: weights)
        #expect(Set(sanitized.keys) == ["model.embedding.weight", "model.norm.weight"])

        var untied = configuration
        untied.tieWordEmbeddings = false
        let untiedModel = Spark25Model(untied)
        let kept = try untiedModel.sanitize(weights: weights)
        #expect(Set(kept.keys) == [
            "model.embedding.weight", "lm_head.weight", "model.norm.weight",
        ])
    }

    @Test func sparkForwardAndDecodeProduceLogits() throws {
        MLXRandom.seed(0)
        let configuration = try JSONDecoder.json5().decode(
            Spark25Configuration.self, from: Data(Self.tinySparkConfig.utf8))
        let model = Spark25Model(configuration)
        let caches = try model.newCache(parameters: GenerateParameters(maxKVSize: 64))

        let prompt = MLXArray([Int32(1), Int32(2), Int32(3)]).reshaped(1, 3)
        let logits = model(prompt, cache: caches)
        eval(logits)
        #expect(logits.shape == [1, 3, 64])
        #expect(isFinite(logits).all().item(Bool.self))

        let next = MLXArray([Int32(4)]).reshaped(1, 1)
        let step = model.nextTokenLogits(
            LMInput.Text(tokens: next), cache: caches, state: nil)
        eval(step.logits)
        #expect(step.logits.shape == [1, 1, 64])
        #expect(isFinite(step.logits).all().item(Bool.self))
    }

    private static let tinyNanbeigeConfig = """
        {
          "model_type": "nanbeige",
          "architectures": ["NanbeigeForCausalLM"],
          "hidden_size": 32,
          "num_hidden_layers": 2,
          "intermediate_size": 64,
          "num_attention_heads": 2,
          "num_key_value_heads": 1,
          "head_dim": 16,
          "vocab_size": 64,
          "rms_norm_eps": 1e-6,
          "rope_theta": 10000,
          "max_position_embeddings": 1024,
          "num_loops": 2,
          "loop_loss_weights": [],
          "tie_word_embeddings": false
        }
        """

    @Test func nanbeigeModelUsesLoopedCachesAndXmlTools() async throws {
        let data = Data(Self.tinyNanbeigeConfig.utf8)
        let model = try await LLMTypeRegistry.shared.createModel(
            configuration: data, modelType: "nanbeige")
        let nanbeige = try #require(model as? NanbeigeModel)
        #expect(nanbeige.toolCallFormat == .xmlFunction)
        let reasoning = try #require(nanbeige.reasoningConfig)
        #expect(reasoning.startDelimiter == "<think>")
        #expect(reasoning.endDelimiter == "</think>")
        #expect(reasoning.promptStrategy == .templateFlag(key: "enable_thinking", defaultOn: true))

        let caches = try nanbeige.newCache(parameters: GenerateParameters(maxKVSize: 64))
        #expect(caches.count == 4)
        let prompt = MLXArray([Int32(1), Int32(2), Int32(3)]).reshaped(1, 3)
        let logits = nanbeige(prompt, cache: caches)
        eval(logits)
        #expect(logits.shape == [1, 3, 64])
        #expect(isFinite(logits).all().item(Bool.self))

        let next = MLXArray([Int32(4)]).reshaped(1, 1)
        let decoded = nanbeige(next, cache: caches)
        eval(decoded)
        #expect(decoded.shape == [1, 1, 64])
        #expect(isFinite(decoded).all().item(Bool.self))
    }

    @Test @MainActor func chatTemplateInTokenizerConfigCountsAsDownloaded() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("model-library-template-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // Nanbeige ships the template inside tokenizer_config.json and has no
        // chat_template.jinja; the library must still accept it as complete.
        let config = #"{"chat_template": "{% for message in messages %}{{ message.content }}{% endfor %}"}"#
        try Data(config.utf8).write(to: root.appendingPathComponent("tokenizer_config.json"))
        #expect(ModelLibrary.hasChatTemplate(in: root))

        // A standalone jinja file also counts.
        let jinjaRoot = root.appendingPathComponent("jinja")
        try FileManager.default.createDirectory(at: jinjaRoot, withIntermediateDirectories: true)
        try Data("{{ messages }}".utf8).write(to: jinjaRoot.appendingPathComponent("chat_template.jinja"))
        #expect(ModelLibrary.hasChatTemplate(in: jinjaRoot))

        // Neither template nor a non-empty embedded template is incomplete.
        let emptyRoot = root.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: emptyRoot, withIntermediateDirectories: true)
        try Data(#"{"chat_template": null}"#.utf8).write(
            to: emptyRoot.appendingPathComponent("tokenizer_config.json"))
        #expect(!ModelLibrary.hasChatTemplate(in: emptyRoot))
    }

    @Test func toolParsersDecodeEachNewFamilyWireFormat() throws {
        let schemas = AgentTools.schemas

        let mini = try #require(
            ToolCallFormat.miniCPM5.createParser().parse(
                content:
                    "<function name=\"get_weather\"><param name=\"location\">Москва</param></function>",
                tools: schemas))
        #expect(mini.function.name == AgentToolName.weather.rawValue)

        let spark = try #require(
            ToolCallFormat.glm4.createParser().parse(
                content:
                    "<tool_call>get_weather<arg_key>location</arg_key><arg_value>Москва</arg_value></tool_call>",
                tools: schemas))
        #expect(spark.function.name == AgentToolName.weather.rawValue)

        let qwen = try #require(
            ToolCallFormat.qwen35.createParser().parse(
                content:
                    "<tool_call><function=get_weather><parameter=location>Москва</parameter></function></tool_call>",
                tools: schemas))
        #expect(qwen.function.name == AgentToolName.weather.rawValue)

        let nanbeige = try #require(
            ToolCallFormat.xmlFunction.createParser().parse(
                content:
                    "<tool_call>\n<function=get_weather>\n<parameter=location>\nМосква\n</parameter>\n</function>\n</tool_call>",
                tools: schemas))
        #expect(nanbeige.function.name == AgentToolName.weather.rawValue)
    }

    @Test func newFamiliesPassEnableThinkingToTheChatTemplate() {
        for variant in [
            ModelVariant.qwen35FourB4Bit, ModelVariant.qwen35TwoB4Bit,
            ModelVariant.miniCPM5OneB4Bit, ModelVariant.miniCPM5TwoB4Bit,
            ModelVariant.sparkFourB4Bit, ModelVariant.sparkOnePointSevenB4Bit,
            ModelVariant.nanbeigeThreeB4Bit, ModelVariant.nanbeigeThreeB6Bit,
            ModelVariant.nanbeigeThreeB8Bit,
        ] {
            let context = variant.chatTemplateContext
            #expect(context?["enable_thinking"] as? Bool == true)
        }
        #expect(ModelVariant.fourBit.chatTemplateContext == nil)
        #expect(ModelVariant.visionOptiQ4Bit.chatTemplateContext == nil)
    }

    @Test func limitedRussianFamiliesSwapTheUntouchedDefaultPrompt() {
        let russianDefault = ModelCatalog.systemPrompt
        #expect(ModelVariant.fourBit.prefersEnglishInstructions == false)
        #expect(ModelVariant.qwen35TwoB4Bit.prefersEnglishInstructions == false)
        #expect(ModelVariant.miniCPM5OneB4Bit.prefersEnglishInstructions)
        #expect(ModelVariant.miniCPM5TwoB4Bit.prefersEnglishInstructions)
        #expect(ModelVariant.sparkFourB4Bit.prefersEnglishInstructions)
        #expect(ModelVariant.sparkOnePointSevenB4Bit.prefersEnglishInstructions)
        #expect(ModelVariant.nanbeigeThreeB4Bit.prefersEnglishInstructions)
        #expect(ModelVariant.nanbeigeThreeB6Bit.prefersEnglishInstructions)
        #expect(ModelVariant.nanbeigeThreeB8Bit.prefersEnglishInstructions)

        let mini = ModelVariant.miniCPM5TwoB4Bit.adaptedSettings(.defaults)
        #expect(mini.systemPrompt == ModelCatalog.englishSystemPrompt)
        #expect(mini.systemPrompt.contains("Russian"))
        #expect(mini.systemPrompt != russianDefault)

        let qwen = ModelVariant.qwen35TwoB4Bit.adaptedSettings(.defaults)
        #expect(qwen.systemPrompt == russianDefault)

        // Switching back to a Russian-capable checkpoint restores the Russian
        // default, while a prompt written by the user is never replaced.
        let back = ModelVariant.fourBit.adaptedSettings(mini)
        #expect(back.systemPrompt == russianDefault)
        var custom = GenerationSettings.defaults
        custom.systemPrompt = "Отвечай только списками."
        let kept = ModelVariant.sparkFourB4Bit.adaptedSettings(custom)
        #expect(kept.systemPrompt == "Отвечай только списками.")
        #expect(ModelCatalog.isDefaultSystemPrompt(russianDefault))
        #expect(ModelCatalog.isDefaultSystemPrompt(ModelCatalog.englishSystemPrompt))
        #expect(!ModelCatalog.isDefaultSystemPrompt("свой промпт"))
    }

    @Test func clampingSettingsFitsTheCheckpointWindow() {
        let huge = 1 << 40
        var large = GenerationSettings.defaults
        large.contextTokens = 262_144
        large.maxTokens = 32_768

        let mini = ModelVariant.miniCPM5OneB4Bit.clampedSettings(
            large, physicalMemory: huge)
        #expect(mini.contextTokens == 131_072)
        #expect(mini.maxTokens <= GenerationSettings.maxOutputTokens(for: 131_072))

        var oversizedMax = large
        oversizedMax.maxTokens = 16_384
        oversizedMax.contextTokens = 131_072
        let unchanged = ModelVariant.miniCPM5OneB4Bit.clampedSettings(
            oversizedMax, physicalMemory: huge)
        #expect(unchanged == oversizedMax)

        let small = ModelVariant.qwen35TwoB4Bit.clampedSettings(
            GenerationSettings(
                temperature: 0.1, topP: 1, topK: 50, repetitionPenalty: 1.1,
                maxTokens: 8_192, contextTokens: 1_000),
            physicalMemory: huge)
        #expect(small.contextTokens == 2_048)
        #expect(small.maxTokens == 2_048)

        var sparkDraft = GenerationSettings.defaults
        sparkDraft.contextTokens = 1_048_576
        sparkDraft.maxTokens = 32_768
        let spark = ModelVariant.sparkFourB4Bit.clampedSettings(
            sparkDraft, physicalMemory: huge)
        #expect(spark == sparkDraft)
        #expect(spark.contextTokens == 1_048_576)

        var nanbeigeDraft = GenerationSettings.defaults
        nanbeigeDraft.contextTokens = 1_048_576
        nanbeigeDraft.maxTokens = 32_768
        let nanbeige = ModelVariant.nanbeigeThreeB4Bit.clampedSettings(
            nanbeigeDraft, physicalMemory: huge)
        #expect(nanbeige.contextTokens == 524_288)
        #expect(nanbeige.maxTokens <= GenerationSettings.maxOutputTokens(for: 524_288))
    }

    @Test func clampingKeepsWeightsAndKVCacheInsideTheMemoryBudget() {
        let huge = 1 << 40
        let eightGB = 8 << 30
        let variant = ModelVariant.nanbeigeThreeB4Bit

        #expect(variant.maxSafeContextTokens(physicalMemory: huge) == 524_288)
        #expect(variant.defaultContextTokens(physicalMemory: huge) == ModelCatalog.defaultContextTokens)

        let limit = GenerationMemoryBudget.limitBytes(physicalMemory: eightGB)
        let fitting = variant.contextOptions.filter {
            variant.estimatedMemoryBytes(contextTokens: $0) <= limit
        }
        let safe = variant.maxSafeContextTokens(physicalMemory: eightGB)
        #expect(!fitting.isEmpty)
        #expect(safe == fitting.last)
        #expect(safe < 524_288)
        #expect(variant.estimatedMemoryBytes(contextTokens: safe) <= limit)
        #expect(variant.clampedContextTokens(1_048_576, physicalMemory: eightGB) == safe)

        var draft = GenerationSettings.defaults
        draft.contextTokens = 524_288
        draft.maxTokens = 32_768
        let clamped = variant.clampedSettings(draft, physicalMemory: eightGB)
        #expect(clamped.contextTokens == safe)
        #expect(clamped.maxTokens <= GenerationSettings.maxOutputTokens(for: safe))

        // A tighter device keeps only the smallest preset, even though 8K is
        // the app-wide default.
        let tight = variant.defaultContextTokens(physicalMemory: 7 << 30)
        #expect(tight == 4_096)
        let recommended = variant.recommendedSettings(physicalMemory: 7 << 30)
        #expect(recommended.contextTokens == 4_096)
        #expect(recommended.maxTokens <= GenerationSettings.maxOutputTokens(for: 4_096))
    }

}
