import Foundation

nonisolated enum MemoryError: LocalizedError, Equatable {
    case unavailable(String)
    case modelUnavailable
    case modelNotDownloaded
    case invalidEmbedding(String)
    case malformedExtraction
    case cancelled

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason):
            "Память недоступна: \(reason)"
        case .modelUnavailable:
            "Модель эмбеддингов не загружена."
        case .modelNotDownloaded:
            "Модель эмбеддингов не скачана."
        case .invalidEmbedding(let reason):
            "Некорректный вектор: \(reason)"
        case .malformedExtraction:
            "Не удалось разобрать извлечённые воспоминания."
        case .cancelled:
            "Операция отменена."
        }
    }
}

/// Counters shown in settings and the sidebar. Kept as a value so the UI can
/// refresh atomically without holding a database snapshot.
nonisolated struct MemoryStats: Equatable, Sendable {
    var total: Int = 0
    var active: Int = 0
    var semantic: Int = 0
    var episodic: Int = 0
    var needsReview: Int = 0
    var pinned: Int = 0
    var databaseBytes: Int64 = 0
    var pendingJobs: Int = 0
}
