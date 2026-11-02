import Foundation

/// One downloadable checkpoint. Both variants share the same architecture,
/// tokenizer and generation settings; only the weight precision differs.
struct ModelVariant: Identifiable, Hashable, Sendable {
    let id: String
    let bits: Int
    let title: String
    let approximateSize: String
    let weightsBytes: Int
}

extension ModelVariant {
    static let fourBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-4bit",
        bits: 4,
        title: "1.7B · 4-bit MLX",
        approximateSize: "≈ 1 ГБ",
        weightsBytes: 973_083_386
    )

    static let optiQ4Bit = ModelVariant(
        id: "mlx-community/LFM3-1.7B-OptiQ-4bit",
        bits: 4,
        title: "1.7B · OptiQ 4-bit",
        approximateSize: "≈ 1,36 ГБ",
        weightsBytes: 1_341_304_990
    )

    static let fiveBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-5bit",
        bits: 5,
        title: "1.7B · 5-bit MLX",
        approximateSize: "≈ 1,19 ГБ",
        weightsBytes: 1_189_135_385
    )

    static let sixBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-6bit",
        bits: 6,
        title: "1.7B · 6-bit MLX",
        approximateSize: "≈ 1,41 ГБ",
        weightsBytes: 1_405_187_179
    )

    static let eightBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-8bit",
        bits: 8,
        title: "1.7B · 8-bit MLX",
        approximateSize: "≈ 1,84 ГБ",
        weightsBytes: 1_837_290_805
    )
}

/// Model metadata shared by the engine and the UI.
enum ModelCatalog {
    static let appTitle = "LamoMLX"
    static let variants: [ModelVariant] = [
        .fourBit, .optiQ4Bit, .fiveBit, .sixBit, .eightBit,
    ]
    static let defaultVariant = ModelVariant.fourBit
    /// KV-cache capacity used on device. The checkpoint supports 256K
    /// positions, but that cache would not fit in a phone's memory.
    static let maxContextTokens = 8192
    static let systemPrompt =
        "Ты — полезный ассистент. Отвечай на языке пользователя, по умолчанию по-русски. Отвечай кратко и по делу."
}

/// Generation parameters shared by every checkpoint.
enum GenerationSettings {
    static let maxTokens = 4096
    static let temperature: Float = 0.1
    static let topP: Float = 1.0
    static let topK = 50
    static let repetitionPenalty: Float = 1.1
    static let repetitionContextSize = 64
}

/// A completed turn handed to the engine when recreating a session.
struct ConversationTurn: Sendable, Equatable {
    enum Role: Sendable {
        case user
        case assistant
    }

    let role: Role
    let text: String
}

/// Events a generation stream can produce, independent of MLX types.
enum InferenceEvent: Sendable, Equatable {
    case reasoning(String)
    case text(String)
    case info(tokensPerSecond: Double)
}

enum InferenceError: LocalizedError, Sendable {
    case notLoaded
    case busy

    var errorDescription: String? {
        switch self {
        case .notLoaded:
            "Модель ещё не загружена."
        case .busy:
            "Модель уже отвечает."
        }
    }
}

/// The contract the UI uses. Keeping MLX out of this protocol lets previews
/// and tests substitute a deterministic engine.
protocol InferenceEngineProtocol: Sendable {
    func load(
        modelID: String,
        history: [ConversationTurn],
        progress: @Sendable @escaping (Double) -> Void
    ) async throws

    func stream(prompt: String) -> AsyncThrowingStream<InferenceEvent, Error>

    func clear() async
    func unload() async
    func runSmokeTest() async
}
