import Foundation

/// Metadata is safe to show during discovery. Full `instructions` stay out of
/// the prompt until the model explicitly loads one chosen skill.
nonisolated struct SkillMetadata: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let summary: String
    let tags: [String]

    /// Text embedded for semantic search and scanned by the keyword channel.
    /// The id is included because it often carries a stable English term even
    /// when the display name is localized.
    var searchText: String {
        ([id, name, summary] + tags).joined(separator: " ")
    }
}

nonisolated struct SkillDefinition: Equatable, Identifiable, Sendable {
    let metadata: SkillMetadata
    let instructions: String

    var id: String { metadata.id }
}

/// Which channel produced a match. `exact` means the query repeated the
/// skill's id or name; it always ranks above fuzzy candidates.
nonisolated enum SkillMatchSource: String, Equatable, Sendable {
    case exact
    case semantic
    case keyword
    case hybrid
}

/// One ranked result. The score is internal and only meaningful for ordering;
/// only metadata is shown to the model during discovery.
nonisolated struct SkillMatch: Equatable, Sendable {
    let skill: SkillMetadata
    let score: Double
    let source: SkillMatchSource
}
