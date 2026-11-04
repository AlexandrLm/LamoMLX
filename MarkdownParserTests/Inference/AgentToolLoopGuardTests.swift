import Foundation
import Testing

@testable import LamoMLX

struct AgentToolLoopGuardTests {
    @Test func linkSignaturesIgnoreTrackingAndWWW() {
        let tracked = AgentTools.signature(
            forOpenLink: "https://www.example.com/page?utm_source=x&id=1")
        let clean = AgentTools.signature(
            forOpenLink: "https://example.com/page?id=1")
        #expect(tracked == clean)
    }

    @Test func searchSignaturesNormalizeCaseAndWhitespace() {
        let first = AgentTools.signature(
            forWebSearch: "  Новости  ",
            freshness: nil,
            safeSearch: nil
        )
        let second = AgentTools.signature(
            forWebSearch: "новости",
            freshness: nil,
            safeSearch: nil
        )
        #expect(first == second)
    }

    @Test func loopGuardCachesSuccessAndCountsRepeats() async {
        let loop = AgentToolLoopGuard()
        let signature = "web_search|test"
        let result = AgentTools.ToolExecutionResult(
            text: "готово",
            sources: [ToolSource(title: "Сайт", url: "https://example.com")],
            detailSuffix: "DuckDuckGo"
        )

        await loop.record(signature, result: result)
        let cached = await loop.cached(for: signature)
        #expect(cached?.result?.text == "готово")
        #expect(cached?.result?.sources.count == 1)

        let first = await loop.noteRepeat(for: signature)
        let second = await loop.noteRepeat(for: signature)
        #expect(first == 1)
        #expect(second == 2)
    }

    @Test func loopGuardCachesFailures() async {
        let loop = AgentToolLoopGuard()
        let signature = "open_link|https://example.com/broken"
        await loop.recordFailure(signature, error: "На странице не нашлось текста.")

        let cached = await loop.cached(for: signature)
        #expect(cached?.result == nil)
        #expect(cached?.error == "На странице не нашлось текста.")
    }

    @Test func repeatedCallsBypassPerToolCapButStillUseTotalBudget() async {
        let budget = AgentToolBudget(
            total: 2,
            perTool: ["web_search": 1]
        )

        #expect(await budget.consume("web_search"))
        #expect(await budget.consume("web_search") == false)
        #expect(await budget.consume("web_search", repeated: true))
        #expect(await budget.consume("web_search", repeated: true) == false)
    }
}
