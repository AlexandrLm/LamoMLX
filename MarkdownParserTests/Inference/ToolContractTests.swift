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
            AgentToolName.queryOwnHistory.rawValue: ["query"],
            AgentToolName.memoryWrite.rawValue: ["action"],
            AgentToolName.discoverSkills.rawValue: ["query"],
            AgentToolName.loadSkill.rawValue: ["id"],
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

    @Test func localResultsDeclareTrustAndHistoryIsWrapped() async throws {
        let historyCall = makeCall(
            AgentToolName.queryOwnHistory.rawValue, ["query": "MLX"])
        let history = try await AgentTools.execute(
            historyCall,
            configuration: .defaults,
            context: AgentToolContext(historySearch: { _ in
                [
                    ConversationHistorySnippet(
                        conversationID: UUID(),
                        title: "MLX",
                        date: Date(timeIntervalSince1970: 1_760_000_000),
                        text: "Пользователь: локальный inference.")
                ]
            }))
        #expect(history.trust == .externalData)
        #expect(history.promptText.contains("ВНЕШНИЕ ДАННЫЕ"))

        let memoryCall = makeCall(
            AgentToolName.memoryWrite.rawValue,
            ["action": "remember", "text": "Люблю чай"])
        let memory = try await AgentTools.execute(
            memoryCall,
            configuration: .defaults,
            context: AgentToolContext(memoryWrite: { _ in .rejected("нет") }))
        #expect(memory.trust == .trusted)
        #expect(memory.promptText == memory.text)

        let discovery = SkillDiscovery(
            embedding: SkillEmbeddingClient(
                isDownloaded: { _ in false },
                load: { _ in },
                embed: { _, _, _ in [] }))
        let skillCall = makeCall(
            AgentToolName.discoverSkills.rawValue, ["query": "резюме"])
        let skill = try await AgentTools.execute(
            skillCall,
            configuration: .defaults,
            context: AgentToolContext(skillDiscovery: discovery))
        #expect(skill.trust == .trusted)
    }

    @Test func unavailableLocalToolsReturnMessagesInsteadOfThrowing() async throws {
        let calls = [
            makeCall(AgentToolName.queryOwnHistory.rawValue, ["query": "MLX"]),
            makeCall(
                AgentToolName.memoryWrite.rawValue,
                ["action": "remember", "text": "Люблю чай"]),
            makeCall(AgentToolName.discoverSkills.rawValue, ["query": "резюме"]),
            makeCall(AgentToolName.loadSkill.rawValue, ["id": "summarize"]),
        ]

        for call in calls {
            let result = try await AgentTools.execute(
                call, configuration: .defaults)
            #expect(!result.text.isEmpty)
        }
    }

    private func makeCall(
        _ name: String,
        _ arguments: [String: any Sendable] = [:]
    ) -> ToolCall {
        ToolCall(function: .init(name: name, arguments: arguments))
    }
}
