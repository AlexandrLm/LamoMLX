import Foundation

/// Names shared by the tool schemas, the dispatcher and the UI.
nonisolated enum AgentToolName: String, Sendable {
    case webSearch = "web_search"
    case openLink = "open_link"
    case weather = "get_weather"
    case queryOwnHistory = "query_own_history"
    case memoryWrite = "memory_write"
    case discoverSkills = "discover_skills"
    case loadSkill = "load_skill"
}
