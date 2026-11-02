import Foundation

/// Model metadata shared by the engine and the UI.
enum ModelCatalog {
    static let modelID = "LiquidAI/LFM3-1.7B-MLX-4bit"
    static let appTitle = "LFM3 Chat"
    static let shortName = "LFM3"
    static let modelTitle = "LFM3 1.7B · 4-bit MLX"
    static let approximateSize = "≈ 1 ГБ"
    static let systemPrompt =
        "Ты — полезный ассистент. Отвечай на языке пользователя, по умолчанию по-русски. Отвечай кратко и по делу."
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
        history: [ConversationTurn],
        progress: @Sendable @escaping (Double) -> Void
    ) async throws

    func stream(prompt: String) -> AsyncThrowingStream<InferenceEvent, Error>

    func clear() async
    func unload() async
    func runSmokeTest() async
}
