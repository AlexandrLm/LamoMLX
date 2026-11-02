import Foundation

/// One downloadable checkpoint. All variants share the same architecture,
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
    /// Default KV-cache capacity. The checkpoint supports 256K positions;
    /// users can raise this in Settings on devices with enough memory.
    static let defaultContextTokens = 8192
    static let systemPrompt =
        "Ты — полезный ассистент. Отвечай на языке пользователя, по умолчанию по-русски. Отвечай кратко и по делу."
}

/// Geometry of the checkpoint, used for KV-cache estimates.
enum ModelGeometry {
    static let layerCount = 24

    /// 6 full-attention layers plus 5 sliding-window layers.
    static let fullAttentionLayers = 6
    static let slidingAttentionLayers = 5
    static let slidingWindow = 256
    static let kvHeads = 4
    static let headDim = 128

    static var kvBytesPerTokenPerLayer: Int {
        2 * kvHeads * headDim * 2
    }

    /// Cache added by a token while the sliding window is still filling.
    static var kvBytesPerToken: Int {
        kvBytesPerTokenPerLayer * (fullAttentionLayers + slidingAttentionLayers)
    }

    static func kvCacheBytes(contextTokens: Int) -> Int {
        let tokens = max(0, contextTokens)
        let slidingTokens = min(tokens, slidingWindow)
        return (fullAttentionLayers * tokens + slidingAttentionLayers * slidingTokens)
            * kvBytesPerTokenPerLayer
    }
}

/// Editable generation parameters, persisted between launches. The defaults
/// match the values the app used before the settings screen became editable.
struct GenerationSettings: Codable, Equatable, Sendable {
    var temperature: Float
    var topP: Float
    var topK: Int
    var repetitionPenalty: Float
    var maxTokens: Int
    var contextTokens: Int

    static let defaults = GenerationSettings(
        temperature: 0.1,
        topP: 1.0,
        topK: 50,
        repetitionPenalty: 1.1,
        maxTokens: 4096,
        contextTokens: ModelCatalog.defaultContextTokens
    )

    static let contextOptions = [
        4096, 8192, 16_384, 32_768, 65_536, 131_072, 262_144,
    ]

    var estimatedKVCacheBytes: Int {
        ModelGeometry.kvCacheBytes(contextTokens: contextTokens)
    }

    func sanitized() -> GenerationSettings {
        var copy = self
        copy.temperature = min(max(copy.temperature, 0), 2)
        copy.topP = min(max(copy.topP, 0.1), 1)
        copy.topK = min(max(copy.topK, 0), 100)
        copy.repetitionPenalty = min(max(copy.repetitionPenalty, 1), 1.5)
        copy.maxTokens = min(max(copy.maxTokens, 128), 4096)
        if !Self.contextOptions.contains(copy.contextTokens) {
            copy.contextTokens = ModelCatalog.defaultContextTokens
        }
        return copy
    }

    static func load() -> GenerationSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
            let decoded = try? JSONDecoder().decode(Self.self, from: data)
        else {
            return .defaults
        }
        return decoded.sanitized()
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    private static let storageKey = "generationSettings.v1"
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

/// One tool call shown while the model works. The id stays stable between the
/// running and finished events so the same row can be updated in place.
nonisolated struct ToolActivity: Identifiable, Equatable, Sendable {
    nonisolated enum State: Sendable, Equatable {
        case running
        case finished
        case failed
    }

    let id: UUID
    let name: String
    let detail: String
    let state: State

    func replacing(state newState: State) -> ToolActivity {
        ToolActivity(id: id, name: name, detail: detail, state: newState)
    }
}

extension ToolActivity {
    nonisolated var title: String {
        switch name {
        case AgentToolName.webSearch.rawValue:
            return "Поиск в интернете"
        case AgentToolName.openLink.rawValue:
            return "Открываю ссылку"
        case AgentToolName.weather.rawValue:
            return "Смотрю погоду"
        default:
            return "Инструмент"
        }
    }

    nonisolated var symbolName: String {
        switch name {
        case AgentToolName.webSearch.rawValue:
            return "magnifyingglass"
        case AgentToolName.openLink.rawValue:
            return "link"
        case AgentToolName.weather.rawValue:
            return "cloud.sun"
        default:
            return "wrench.and.screwdriver"
        }
    }
}

/// Events a generation stream can produce, independent of MLX types.
nonisolated enum InferenceEvent: Sendable, Equatable {
    case reasoning(String)
    case text(String)
    case info(tokensPerSecond: Double)
    case tool(ToolActivity)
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
        settings: GenerationSettings,
        history: [ConversationTurn],
        progress: @Sendable @escaping (Double) -> Void
    ) async throws

    /// Replaces the chat session with new parameters while keeping the loaded
    /// weights. Used when generation settings change during a live chat.
    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws

    func stream(prompt: String) -> AsyncThrowingStream<InferenceEvent, Error>

    func clear() async
    func unload() async
    func runSmokeTest() async
}
