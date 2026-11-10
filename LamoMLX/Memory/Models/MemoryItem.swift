import Foundation

/// One remembered fact or event. `MemoryItem` is both the domain value used by
/// retrieval/extraction and the row shape stored in `memories`.
nonisolated struct MemoryItem: Identifiable, Equatable, Sendable {
    var id: UUID
    var kind: MemoryKind
    var text: String
    var normalizedText: String
    var subject: String?
    var predicate: String?
    var object: String?
    var tags: [String]
    var projectID: String?
    var conversationID: UUID?
    var importance: Double
    var confidence: Double
    var status: MemoryStatus
    var userPinned: Bool
    var needsReview: Bool
    var createdAt: Date
    var updatedAt: Date
    var lastAccessedAt: Date?
    var expiresAt: Date?
    var supersededBy: UUID?
    var extractionVersion: Int

    init(
        id: UUID = UUID(),
        kind: MemoryKind,
        text: String,
        normalizedText: String? = nil,
        subject: String? = nil,
        predicate: String? = nil,
        object: String? = nil,
        tags: [String] = [],
        projectID: String? = nil,
        conversationID: UUID? = nil,
        importance: Double = 0.5,
        confidence: Double = 0.6,
        status: MemoryStatus = .active,
        userPinned: Bool = false,
        needsReview: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastAccessedAt: Date? = nil,
        expiresAt: Date? = nil,
        supersededBy: UUID? = nil,
        extractionVersion: Int = MemoryExtraction.version
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.normalizedText = normalizedText ?? MemoryTextNormalizer.normalize(text)
        self.subject = subject
        self.predicate = predicate
        self.object = object
        self.tags = tags
        self.projectID = projectID
        self.conversationID = conversationID
        self.importance = importance
        self.confidence = confidence
        self.status = status
        self.userPinned = userPinned
        self.needsReview = needsReview
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastAccessedAt = lastAccessedAt
        self.expiresAt = expiresAt
        self.supersededBy = supersededBy
        self.extractionVersion = extractionVersion
    }

    /// Structured key used to detect a changed value for the same attribute.
    var structuredKey: String? {
        guard let subject, let predicate else { return nil }
        return "\(subject.lowercased())|\(predicate.lowercased())"
    }
}

/// Short provenance for one remembered item. A merged memory keeps several
/// sources; deleting a chat removes only that chat's sources.
nonisolated struct MemorySource: Identifiable, Equatable, Sendable {
    var id: UUID
    var memoryID: UUID
    var conversationID: UUID?
    var messageID: UUID?
    var quote: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        memoryID: UUID,
        conversationID: UUID? = nil,
        messageID: UUID? = nil,
        quote: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.memoryID = memoryID
        self.conversationID = conversationID
        self.messageID = messageID
        self.quote = quote
        self.createdAt = createdAt
    }
}

/// Lowercased, punctuation-free representation used for exact deduplication
/// and the keyword channel. It intentionally does not stem Russian words:
/// FTS5 prefix matching handles most of that at query time.
nonisolated enum MemoryTextNormalizer {
    static func normalize(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let scalars = folded.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar)
                || CharacterSet.whitespacesAndNewlines.contains(scalar)
            {
                return Character(scalar)
            }
            return " "
        }
        return String(scalars)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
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
