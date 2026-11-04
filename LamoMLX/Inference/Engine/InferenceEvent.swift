import Foundation

/// One tool call shown while the model works. The id stays stable between the
/// running and finished events so the same row can be updated in place.
nonisolated struct ToolActivity: Identifiable, Equatable, Sendable, Codable {
    nonisolated enum State: String, Sendable, Equatable, Codable {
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

/// End-of-turn statistics reported by the engine, detached from MLX types.
nonisolated struct InferenceInfo: Equatable, Sendable {
    nonisolated enum StopReason: String, Sendable, Equatable {
        case stop
        case length
        case cancelled
    }

    let tokensPerSecond: Double
    let promptTokens: Int
    let generatedTokens: Int
    let stopReason: StopReason
}

/// Events a generation stream can produce, independent of MLX types.
nonisolated enum InferenceEvent: Sendable, Equatable {
    case reasoning(String)
    case text(String)
    case info(InferenceInfo)
    case tool(ToolActivity)
}

nonisolated enum InferenceError: LocalizedError, Sendable {
    case notLoaded
    case busy
    case alreadyLoaded

    var errorDescription: String? {
        switch self {
        case .notLoaded:
            "Модель ещё не загружена."
        case .busy:
            "Модель уже отвечает."
        case .alreadyLoaded:
            "Уже загружена другая модель. Выгрузите её перед загрузкой новой."
        }
    }
}
