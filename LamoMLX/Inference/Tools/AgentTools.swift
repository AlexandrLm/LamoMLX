import Foundation
import MLXLMCommon

/// The tools exposed to the local model. Implementation lives in the
/// per-tool client files so this registry stays easy to scan.
nonisolated enum AgentTools {
    static var schemas: [ToolSpec] {
        [
            WebSearchTool.definition.schema,
            LinkReaderTool.definition.schema,
            WeatherTool.definition.schema,
        ]
    }

    static func execute(_ call: ToolCall) async throws -> String {
        switch call.function.name {
        case AgentToolName.webSearch.rawValue:
            return try await WebSearchTool.execute(call)
        case AgentToolName.openLink.rawValue:
            return try await LinkReaderTool.execute(call)
        case AgentToolName.weather.rawValue:
            return try await WeatherTool.execute(call)
        default:
            throw ToolFailure.unknownTool(call.function.name)
        }
    }

    /// What the activity row shows while a tool is running.
    static func detail(for call: ToolCall) -> String {
        switch call.function.name {
        case AgentToolName.webSearch.rawValue:
            return WebSearchTool.detail(for: call)
        case AgentToolName.openLink.rawValue:
            return LinkReaderTool.detail(for: call)
        case AgentToolName.weather.rawValue:
            return WeatherTool.detail(for: call)
        default:
            return ToolSupport.shortened(call.function.name, limit: 110)
        }
    }

    /// The first web URL in a user message. A link is read automatically so a
    /// small model does not have to decide to call a tool just to see the page.
    static func firstURL(in text: String) -> URL? {
        LinkReaderTool.firstURL(in: text)
    }

    static func linkText(for url: URL) async throws -> String {
        try await LinkReaderTool.read(url: url)
    }
}
