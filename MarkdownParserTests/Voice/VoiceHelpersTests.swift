import Foundation
import Testing

@testable import LamoMLX

struct VoiceHelpersTests {
    @Test func selectorPrefersInstalledLFM3OverAnotherReadyModel() {
        let chosen = VoiceModelSelector.select(
            current: .qwen35TwoB4Bit,
            currentIsReady: true,
            installed: [.qwen35TwoB4Bit, .eightBit, .fourBit])
        #expect(chosen?.id == ModelVariant.fourBit.id)
    }

    @Test func selectorKeepsCurrentLFM3WhenReady() {
        let chosen = VoiceModelSelector.select(
            current: .eightBit,
            currentIsReady: true,
            installed: [.fourBit, .eightBit])
        #expect(chosen?.id == ModelVariant.eightBit.id)
    }

    @Test func selectorFallsBackToReadyModelWithoutLFM3() {
        let chosen = VoiceModelSelector.select(
            current: .qwen35TwoB4Bit,
            currentIsReady: true,
            installed: [.qwen35TwoB4Bit])
        #expect(chosen?.id == ModelVariant.qwen35TwoB4Bit.id)
    }

    @Test func selectorReturnsNilWhenNothingCanAnswer() {
        let chosen = VoiceModelSelector.select(
            current: .qwen35TwoB4Bit,
            currentIsReady: false,
            installed: [.miniCPM5OneB4Bit])
        #expect(chosen == nil)
    }

    @Test func speechTextStripsMarkdownAndLinks() {
        let raw = """
            **Ответ:** смотрите [сайт](https://example.com).
            - Первый пункт
            ```
            let x = 1
            ```
            """
        let cleaned = VoiceSpeechText.clean(raw)
        #expect(cleaned.contains("Ответ:"))
        #expect(cleaned.contains("сайт"))
        #expect(!cleaned.contains("https://"))
        #expect(!cleaned.contains("**"))
        #expect(!cleaned.contains("- "))
        #expect(!cleaned.contains("```"))
        #expect(!cleaned.contains("\n"))
    }

    @Test func voiceHistoryKeepsRecentCompleteExchanges() {
        var exchanges: [(user: String, assistant: String)] = []
        for index in 0..<10 {
            exchanges.append((user: "вопрос \(index)", assistant: "ответ \(index)"))
        }
        exchanges.append((user: "без ответа", assistant: ""))
        let history = VoicePrompt.history(from: exchanges)
        #expect(history.count == VoicePrompt.historyExchangeLimit * 2)
        #expect(history.first?.text == "вопрос 4")
        #expect(history.last?.text == "ответ 9")
        #expect(!history.contains { $0.text == "без ответа" })
    }

    @Test func voiceInstructionsStayStableAndAskForShortSpeech() {
        let fixed = Date(timeIntervalSince1970: 1_800_000_000)
        let first = VoicePrompt.instructions(now: fixed)
        let second = VoicePrompt.instructions(now: fixed)
        #expect(first == second)
        #expect(first.contains("voice call"))
        #expect(first.contains("Current date:"))
        #expect(VoicePrompt.maxTokens <= 256)
    }
}
