import Foundation

/// The two long-term memory kinds kept in the MVP. Working memory stays the
/// current transcript; knowledge graphs and user profiles are derived views.
nonisolated enum MemoryKind: String, Codable, CaseIterable, Sendable {
    case semantic
    case episodic
}

nonisolated enum MemoryStatus: String, Codable, CaseIterable, Sendable {
    case active
    case superseded
    case archived

    var title: String {
        switch self {
        case .active: String(localized: "Активно")
        case .superseded: String(localized: "Заменено")
        case .archived: String(localized: "В архиве")
        }
    }
}

nonisolated enum MemoryEmbeddingProviderID: String, Codable, CaseIterable, Sendable {
    case embeddingGemma = "embedding_gemma"
    /// System contextual embeddings, used only when the Gemma checkpoint is
    /// absent. Stored in separate script-specific spaces.
    case naturalLanguage = "natural_language"
}

nonisolated enum MemoryEmbeddingKind: Sendable {
    case query
    case document
}

nonisolated enum MemorySpaceStatus: String, Codable, Sendable {
    case building
    case active
    case retired
    case failed
}

nonisolated enum MemoryJobKind: String, Codable, Sendable {
    case extraction
    case embeddingBuild = "embedding_build"
}

nonisolated enum MemoryJobStatus: String, Codable, Sendable {
    case pending
    case running
    case done
    case failed
}
