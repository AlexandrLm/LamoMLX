import Foundation

/// Metadata is safe to show during discovery. Full `instructions` stay out of
/// the prompt until the model explicitly loads one chosen skill.
nonisolated struct SkillMetadata: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let summary: String
    let tags: [String]

    var searchText: String {
        ([name, summary] + tags).joined(separator: " ")
    }
}

nonisolated struct SkillDefinition: Equatable, Identifiable, Sendable {
    let metadata: SkillMetadata
    let instructions: String

    var id: String { metadata.id }
}

/// One ranked result. The score is internal; only metadata is shown.
nonisolated struct SkillMatch: Equatable, Sendable {
    let skill: SkillMetadata
    let score: Double
}
