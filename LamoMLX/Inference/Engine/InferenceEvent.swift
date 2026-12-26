import Foundation

/// A web page a tool used while producing an answer. Stored with the message
/// so the sources survive reopening a chat and can be shown as links.
nonisolated struct ToolSource: Identifiable, Equatable, Sendable, Codable {
    let title: String
    let url: String

    var id: String { url }

    var canonicalKey: String {
        guard let url = URL(string: url) else { return url }
        return ToolSupport.canonicalKey(for: url)
    }
}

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
    /// Pages returned by the tool. Optional so activities written by older
    /// builds still decode.
    let sources: [ToolSource]?
    /// Why the call failed or was refused, in a few words for the reader.
    let note: String?

    /// The app's own check of a finished project, listed among the steps.
    static let projectCheckName = "check_project"
    /// A call the model wrote so badly that it never reached a tool.
    static let rejectedCallName = "rejected_call"

    init(
        id: UUID,
        name: String,
        detail: String,
        state: State,
        sources: [ToolSource]? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.name = name
        self.detail = detail
        self.state = state
        self.sources = sources
        self.note = note
    }

    func replacing(state newState: State) -> ToolActivity {
        ToolActivity(
            id: id,
            name: name,
            detail: detail,
            state: newState,
            sources: sources,
            note: note
        )
    }
}

extension ToolActivity {
    nonisolated var title: String {
        switch name {
        case AgentToolName.webSearch.rawValue:
            return String(localized: "Поиск в интернете")
        case AgentToolName.openLink.rawValue:
            return String(localized: "Открываю ссылку")
        case AgentToolName.weather.rawValue:
            return String(localized: "Смотрю погоду")
        case AgentFileToolName.listFiles.rawValue:
            return String(localized: "Смотрю файлы")
        case AgentFileToolName.readFile.rawValue:
            return String(localized: "Читаю файл")
        case AgentFileToolName.searchFiles.rawValue:
            return String(localized: "Ищу в файлах")
        case AgentFileToolName.writeFile.rawValue:
            return String(localized: "Записываю файл")
        case AgentFileToolName.patchFile.rawValue:
            return String(localized: "Меняю файл")
        case AgentFileToolName.deleteFile.rawValue:
            return String(localized: "Удаляю файл")
        case Self.projectCheckName:
            return String(localized: "Проверяю приложение")
        case Self.rejectedCallName:
            return String(localized: "Повторяю шаг")
        default:
            return String(localized: "Инструмент")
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
        case AgentFileToolName.listFiles.rawValue:
            return "folder"
        case AgentFileToolName.readFile.rawValue:
            return "doc.text"
        case AgentFileToolName.searchFiles.rawValue:
            return "magnifyingglass"
        case AgentFileToolName.writeFile.rawValue:
            return "doc.badge.plus"
        case AgentFileToolName.patchFile.rawValue:
            return "pencil.line"
        case AgentFileToolName.deleteFile.rawValue:
            return "trash"
        case Self.projectCheckName:
            return "checklist"
        case Self.rejectedCallName:
            return "arrow.clockwise"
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
        /// The app left the foreground and iOS stopped the GPU work.
        case interrupted
    }

    let tokensPerSecond: Double
    let generatedTokens: Int
    let stopReason: StopReason
    /// Prompt tokens actually prefilled this turn. A reused cache prefix is
    /// not counted here; see `cachedPromptTokens`.
    var promptTokens: Int = 0
    /// Prompt tokens served from a reused KV-cache prefix.
    var cachedPromptTokens: Int = 0
    /// Wall time of the prefill, in seconds.
    var promptSeconds: Double = 0
    /// Wall time of the decoding, in seconds; zero when the engine did not say.
    var generationSeconds: Double = 0
    /// What the drafter did, or nil when the answer was written without one.
    var draft: DraftStatistics?

    var writingSeconds: Double {
        if generationSeconds > 0 { return generationSeconds }
        guard tokensPerSecond.isFinite, tokensPerSecond > 0 else { return 0 }
        return Double(generatedTokens) / tokensPerSecond
    }

    /// Prefill speed of this turn, or nil when the prefill was too short to
    /// say anything about the device.
    var prefillTokensPerSecond: Double? {
        guard promptTokens >= 64, promptSeconds > 0.05 else { return nil }
        return Double(promptTokens) / promptSeconds
    }
}

/// How well a drafter guessed during one answer.
nonisolated struct DraftStatistics: Equatable, Sendable {
    /// Passes of the chat model that checked drafts.
    let passes: Int
    /// Tokens those passes produced, the corrected one included.
    let tokens: Int
    let draftedTokens: Int
    let acceptedTokens: Int

    /// Tokens per pass; an answer without a drafter always has 1.
    var tokensPerPass: Double {
        passes > 0 ? Double(tokens) / Double(passes) : 0
    }
}

/// Whether the drafter from the settings is working.
nonisolated enum DraftRuntimeState: Equatable, Sendable {
    /// None is selected, or the model has no drafters.
    case off
    case active(String)
    /// Selected, but answers are written without it. Carries the reason.
    case unavailable(String)
}

/// Events a generation stream can produce, independent of MLX types.
nonisolated enum InferenceEvent: Sendable, Equatable {
    case reasoning(String)
    case text(String)
    case info(InferenceInfo)
    case tool(ToolActivity)
    /// The text so far said the work was done, and it was not: the answer is
    /// written again.
    case restartText
}

nonisolated enum InferenceError: LocalizedError, Sendable {
    case notLoaded
    case alreadyLoaded
    case insufficientMemory
    /// The model kept writing tool calls nobody can parse.
    case unreadableToolCalls

    var errorDescription: String? {
        switch self {
        case .notLoaded:
            String(localized: "Модель ещё не загружена.")
        case .alreadyLoaded:
            String(localized: "Уже загружена другая модель. Выгрузите её перед загрузкой новой.")
        case .unreadableToolCalls:
            String(
                localized:
                    "Модель не смогла правильно вызвать инструменты. Повторите запрос или выберите модель побольше."
            )
        case .insufficientMemory:
            String(
                localized:
                    "Недостаточно свободной памяти для запуска модели. Выберите модель меньше или уменьшите окно контекста."
            )
        }
    }
}
