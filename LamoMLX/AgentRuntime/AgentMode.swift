import Foundation

/// The chat has exactly two runtimes. The mode is sticky per conversation:
/// one answer never flips it back on its own.
nonisolated enum AgentMode: String, Codable, CaseIterable, Sendable {
    case chat
    case code
}
