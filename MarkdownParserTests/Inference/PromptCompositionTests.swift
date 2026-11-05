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

    @Test func messageKeepsAttachmentsThenMemory() {
        let attachment = ChatAttachment(
            kind: .text,
            name: "main.swift",
            byteCount: 16,
            text: "print(1)")

        let text = PromptComposition.message(
            "Что не так?",
            attachments: [attachment],
            memoryBlock: "[КОНТЕКСТ ПАМЯТИ]")

        #expect(text.hasPrefix("Что не так?"))
        #expect(text.contains("main.swift"))
        #expect(text.hasSuffix("[КОНТЕКСТ ПАМЯТИ]"))
    }

    @Test func memoryBlockIsUsedWhenTheMessageIsEmpty() {
        let text = PromptComposition.message(
            "", attachments: [], memoryBlock: "[ПАМЯТЬ]")
        #expect(text == "[ПАМЯТЬ]")
    }

    @Test func everyPromptStartsWithTheClock() {
        let prompt = PromptComposition.withClock("Сколько времени?")
        #expect(prompt.hasPrefix("[Сейчас:"))
        #expect(prompt.hasSuffix("Сколько времени?"))
    }

    @Test func toolSchemasAreOnlyIncludedWhenToolsAreOn() {
        #expect(PromptComposition.toolSchemas(enabled: false).isEmpty)
        #expect(PromptComposition.toolSchemas(enabled: true).count == 7)
        #expect(PromptComposition.toolSchemaText(enabled: false).isEmpty)

        let text = PromptComposition.toolSchemaText(enabled: true)
        #expect(text.contains(AgentToolName.webSearch.rawValue))
        #expect(text.contains(AgentToolName.loadSkill.rawValue))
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
        #expect(content.contains("Источники прошлого ответа"))
        #expect(content.contains("https://example.com/page"))

        let messages = PromptComposition.history([
            ConversationTurn(role: .user, text: "Вопрос"), turn,
        ])
        #expect(messages.count == 2)
    }

    @Test func externalPagesAreWrappedAsData() {
        let wrapped = PromptComposition.externalData("текст страницы")
        #expect(wrapped.contains("ВНЕШНИЕ ДАННЫЕ"))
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
            memoryBlock: "[ПАМЯТЬ]",
            toolsEnabled: true,
            imageCount: 1,
            externalPage: "страница")

        #expect(breakdown.parts.map(\.layer) == PromptComposition.Layer.allCases)
        #expect(breakdown.parts.count == PromptComposition.Layer.allCases.count)

        for layer in PromptComposition.Layer.allCases {
            #expect(breakdown.tokens(for: layer) > 0)
        }

        #expect(breakdown.tokens(for: .images) == PromptComposition.tokensPerImage)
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
