import Foundation
import Testing

@testable import LamoMLX

struct PromptCompositionTests {
    @Test func instructionsFollowSettings() {
        var settings = GenerationSettings.defaults
        settings.systemPrompt = "Отвечай как пират."
        #expect(PromptComposition.instructions(settings) == "Отвечай как пират.")

        settings.systemPrompt = "  \n\t"
        #expect(PromptComposition.instructions(settings) == nil)
    }

    @Test func turnPromptPutsDataBeforeTheQuestion() {
        let attachment = ChatAttachment(
            kind: .text,
            name: "main.swift",
            byteCount: 16,
            text: "print(1)")

        let text = PromptComposition.Turn(
            text: "Что не так?",
            attachments: [attachment]
        ).prompt()

        #expect(text.hasSuffix("[USER REQUEST]\nЧто не так?"))

        let file = text.range(of: "main.swift")
        let question = text.range(of: "[USER REQUEST]")
        #expect(file != nil && question != nil)
        if let file, let question {
            #expect(file.lowerBound < question.lowerBound)
        }
    }

    @Test func aTextOnlyPromptContainsJustTheQuestion() {
        let prompt = PromptComposition.Turn(
            text: "Сколько времени?"
        ).prompt()
        #expect(prompt == "[USER REQUEST]\nСколько времени?")
    }

    @Test func memoryToolHintComesBeforeTheQuestion() throws {
        let without = PromptComposition.Turn(text: "Какой у меня проект?")
            .prompt()
        #expect(!without.contains("search_memory"))

        let with = PromptComposition.Turn(text: "Какой у меня проект?")
            .prompt(memoryToolAvailable: true)
        #expect(with.contains("search_memory"))
        #expect(with.contains("Never call it for greetings"))
        #expect(with.hasSuffix("[USER REQUEST]\nКакой у меня проект?"))

        let hint = try #require(with.range(of: "[MEMORY TOOL]"))
        let question = try #require(with.range(of: "[USER REQUEST]"))
        #expect(hint.lowerBound < question.lowerBound)
    }

    @Test func miniAppProjectGoesBeforeTheQuestion() throws {
        let prompt = PromptComposition.Turn(
            text: "Поменяй кнопку",
            projectContext: "[MINI-APP PROJECT]\nFiles: index.html"
        ).prompt()

        #expect(prompt.contains("MINI-APP PROJECT"))
        #expect(prompt.hasSuffix("[USER REQUEST]\nПоменяй кнопку"))

        let project = try #require(prompt.range(of: "MINI-APP PROJECT"))
        let question = try #require(prompt.range(of: "[USER REQUEST]"))
        #expect(project.lowerBound < question.lowerBound)
    }

    @Test func externalPageGoesBeforeTheQuestion() {
        let prompt = PromptComposition.Turn(text: "Что на странице?")
            .prompt(externalLink: .page("текст страницы"))

        #expect(prompt.contains("EXTERNAL DATA"))
        #expect(prompt.hasSuffix("[USER REQUEST]\nЧто на странице?"))

        let page = prompt.range(of: "EXTERNAL DATA")
        let question = prompt.range(of: "[USER REQUEST]")
        #expect(page != nil && question != nil)
        if let page, let question {
            #expect(page.lowerBound < question.lowerBound)
        }
    }

    @Test func unreadableLinkNoteGoesBeforeTheQuestion() {
        let prompt = PromptComposition.Turn(text: "Открой ссылку")
            .prompt(externalLink: .failure("таймаут"))

        #expect(prompt.contains("Could not read the link"))
        #expect(prompt.hasSuffix("[USER REQUEST]\nОткрой ссылку"))
    }

    @Test func toolSchemasAreOnlyIncludedWhenToolsAreOn() {
        #expect(PromptComposition.toolSchemas(enabled: false).isEmpty)
        #expect(PromptComposition.toolSchemas(enabled: true).count == 4)
        #expect(PromptComposition.toolSchemaText(enabled: false).isEmpty)

        let text = PromptComposition.toolSchemaText(enabled: true)
        #expect(text.contains(AgentToolName.webSearch.rawValue))
        #expect(text.contains(AgentToolName.openLink.rawValue))
    }

    @Test func memorySchemaSurvivesWhenNetworkToolsAreOff() {
        let memoryOnly = PromptComposition.toolSchemas(
            network: false, memory: true)
        #expect(memoryOnly.count == 1)
        let memoryText = PromptComposition.toolSchemaText(
            network: false, memory: true)
        #expect(memoryText.contains(AgentToolName.searchMemory.rawValue))
        #expect(!memoryText.contains(AgentToolName.webSearch.rawValue))

        let networkOnly = PromptComposition.toolSchemas(
            network: true, memory: false)
        #expect(networkOnly.count == 3)
        #expect(
            !PromptComposition.toolSchemaText(network: true, memory: false)
                .contains(AgentToolName.searchMemory.rawValue))

        #expect(PromptComposition.toolSchemas(network: false, memory: false).isEmpty)
        #expect(PromptComposition.toolSchemaText(network: false, memory: false).isEmpty)
    }

    @Test func historyReplaysTextAndSources() {
        let turn = ConversationTurn(
            role: .assistant,
            text: "Ответ",
            sources: [
                ToolSource(title: "Пример", url: "https://example.com/page")
            ])

        let content = PromptComposition.historyContent(for: turn)
        #expect(content.hasPrefix("Ответ"))
        #expect(content.contains("Sources from the previous answer"))
        #expect(content.contains("https://example.com/page"))

        let messages = PromptComposition.history([
            ConversationTurn(role: .user, text: "Вопрос"), turn,
        ])
        #expect(messages.count == 2)
    }

    @Test func externalPagesAreWrappedAsData() {
        let wrapped = PromptComposition.externalData("текст страницы")
        #expect(wrapped.contains("EXTERNAL DATA"))
        #expect(wrapped.contains("текст страницы"))
        #expect(PromptComposition.unreadableLink("таймаут").contains("таймаут"))
    }

    @Test func breakdownCountsEveryLayerAndReservesTheAnswer() {
        var settings = GenerationSettings.defaults
        settings.contextTokens = 4_096
        settings.maxTokens = 4_096

        let attachment = ChatAttachment(
            kind: .text,
            name: "note.md",
            byteCount: 20,
            text: "заметка")
        let breakdown = PromptComposition.breakdown(
            settings: settings,
            turns: [ConversationTurn(role: .user, text: "Раньше")],
            prompt: "Сейчас",
            attachments: [attachment],
            toolsEnabled: true,
            imageCount: 1,
            externalPage: "страница",
            projectContext: "[MINI-APP PROJECT]\nindex.html")

        #expect(breakdown.parts.map(\.layer) == PromptComposition.Layer.allCases)
        #expect(breakdown.parts.count == PromptComposition.Layer.allCases.count)

        for layer in PromptComposition.Layer.allCases {
            #expect(breakdown.tokens(for: layer) > 0)
        }

        #expect(breakdown.tokens(for: .images) == PromptComposition.tokensPerImage)
        #expect(breakdown.tokens(for: .miniAppProject) > 0)
        #expect(!breakdown.fits)
        #expect(breakdown.overflowTokens == breakdown.promptTokens)
        #expect(breakdown.report.contains("toolSchemas"))
    }

    @Test func aSmallerToolsetFitsALargeWindow() {
        var settings = GenerationSettings.defaults
        settings.contextTokens = 32_768
        settings.maxTokens = 4_096

        let breakdown = PromptComposition.breakdown(
            settings: settings,
            prompt: "Привет",
            toolsEnabled: true)

        #expect(breakdown.fits)
        #expect(breakdown.headroomTokens > 0)
        print("PROMPT AUDIT\n\(breakdown.report)")
    }
}
