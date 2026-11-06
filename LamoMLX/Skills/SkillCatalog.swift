import Foundation

/// Built-in skills shipped with the app. Discovery exposes only `metadata`;
/// `instructions` are returned when a skill is explicitly loaded.
nonisolated enum SkillCatalog {
    static let builtIn: [SkillDefinition] = [
        SkillDefinition(
            metadata: SkillMetadata(
                id: "summarize",
                name: "Summary",
                summary:
                    "Condenses an article, document or conversation into key points, facts, decisions and open questions.",
                tags: [
                    "summary", "summarize", "summarise", "summarization",
                    "condense", "brief", "digest", "key points", "takeaways",
                    "tl;dr", "сократи", "сократить", "сокращение", "сжать",
                    "сжатие", "кратко", "резюме", "конспект",
                    "конспектировать", "тезисы", "выжимка", "пересказ",
                    "анализ", "текст",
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
                    "rewrite", "rephrase", "edit", "editing", "proofread",
                    "style", "clarity", "polish", "improve", "improvement",
                    "редактура", "редактировать", "переписать", "перепиши",
                    "переписал", "исправить", "улучшить", "стиль", "ясность",
                    "формулировка", "текст",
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
                    "plan", "planning", "roadmap", "steps", "step",
                    "breakdown", "decomposition", "milestones", "tasks",
                    "schedule", "план", "планирование", "спланировать", "шаги",
                    "этапы", "декомпозиция", "разбить", "разбивает", "задача",
                    "задачи", "проект", "дорожная карта", "сроки",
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
                    "code", "review", "reviewing", "audit", "swift", "tests",
                    "testing", "bugs", "bug", "defects", "security", "refactor",
                    "pull request", "код", "ревью", "проверка кода", "тесты",
                    "тестирование", "баги", "баг", "ошибки", "дефекты",
                    "безопасность", "рефакторинг", "пул-реквест",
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
        SkillDefinition(
            metadata: SkillMetadata(
                id: "translate",
                name: "Translation",
                summary:
                    "Translates text while preserving meaning, tone, terminology and formatting.",
                tags: [
                    "translate", "translation", "language", "interpret",
                    "english", "russian", "перевод", "перевести", "переведи",
                    "переводчик", "язык", "английский", "русский",
                    "локализация",
                ]),
            instructions: """
                Use this skill when the user asks to translate text into another language.
                1. Preserve meaning, facts, names, numbers and formatting; do not add explanations unless asked.
                2. Match the target language's natural register and keep the original tone.
                3. Translate terminology consistently; keep a term in the source language when it has no accepted equivalent, and note it once.
                4. Do not translate code, commands, URLs or identifiers unless the user asks.
                5. Return only the translation. If a phrase is ambiguous, choose the most likely reading and note it briefly at the end.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "explain",
                name: "Explanation",
                summary:
                    "Explains a concept at the user's level with a concrete example and honest limits.",
                tags: [
                    "explain", "explanation", "teach", "learn", "understand",
                    "simple", "analogy", "example", "объясни", "объяснение",
                    "объяснить", "простыми словами", "научи", "понять",
                    "пример", "аналогия",
                ]),
            instructions: """
                Use this skill when the user asks what something is or how it works.
                1. Start with a one-sentence answer in plain language.
                2. Explain the mechanism step by step, introducing only the terms needed for the answer.
                3. Use one concrete example or analogy; state where the analogy stops being accurate.
                4. Match the user's level: no unexplained jargon, no condescension.
                5. End with a short check of understanding or the most common misconception, not a quiz.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "brainstorm",
                name: "Brainstorming",
                summary:
                    "Generates diverse options without premature judgement, then highlights the most promising.",
                tags: [
                    "brainstorm", "brainstorming", "ideas", "ideation",
                    "options", "creative", "alternatives", "накидай",
                    "придумай", "брейншторм", "идеи", "идей", "варианты",
                    "креатив", "альтернативы",
                ]),
            instructions: """
                Use this skill when the user needs many possible ideas rather than one answer.
                1. Restate the goal and constraints in one line.
                2. Produce 7–12 distinct options, including at least two unconventional ones.
                3. Keep each option to one or two sentences; do not evaluate while generating.
                4. Group the options by approach, then mark the three most promising with a one-line reason.
                5. Name the main trade-off or unknown that should be tested first. Do not present ideas as decisions.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "compare",
                name: "Comparison",
                summary:
                    "Compares options on explicit criteria and recommends one for the stated priorities.",
                tags: [
                    "compare", "comparison", "versus", "pros cons", "tradeoff",
                    "choose", "criteria", "сравни", "сравнить", "сравнение",
                    "варианты", "вариант", "плюсы минусы", "выбрать",
                    "критерии", "лучше",
                ]),
            instructions: """
                Use this skill when the user asks to compare options or choose between them.
                1. Ask for or infer the decision criteria; state the criteria before comparing.
                2. Build a compact table: option, strengths, weaknesses, best fit.
                3. Compare on the same criteria; do not invent facts or prices.
                4. Separate facts from assumptions and note missing data.
                5. Give a recommendation tied to the stated priorities, plus the condition under which the other option wins.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "outline",
                name: "Outline",
                summary:
                    "Structures a text before drafting: audience, thesis, sections and evidence gaps.",
                tags: [
                    "outline", "structure", "sections", "article", "report",
                    "table of contents", "составь", "план текста", "структура",
                    "разделы", "статья", "доклад", "оглавление",
                ]),
            instructions: """
                Use this skill when the user needs the structure of a text before writing it.
                1. State the audience, purpose and target length.
                2. Write a one-sentence thesis or main message.
                3. List sections in a logical order, with one line on what each section proves or contains.
                4. Mark where examples, data or sources are needed.
                5. Keep the outline proportional to the target length; do not write the full text unless asked.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "proofread",
                name: "Proofreading",
                summary:
                    "Fixes spelling, grammar and punctuation while preserving the author's wording.",
                tags: [
                    "proofread", "proofreading", "grammar", "spelling",
                    "punctuation", "typos", "вычитай", "вычитать", "вычитка",
                    "орфография", "пунктуация", "опечатки", "грамматика",
                    "ошибки", "текст",
                ]),
            instructions: """
                Use this skill when the user wants errors fixed, not the text rewritten.
                1. Correct spelling, grammar, punctuation and obvious typos only.
                2. Preserve the author's wording, structure, tone and formatting wherever it is already correct.
                3. Do not shorten, restructure or add claims.
                4. Return the corrected text first.
                5. After it, list the corrections briefly; if the text is clean, say so.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "email",
                name: "Email drafting",
                summary:
                    "Drafts a concise email with a clear subject, request and next step.",
                tags: [
                    "email", "letter", "message", "reply", "subject", "draft",
                    "напиши", "письмо", "ответ", "сообщение",
                    "деловая переписка", "тема",
                ]),
            instructions: """
                Use this skill when the user needs an email or a written message.
                1. Identify the recipient, relationship, purpose and desired action.
                2. Write a specific subject line and a direct opening sentence.
                3. Keep the body short: context, request, deadline or next step.
                4. Match the requested tone; default to polite and professional, without filler.
                5. Return the finished message. Include a subject only when the user asked for an email.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "meeting-notes",
                name: "Meeting notes",
                summary:
                    "Turns a transcript into decisions, action items with owners and open questions.",
                tags: [
                    "meeting", "minutes", "notes", "action items", "decisions",
                    "встреча", "встречи", "протокол", "заметки", "решения",
                    "поручения", "задачи",
                ]),
            instructions: """
                Use this skill when the user provides a transcript or rough notes from a meeting.
                1. Extract the decisions actually made, and separate them from discussion.
                2. List action items with owner and due date when stated; mark missing owners as unassigned.
                3. Record open questions and disagreements.
                4. Keep names, numbers and dates exactly as given; do not infer commitments.
                5. Return a compact protocol: decisions, actions, open questions.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "extract",
                name: "Structured extraction",
                summary:
                    "Pulls requested fields from text into a table or JSON without guessing.",
                tags: [
                    "extract", "extraction", "structured", "json", "table",
                    "fields", "entities", "извлеки", "извлечь", "структура",
                    "таблица", "поля", "сущности",
                ]),
            instructions: """
                Use this skill when the user needs specific fields pulled out of text into a structured form.
                1. Confirm the requested fields and output format; default to a compact table or JSON.
                2. Extract only values present in the source; use null or an empty value when missing.
                3. Preserve original spelling of names, numbers and dates; normalize dates only if asked.
                4. Do not guess, merge or complete missing data.
                5. Return the structured result, then list fields that were missing or ambiguous.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "debug",
                name: "Debugging",
                summary:
                    "Finds the likely cause of a bug and the smallest fix, separating facts from hypotheses.",
                tags: [
                    "debug", "debugging", "bug", "error", "crash",
                    "stack trace", "troubleshoot", "fix", "падает",
                    "приложение", "стектрейс", "отладка", "баг", "ошибка",
                    "краш", "исправить",
                ]),
            instructions: """
                Use this skill when the user reports a bug, crash or unexpected behavior.
                1. Restate the expected versus actual behavior and the smallest reproduction you can infer.
                2. List the most likely causes in order, with the evidence for each.
                3. Ask for the one log, stack trace or input that would distinguish the top causes if it is missing.
                4. Propose the smallest fix and a check that would prove it.
                5. Do not claim the bug is fixed without evidence; separate confirmed facts from hypotheses.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "write-tests",
                name: "Test writing",
                summary:
                    "Writes focused tests for existing behavior, including edge cases and regressions.",
                tags: [
                    "tests", "test", "unit tests", "testing", "coverage",
                    "edge cases", "напиши", "тесты", "юнит-тесты", "покрытие",
                    "граничные случаи", "сценарии",
                ]),
            instructions: """
                Use this skill when the user asks for tests for existing behavior.
                1. Identify the public behavior and the boundary conditions worth testing.
                2. Cover the happy path, empty or missing input, limits, errors and one regression case.
                3. Follow the project's existing test framework and naming conventions.
                4. Keep each test focused; avoid testing implementation details or over-mocking.
                5. Return the tests and a short list of behavior that remains uncovered.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "refactor",
                name: "Refactoring",
                summary:
                    "Improves code structure in small behavior-preserving steps with a check after each.",
                tags: [
                    "refactor", "refactoring", "clean code", "restructure",
                    "simplify", "отрефактори", "рефакторинг", "функцию",
                    "упростить", "чистый код", "структура кода",
                ]),
            instructions: """
                Use this skill when the user asks to improve code structure without changing behavior.
                1. State the behavior that must stay unchanged and the tests that protect it.
                2. Refactor in small steps; do not mix feature changes, formatting churn and moves.
                3. Remove duplication and clarify names only where it reduces real complexity.
                4. Preserve public interfaces unless the user allows a breaking change.
                5. After each step, name the check that proves behavior is intact.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "data-analysis",
                name: "Data analysis",
                summary:
                    "Reads a table, computes reproducible numbers and separates facts from interpretation.",
                tags: [
                    "data", "csv", "table", "analysis", "statistics", "metrics",
                    "проанализируй", "данные", "таблица", "анализ",
                    "статистика", "метрики", "вычисления",
                ]),
            instructions: """
                Use this skill when the user provides a table, CSV or numbers to analyze.
                1. Describe the data first: rows, columns, units, missing values and obvious outliers.
                2. Answer the question with calculations you can reproduce; show the formula or aggregation.
                3. Separate observed facts from interpretation; do not invent values or causal claims.
                4. Mention confounders, small samples and missing data when they limit the conclusion.
                5. Return the key result first, then the supporting numbers and caveats.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "technical-writing",
                name: "Technical writing",
                summary:
                    "Writes task-oriented documentation with a minimal working example and exact commands.",
                tags: [
                    "documentation", "docs", "readme", "guide", "how to", "api",
                    "напиши", "документация", "инструкция", "руководство",
                    "техписатель",
                ]),
            instructions: """
                Use this skill when the user needs documentation, a README or a how-to guide.
                1. Identify the reader, the task they want to complete and what they already know.
                2. Start with what the thing does and when to use it; skip marketing language.
                3. Give a minimal working example before detailed options.
                4. Document prerequisites, failure modes and the next step.
                5. Keep commands, code and paths exact; do not invent APIs.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "study-plan",
                name: "Study plan",
                summary:
                    "Builds an ordered learning plan with practice, review and verifiable checkpoints.",
                tags: [
                    "study", "learn", "course", "curriculum", "exam",
                    "план обучения", "учиться", "курс", "программа", "навык",
                    "практика", "экзамен",
                ]),
            instructions: """
                Use this skill when the user wants to learn a topic or prepare for an exam.
                1. State the target level and the time available per week.
                2. List prerequisites and split the topic into 4–8 ordered blocks.
                3. For each block, name the practice artifact or check that proves understanding.
                4. Add spaced review and one realistic project or exam simulation.
                5. Mark what to skip at the chosen level; do not promise a deadline without asking about available time.
                """
        ),
        SkillDefinition(
            metadata: SkillMetadata(
                id: "product-spec",
                name: "Product spec",
                summary:
                    "Defines a feature through problem, scope, non-goals and checkable acceptance criteria.",
                tags: [
                    "product", "prd", "spec", "requirements", "user story",
                    "acceptance criteria", "напиши", "требования",
                    "спецификация", "фича", "сценарий", "критерии", "продукт",
                ]),
            instructions: """
                Use this skill when the user needs a product or feature specification.
                1. State the problem, the target user and the evidence that the problem exists.
                2. Define scope and explicit non-goals.
                3. Describe the main flow and the states: empty, loading, error, success.
                4. Write acceptance criteria that can be checked.
                5. List open questions and the riskiest assumption to validate first; do not invent requirements.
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
