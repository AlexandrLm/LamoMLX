import Foundation

/// Models that help the chat model instead of answering: search embeddings,
/// a passage reranker and a document OCR model. They are optional, download
/// only on request and live in the same Hugging Face cache as the chat
/// checkpoints, so the library manages them in the same place.
nonisolated enum CompanionModel: String, CaseIterable, Identifiable, Sendable {
    case embedding
    case reranker
    case documentOCR

    var id: String { rawValue }

    var repositoryID: String {
        switch self {
        case .embedding: TextEmbeddingModel.repositoryID
        case .reranker: RerankerService.repositoryID
        case .documentOCR: DocumentOCREngine.repositoryID
        }
    }

    /// Every build the app has ever downloaded, the newest first.
    var repositoryIDs: [String] {
        switch self {
        case .embedding: TextEmbeddingModel.builds.map(\.repositoryID)
        case .reranker: [RerankerService.repositoryID]
        case .documentOCR: DocumentOCREngine.builds.map(\.repositoryID)
        }
    }

    var approximateBytes: Int {
        switch self {
        case .embedding: Int(TextEmbeddingModel.approximateBytes)
        case .reranker: Int(RerankerService.approximateBytes)
        case .documentOCR: Int(DocumentOCREngine.approximateBytes)
        }
    }

    var title: String {
        switch self {
        case .embedding: "EmbeddingGemma 2"
        case .reranker: "Qwen3-Reranker 0.6B"
        case .documentOCR: "OvisOCR3"
        }
    }

    /// One line under the title: what it improves.
    var purpose: String {
        switch self {
        case .embedding:
            String(localized: "Поиск по смыслу в блокнотах")
        case .reranker:
            String(localized: "Точнее выбирает фрагменты")
        case .documentOCR:
            String(localized: "Распознаёт сканы, таблицы и формулы")
        }
    }

    /// The longer explanation behind the info button.
    var explanation: String {
        switch self {
        case .embedding:
            String(
                localized:
                    "Находит фрагменты, близкие к вопросу по смыслу, даже если слова не совпадают. Без неё блокнот ищет по словам и системным эмбеддингам Apple. После скачивания источники переиндексируются в фоне."
            )
        case .reranker:
            String(
                localized:
                    "Перечитывает найденные фрагменты вместе с вопросом и ставит лучшие первыми. Ответ на сложный вопрос точнее, но первый токен появляется на 1–2 секунды позже."
            )
        case .documentOCR:
            String(
                localized:
                    "Модель-распознаватель для сложных страниц: таблицы, формулы, многоколоночная вёрстка. Включается для источника из его меню: «Распознать точнее». Без неё сканы распознаёт системный OCR."
            )
        }
    }

    var icon: String {
        switch self {
        case .embedding: "point.3.connected.trianglepath.dotted"
        case .reranker: "list.number"
        case .documentOCR: "doc.viewfinder"
        }
    }

    /// Where the model is used, for the storage screen.
    var usedBy: String {
        String(localized: "Блокноты")
    }

    var hfURL: URL {
        URL(string: "https://huggingface.co/\(repositoryID)") ?? URL(string: "https://huggingface.co")!
    }

    /// True when every file the model needs is in the cache.
    var isDownloaded: Bool {
        switch self {
        case .embedding: TextEmbeddingService.isDownloaded()
        case .reranker: RerankerService.isDownloaded()
        case .documentOCR: DocumentOCREngine.isDownloaded()
        }
    }

    /// Runs the download through the owning service, which pins revisions
    /// and file patterns.
    @MainActor
    func download(progress: @Sendable @escaping (Double) -> Void) async throws {
        switch self {
        case .embedding:
            _ = try await TextEmbeddingService.shared.download(progress: progress)
        case .reranker:
            try await RerankerService.shared.download(progress: progress)
        case .documentOCR:
            try await DocumentOCREngine.shared.download(progress: progress)
        }
    }

    /// Frees the weights before their files are removed: a loaded model maps
    /// them from disk.
    @MainActor
    func unload() async {
        switch self {
        case .embedding: await TextEmbeddingService.shared.unload()
        case .reranker: await RerankerService.shared.unload()
        case .documentOCR: await DocumentOCREngine.shared.unload()
        }
    }
}
