import Foundation

/// Built-in skills shipped with the app. Discovery exposes only `metadata`;
/// `instructions` are returned by the separate load tool.
nonisolated enum SkillCatalog {
    static let builtIn: [SkillDefinition] = [
        SkillDefinition(
            metadata: SkillMetadata(
                id: "summarize",
                name: "Summary",
                summary:
                    "Condenses an article, document or conversation into key points, facts, decisions and open questions.",
                tags: [
                    "summary", "summarize", "resume", "brief", "analysis", "text",
                    "резюме", "конспект", "анализ", "текст",
                ]),
            instructions: """
                Use this skill when the user needs a long text shortened or its main points extracted.
                1. Identify the purpose and main thesis of the text.
                2. Extract 3–7 key facts, decisions and conclusions, preserving numbers, names and dates.
                3. Separate facts from assumptions and opinions; do not add information that is not present.
                4. If the text contains contradictions or gaps, list them at the end.
                5. Be concise, without repetition or filler. Put the main point first, then the details.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "rewrite",
                name: "Text editing",
                summary:
                    "Improves clarity and structure while preserving meaning, facts and the author's tone.",
                tags: [
                    "rewrite", "editing", "style", "clarity", "text",
                    "редактура", "стиль", "ясность", "текст",
                ]),
            instructions: """
                Use this skill when the user asks to rewrite, shorten or improve a text.
                1. Preserve the original meaning, facts and degree of certainty; do not add new claims.
                2. Remove bureaucratic phrasing, repetition and unnecessary introductory clauses.
                3. Make the structure explicit: short paragraphs, and a list when helpful.
                4. Keep the original language, audience and tone unless the user asks otherwise.
                5. Return the finished text. If you changed the wording substantially, briefly list the main edits.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "plan",
                name: "Execution plan",
                summary:
                    "Breaks a task into verifiable steps with dependencies, risks and completion criteria.",
                tags: [
                    "plan", "steps", "project", "decomposition", "task",
                    "план", "шаги", "проект", "декомпозиция", "задача",
                ]),
            instructions: """
                Use this skill when the user needs work planned rather than executed immediately.
                1. State the goal and a result that can be verified.
                2. Break the work into sequential steps; note dependencies between them.
                3. For each step, name the expected artifact or check.
                4. List risks, unknowns and decisions the user must make separately.
                5. If critical information is missing, ask one short clarifying question.
                Do not present the plan as completed work.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "code-review",
                name: "Code review",
                summary:
                    "Finds defects, edge cases, security risks and test gaps without rewriting code unnecessarily.",
                tags: [
                    "code", "review", "swift", "tests", "bugs",
                    "код", "ревью", "тесты", "баги",
                ]),
            instructions: """
                Use this skill when the user asks to review code or a change.
                1. Start with concrete defects and risks: reproduction conditions, consequences, affected places.
                2. Check edge cases, error handling, concurrency, resource leaks and data privacy.
                3. Separate bugs from style suggestions; do not present taste as a bug.
                4. Check whether changed branches are covered by tests; suggest the minimal missing checks.
                5. If everything is correct, say so directly and list what was checked.
                """
        ),
    ]

    static func definition(id: String) -> SkillDefinition? {
        let cleaned = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return builtIn.first {
            $0.metadata.id.caseInsensitiveCompare(cleaned) == .orderedSame
                || $0.metadata.name.caseInsensitiveCompare(cleaned) == .orderedSame
        }
    }
}
