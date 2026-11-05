import Foundation
import MLXLMCommon

/// The tools exposed to the local model. Implementation lives in the
/// per-tool client files so this registry stays easy to scan.
nonisolated enum AgentTools {
    struct ToolExecutionResult: Sendable {
        enum ContentTrust: Sendable, Equatable {
            case trusted
            case externalData
        }

        let text: String
        let sources: [ToolSource]
        /// Extra context for the finished activity row, such as the search
        /// provider that actually answered.
        let detailSuffix: String?
        let trust: ContentTrust

        init(
            text: String,
            sources: [ToolSource],
            detailSuffix: String?,
            trust: ContentTrust = .trusted
        ) {
            self.text = text
            self.sources = sources
            self.detailSuffix = detailSuffix
            self.trust = trust
        }

        /// What the model sees. External text gets a fresh boundary token so
        /// a hostile page cannot close the data block itself.
        var promptText: String {
            trust == .externalData
                ? ToolDataBoundary.wrap(text)
                : text
        }
    }

    static var schemas: [ToolSpec] {
        [
            WebSearchTool.definition.schema,
            LinkReaderTool.definition.schema,
            WeatherTool.definition.schema,
            ConversationHistoryTool.definition.schema,
            MemoryWriteTool.definition.schema,
            DiscoverSkillsTool.definition.schema,
            LoadSkillTool.definition.schema,
        ]
    }

    static func execute(
        _ call: ToolCall,
        configuration: SearchConfiguration,
        context: AgentToolContext? = nil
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
                detailSuffix: outcome.provider,
                trust: .externalData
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
                detailSuffix: nil,
                trust: .externalData
            )
        case AgentToolName.weather.rawValue:
            let report = try await WeatherTool.execute(call)
            // An explicit city is already visible in the running row; only the
            // resolved position is worth appending when the user named no place.
            let requested = ToolSupport.stringArgument(for: call, key: "location")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return ToolExecutionResult(
                text: report.text,
                sources: [],
                detailSuffix: requested.isEmpty ? report.place : nil,
                trust: .externalData
            )
        case AgentToolName.queryOwnHistory.rawValue:
            let outcome = try await ConversationHistoryTool.execute(
                call, search: context?.historySearch)
            return ToolExecutionResult(
                text: outcome.text,
                sources: [],
                detailSuffix: outcome.hitCount > 0 ? "\(outcome.hitCount) фрагм." : nil,
                trust: .externalData
            )
        case AgentToolName.memoryWrite.rawValue:
            let text = try await MemoryWriteTool.execute(
                call, provider: context?.memoryWrite)
            return ToolExecutionResult(text: text, sources: [], detailSuffix: nil)
        case AgentToolName.discoverSkills.rawValue:
            let text = try await DiscoverSkillsTool.execute(
                call, discovery: context?.skillDiscovery)
            return ToolExecutionResult(text: text, sources: [], detailSuffix: nil)
        case AgentToolName.loadSkill.rawValue:
            let text = try await LoadSkillTool.execute(
                call, discovery: context?.skillDiscovery)
            return ToolExecutionResult(text: text, sources: [], detailSuffix: nil)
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
        case AgentToolName.queryOwnHistory.rawValue:
            return ToolSupport.detailForHistoryQuery(call)
        case AgentToolName.memoryWrite.rawValue:
            return MemoryWriteTool.detail(for: call)
        case AgentToolName.discoverSkills.rawValue:
            return DiscoverSkillsTool.detail(for: call)
        case AgentToolName.loadSkill.rawValue:
            return LoadSkillTool.detail(for: call)
        default:
            return ToolSupport.shortened(call.function.name, limit: 110)
        }
    }

    /// Argument values worth showing in a debug trace. Only keys declared by
    /// the tool schema survive, so a malformed call cannot smuggle arbitrary
    /// text into the log.
    static func traceArguments(for call: ToolCall) -> [String: String] {
        let keys: [String]
        switch call.function.name {
        case AgentToolName.webSearch.rawValue:
            keys = ["query", "freshness", "safeSearch"]
        case AgentToolName.openLink.rawValue:
            keys = ["url"]
        case AgentToolName.weather.rawValue:
            keys = ["location"]
        case AgentToolName.queryOwnHistory.rawValue:
            keys = ["query"]
        case AgentToolName.memoryWrite.rawValue:
            // The fact and the forget query are user data; only the action is
            // safe to keep in a debug log.
            keys = ["action"]
        case AgentToolName.discoverSkills.rawValue:
            keys = ["query"]
        case AgentToolName.loadSkill.rawValue:
            keys = ["id"]
        default:
            keys = []
        }

        var values: [String: String] = [:]
        for key in keys {
            let value = ToolSupport.stringArgument(for: call, key: key)
            if !value.isEmpty { values[key] = value }
        }
        return values
    }

    /// Stable identity for a tool call. Two calls that differ only by URL
    /// tracking parameters, query case or whitespace are the same call for the
    /// loop guard.
    static func signature(for call: ToolCall) -> String {
        switch call.function.name {
        case AgentToolName.webSearch.rawValue:
            return signature(
                forWebSearch:
                    ToolSupport.stringArgument(for: call, key: "query"),
                freshness:
                    ToolSupport.stringArgument(for: call, key: "freshness"),
                safeSearch:
                    ToolSupport.stringArgument(for: call, key: "safeSearch")
            )
        case AgentToolName.openLink.rawValue:
            return signature(
                forOpenLink: ToolSupport.stringArgument(for: call, key: "url"))
        case AgentToolName.weather.rawValue:
            let location = normalizedText(
                ToolSupport.stringArgument(for: call, key: "location"))
            return "\(call.function.name)|\(location)"
        case AgentToolName.queryOwnHistory.rawValue:
            return "\(call.function.name)|"
                + normalizedText(ToolSupport.stringArgument(for: call, key: "query"))
        case AgentToolName.memoryWrite.rawValue:
            let action = normalizedText(
                ToolSupport.stringArgument(for: call, key: "action"))
            let value = normalizedText(
                ToolSupport.stringArgument(
                    for: call, key: action == "forget" ? "query" : "text"))
            return "\(call.function.name)|\(action)|\(value)"
        case AgentToolName.discoverSkills.rawValue:
            return "\(call.function.name)|"
                + normalizedText(ToolSupport.stringArgument(for: call, key: "query"))
        case AgentToolName.loadSkill.rawValue:
            return "\(call.function.name)|"
                + normalizedText(ToolSupport.stringArgument(for: call, key: "id"))
        default:
            let arguments = call.function.arguments
                .map { "\($0.key)=\($0.value)" }
                .sorted()
                .joined(separator: "&")
            return "\(call.function.name)|\(arguments)"
        }
    }

    static func signature(
        forWebSearch query: String,
        freshness: String?,
        safeSearch: String?
    ) -> String {
        let normalizedQuery = normalizedText(query)
        let normalizedFreshness = normalizedText(freshness ?? "")
        let normalizedSafeSearch = normalizedText(safeSearch ?? "")
        return
            "\(AgentToolName.webSearch.rawValue)|\(normalizedQuery)|"
            + "\(normalizedFreshness)|\(normalizedSafeSearch)"
    }

    static func signature(forOpenLink rawURL: String) -> String {
        "\(AgentToolName.openLink.rawValue)|\(canonicalLinkKey(rawURL))"
    }

    private static func canonicalLinkKey(_ rawURL: String) -> String {
        var value = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "" }
        if !value.contains("://") {
            value = "https://\(value)"
        }
        if let url = URL(string: value) {
            return ToolSupport.canonicalKey(for: url)
        }
        return value.lowercased()
    }

    private static func normalizedText(_ text: String) -> String {
        text
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .lowercased()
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
