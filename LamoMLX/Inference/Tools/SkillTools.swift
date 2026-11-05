import Foundation
import MLXLMCommon

/// First phase of skill discovery: return only catalog metadata. Full
/// instructions are intentionally absent so they never enter the prompt until
/// `load_skill` selects one.
nonisolated enum DiscoverSkillsTool {
    struct Input: Codable, Sendable {
        let query: String
    }

    static let definition = Tool<Input, String>(
        name: AgentToolName.discoverSkills.rawValue,
        description:
            "Find a suitable Skill from the task description. Returns ids, names and "
            + "short summaries, not full instructions. Use for specialized workflows; "
            + "then call load_skill with one id.",
        parameters: [
            .required(
                "query", type: .string,
                description: "Task, text type or capability needed.")
        ],
        handler: { input in
            await text(for: input, discovery: nil)
        }
    )

    static func execute(
        _ call: ToolCall,
        discovery: SkillDiscovery?
    ) async throws -> String {
        let tool = Tool<Input, String>(schema: definition.schema) { input in
            await text(for: input, discovery: discovery)
        }
        return try await call.execute(with: tool)
    }

    static func text(
        for input: Input,
        discovery: SkillDiscovery?
    ) async -> String {
        let query = input.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            return "Clarify the task: describe what needs to be done."
        }
        guard let discovery else {
            return "Skill catalog is unavailable."
        }
        let matches = await discovery.search(query: query, limit: 3)
        guard !matches.isEmpty else {
            return "No suitable Skills found. Rephrase the task or answer without a skill."
        }

        var lines = ["Skill catalog (metadata, not instructions):"]
        for match in matches {
            let skill = match.skill
            lines.append("• \(skill.id) — \(skill.name)")
            lines.append("  \(skill.summary)")
        }
        lines.append(
            "Choose one matching id and call load_skill. Do not load several skills unless necessary.")
        return lines.joined(separator: "\n")
    }

    static func detail(for call: ToolCall) -> String {
        let query = ToolSupport.stringArgument(for: call, key: "query")
        return ToolSupport.shortened(query, limit: 110)
    }
}

/// Second phase: load exactly one selected skill. The instructions are local
/// app content, not a network response.
nonisolated enum LoadSkillTool {
    struct Input: Codable, Sendable {
        let id: String
    }

    static let definition = Tool<Input, String>(
        name: AgentToolName.loadSkill.rawValue,
        description:
            "Load the full instructions of one Skill by id from discover_skills. "
            + "Load only the selected skill.",
        parameters: [
            .required(
                "id", type: .string,
                description: "Exact Skill id returned by discover_skills.")
        ],
        handler: { input in
            await text(for: input, discovery: nil)
        }
    )

    static func execute(
        _ call: ToolCall,
        discovery: SkillDiscovery?
    ) async throws -> String {
        let tool = Tool<Input, String>(schema: definition.schema) { input in
            await text(for: input, discovery: discovery)
        }
        return try await call.execute(with: tool)
    }

    static func text(
        for input: Input,
        discovery: SkillDiscovery?
    ) async -> String {
        let id = input.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return "Specify a skill id." }
        guard let discovery else {
            return "Skill catalog is unavailable."
        }
        guard let skill = await discovery.definition(id: id) else {
            return "Skill \"\(ToolSupport.shortened(id, limit: 80))\" not found. Call discover_skills first."
        }
        return "Skill: \(skill.metadata.name) (\(skill.id))\n\n\(skill.instructions)"
    }

    static func detail(for call: ToolCall) -> String {
        let id = ToolSupport.stringArgument(for: call, key: "id")
        return ToolSupport.shortened(id, limit: 110)
    }
}
