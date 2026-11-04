import Foundation
import MLXLMCommon
import MLXVLM

/// Loads `model_type: "lfm3_vl"` checkpoints. Keeping the factory local leaves
/// the text-only path on `LLMModelFactory` untouched.
nonisolated enum LFM3VLFactory {
    static let shared = VLMModelFactory(
        typeRegistry: ModelTypeRegistry<LanguageModel>(creators: [
            "lfm3_vl": { data in
                let configuration = try JSONDecoder.json5().decode(
                    LFM3VLConfiguration.self, from: data)
                return LFM3VLModel(configuration)
            }
        ]),
        processorRegistry: ProcessorTypeRegistry(creators: [
            "Lfm3VlProcessor": { data, tokenizer in
                let configuration = try JSONDecoder.json5().decode(
                    LFM3VLProcessorConfiguration.self, from: data)
                return try LFM3VLProcessor(configuration, tokenizer: tokenizer)
            }
        ]),
        modelRegistry: AbstractModelRegistry(modelConfigurations: [])
    )
}
