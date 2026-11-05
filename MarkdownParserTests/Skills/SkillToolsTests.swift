import Foundation
import MLXLMCommon
import Testing

@testable import LamoMLX

struct SkillToolsTests {
    @Test func discoveryReturnsMetadataButNotInstructions() async throws {
        let discovery = try await makeDiscovery()
        let call = ToolCall(
            function: .init(
                name: AgentToolName.discoverSkills.rawValue,
                arguments: ["query": "сократи длинный текст"]))

        let result = try await AgentTools.execute(
            call,
            configuration: .defaults,
            context: AgentToolContext(skillDiscovery: discovery))

        #expect(result.text.contains("summarize"))
        #expect(result.text.contains("Summary"))
        #expect(result.text.contains("load_skill"))
        #expect(!result.text.contains("Use this skill"))
    }

    @Test func loadingReturnsOnlyTheChosenInstructions() async throws {
        let discovery = try await makeDiscovery()
        let call = ToolCall(
            function: .init(
                name: AgentToolName.loadSkill.rawValue,
                arguments: ["id": "summarize"]))

        let result = try await AgentTools.execute(
            call,
            configuration: .defaults,
            context: AgentToolContext(skillDiscovery: discovery))

        #expect(result.text.contains("Summary"))
        #expect(result.text.contains("Use this skill"))
        #expect(!result.text.contains("Code review"))
    }

    @Test func unknownSkillIsRejectedWithTheNextStep() async throws {
        let discovery = try await makeDiscovery()
        let call = ToolCall(
            function: .init(
                name: AgentToolName.loadSkill.rawValue,
                arguments: ["id": "missing"]))

        let result = try await AgentTools.execute(
            call,
            configuration: .defaults,
            context: AgentToolContext(skillDiscovery: discovery))

        #expect(result.text.contains("not found"))
        #expect(result.text.contains("discover_skills"))
    }

    @Test func missingCatalogAnswersWithoutCrashing() async throws {
        let call = ToolCall(
            function: .init(
                name: AgentToolName.discoverSkills.rawValue,
                arguments: ["query": "резюме"]))

        let result = try await AgentTools.execute(
            call,
            configuration: .defaults,
            context: AgentToolContext())

        #expect(result.text.contains("unavailable"))
    }

    private func makeDiscovery() async throws -> SkillDiscovery {
        SkillDiscovery(
            embedding: SkillEmbeddingClient(
                isDownloaded: { _ in false },
                load: { _ in },
                embed: { _, _, _ in [] }))
    }
}
