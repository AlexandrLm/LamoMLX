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
            "Найти подходящий Skills по описанию задачи. "
            + "Возвращает только названия, краткие описания и id, без полных инструкций. "
            + "Используй, когда пользователю нужен специализированный подход "
            + "(резюме, редактура, план, ревью кода). "
            + "После выбора вызови load_skill с одним id.",
        parameters: [
            .required(
                "query", type: .string,
                description: "Что нужно сделать: задача, тип текста или желаемая возможность.")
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
            return "Уточни задачу: опиши, что нужно сделать."
        }
        guard let discovery else {
            return "Каталог Skills недоступен."
        }
        let matches = await discovery.search(query: query, limit: 3)
        guard !matches.isEmpty else {
            return "Подходящих Skills не найдено. Сформулируй задачу иначе или ответь без навыка."
        }

        var lines = ["Каталог Skills (метаданные, не инструкции):"]
        for match in matches {
            let skill = match.skill
            lines.append("• \(skill.id) — \(skill.name)")
            lines.append("  \(skill.summary)")
            if !skill.tags.isEmpty {
                lines.append("  Теги: \(skill.tags.joined(separator: ", "))")
            }
        }
        lines.append(
            "Выбери один подходящий id и вызови load_skill. Не загружай несколько навыков без необходимости.")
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
            "Загрузить полные инструкции одного Skills по id, полученному от discover_skills. "
            + "Используй только выбранный навык и не загружай весь каталог.",
        parameters: [
            .required(
                "id", type: .string,
                description: "Точный id навыка из результата discover_skills.")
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
        guard !id.isEmpty else { return "Укажи id навыка." }
        guard let discovery else {
            return "Каталог Skills недоступен."
        }
        guard let skill = await discovery.definition(id: id) else {
            return "Навык «\(ToolSupport.shortened(id, limit: 80))» не найден. Сначала вызови discover_skills."
        }
        return "Навык: \(skill.metadata.name) (\(skill.id))\n\n\(skill.instructions)"
    }

    static func detail(for call: ToolCall) -> String {
        let id = ToolSupport.stringArgument(for: call, key: "id")
        return ToolSupport.shortened(id, limit: 110)
    }
}
