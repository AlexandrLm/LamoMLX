import Foundation
import MLXLMCommon

/// The tools exposed to the local model. Implementation lives in the
/// per-tool client files so this registry stays easy to scan.
nonisolated enum AgentTools {
    struct ToolExecutionResult: Sendable {
        let text: String
        let sources: [ToolSource]
        /// Extra context for the finished activity row, such as the search
        /// provider that actually answered.
        let detailSuffix: String?
    }

    static var schemas: [ToolSpec] {
        [
            WebSearchTool.definition.schema,
            LinkReaderTool.definition.schema,
            WeatherTool.definition.schema,
        ]
    }

    static func execute(
        _ call: ToolCall,
        configuration: SearchConfiguration
    ) async throws -> ToolExecutionResult {
        switch call.function.name {
        case AgentToolName.webSearch.rawValue:
            let outcome = try await WebSearchTool.perform(
                call, configuration: configuration)
            return ToolExecutionResult(
                text: outcome.text,
                sources: outcome.hits.map {
                    ToolSource(title: $0.title, url: $0.url)
                },
                detailSuffix: outcome.provider
            )
        case AgentToolName.openLink.rawValue:
            let page = try await LinkReaderTool.execute(call)
            return ToolExecutionResult(
                text: page.formatted(),
                sources: [
                    ToolSource(
                        title: page.title.isEmpty ? page.url : page.title,
                        url: page.url
                    )
                ],
                detailSuffix: nil
            )
        case AgentToolName.weather.rawValue:
            return ToolExecutionResult(
                text: try await WeatherTool.execute(call),
                sources: [],
                detailSuffix: nil
            )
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

    static func linkPage(
        for url: URL,
        timeout: TimeInterval
    ) async throws -> LinkReaderTool.LinkPage {
        try await LinkReaderTool.fetchPage(url: url, timeout: timeout)
    }

}
