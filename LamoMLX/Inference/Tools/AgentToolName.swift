import Foundation

/// Names shared by the tool schemas, the dispatcher and the UI.
nonisolated enum AgentToolName: String, CaseIterable, Sendable {
    case webSearch = "web_search"
    case openLink = "open_link"
    case weather = "get_weather"
    case searchMemory = "search_memory"
}
