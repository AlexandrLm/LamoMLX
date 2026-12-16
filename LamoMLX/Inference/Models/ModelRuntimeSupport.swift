import Foundation
import MLXLLM
import MLXLMCommon

/// Registers the app's custom model architecture and the chat conventions
/// that upstream `mlx-swift-lm` cannot infer from the model type alone.
///
/// Registration is idempotent and must run before a checkpoint is loaded.
nonisolated enum ModelRuntimeSupport {
    static let sparkModelType = "spark2_5"

    private actor Registrar {
        private var isRegistered = false

        func registerIfNeeded() async {
            guard !isRegistered else { return }
            await LLMTypeRegistry.shared.registerModelType(ModelRuntimeSupport.sparkModelType) {
                data in
                let configuration = try JSONDecoder.json5().decode(
                    Spark25Configuration.self, from: data)
                return Spark25Model(configuration)
            }
            ChatConventionsRegistry.shared.register(MiniCPM5ConventionsResolver())
            isRegistered = true
        }
    }

    private static let registrar = Registrar()

    /// Registers the custom architecture and MiniCPM5 conventions once, even
    /// when the chat engine and the benchmark engine load at the same time.
    static func registerIfNeeded() async {
        await registrar.registerIfNeeded()
    }
}

/// MiniCPM5 uses the generic `llama` architecture, so `LlamaModel` would pick
/// the Llama 3 inline-JSON parser from its large vocabulary. Its template
/// writes `<function name="...">` calls and `<think>` blocks instead.
nonisolated struct MiniCPM5ConventionsResolver: ChatConventionsResolving {
    static let reasoning = ReasoningConfig(
        startDelimiter: "<think>",
        endDelimiter: "</think>",
        promptStrategy: .templateFlag(key: "enable_thinking", defaultOn: true),
        isSpecialToken: false,
        implicitEndDelimiters: ["<function name=\""]
    )

    private func isMiniCPM5(modelId: String) -> Bool {
        modelId.lowercased().contains("minicpm5")
    }

    func toolCallFormat(modelId: String, modelType: String) -> ToolCallFormat? {
        isMiniCPM5(modelId: modelId) ? .miniCPM5 : nil
    }

    func reasoningConfig(modelId: String, modelType: String) -> ReasoningConfig? {
        isMiniCPM5(modelId: modelId) ? Self.reasoning : nil
    }
}
