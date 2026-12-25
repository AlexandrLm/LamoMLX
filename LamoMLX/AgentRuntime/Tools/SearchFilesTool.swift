import Foundation
import MLXLMCommon

nonisolated enum SearchFilesTool {
    struct Input: Codable, Sendable {
        let query: String
        let prefix: String?
    }

    static let definition = Tool<Input, String>(
        name: AgentFileToolName.searchFiles.rawValue,
        description:
            "Find a substring in project files and return matching lines with "
            + "line numbers. Use it to locate code without reading whole files. "
            + "The search is case-insensitive.",
        parameters: [
            .required(
                "query", type: .string,
                description: "Exact substring to look for, such as a function name."),
            .optional(
                "prefix", type: .string,
                description: "Optional folder or file prefix, such as js or app.js."),
        ],
        handler: { _ in "" }
    )

    static func perform(
        _ call: ToolCall,
        context: AgentRunContext
    ) throws -> AgentToolOutcome {
        let arguments = AgentToolArguments(call: call)
        let query = try arguments.required("query")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw AgentRuntimeError.emptyQuery }

        let prefix = (arguments.optional("prefix") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hits = context.search(
            query, prefix: prefix.isEmpty ? nil : prefix)

        let shortQuery = ToolSupport.shortened(query, limit: 80)
        guard !hits.isEmpty else {
            let text =
                "No matches for \"\(shortQuery)\" in the project. "
                + "Try a shorter substring or call list_files."
            return output(
                text, query: shortQuery, context: context)
        }

        let header =
            "[SEARCH \"\(shortQuery)\" · \(hits.count) "
            + (hits.count == 1 ? "match]" : "matches]")
        let budget = context.remainingOutputCharacters
        guard budget > 200 else { return .stop(.outputLimitReached) }

        var text = header
        var shown = 0
        var truncated = false
        for hit in hits {
            let line = "\n" + ToolDataBoundary.neutralizeTemplateTokens(hit.displayLine)
            guard text.count + line.count + 80 <= budget else {
                truncated = true
                break
            }
            text += line
            shown += 1
        }

        if truncated {
            text +=
                "\n[TRUNCATED: \(shown) of \(hits.count) matches shown. "
                + "Narrow the query or add a prefix.]"
        }
        text += "\n[END SEARCH]"
        return output(text, query: shortQuery, context: context)
    }

    private static func output(
        _ text: String,
        query: String,
        context: AgentRunContext
    ) -> AgentToolOutcome {
        guard context.consumeOutput(text.count) else {
            return .stop(.outputLimitReached)
        }
        return AgentToolOutcome(
            text: text,
            detailSuffix: ToolSupport.shortened(query, limit: 110))
    }
}
