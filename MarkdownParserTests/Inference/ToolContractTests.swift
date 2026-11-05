import Foundation
import MLXLMCommon
import Testing

@testable import LamoMLX

struct ToolContractTests {
    @Test func everySchemaHasDescriptionAndExpectedRequiredArguments() {
        let expected: [String: [String]] = [
            AgentToolName.webSearch.rawValue: ["query"],
            AgentToolName.openLink.rawValue: ["url"],
            AgentToolName.weather.rawValue: [],
            AgentToolName.searchMemory.rawValue: ["query"],
        ]
        var names = Set<String>()

        for spec in AgentTools.schemas {
            guard let function = spec["function"] as? [String: any Sendable],
                let name = function["name"] as? String,
                let description = function["description"] as? String,
                let parameters = function["parameters"] as? [String: any Sendable]
            else {
                Issue.record("Malformed tool schema")
                continue
            }
            names.insert(name)
            #expect(!description.isEmpty)
            #expect((parameters["required"] as? [String] ?? []) == expected[name])
        }

        #expect(names == Set(expected.keys))
    }

    @Test func disabledToolsDisappearFromThePrompt() {
        #expect(PromptComposition.toolSchemas(enabled: false).isEmpty)
        #expect(
            PromptComposition.toolSchemas(enabled: true).count
                == AgentTools.schemas.count)
    }
}
