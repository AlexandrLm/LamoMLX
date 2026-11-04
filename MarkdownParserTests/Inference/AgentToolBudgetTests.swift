import Testing

@testable import LamoMLX

struct AgentToolBudgetTests {
    @Test func perToolLimitsAreEnforced() async {
        let budget = AgentToolBudget(
            total: 4,
            perTool: ["web_search": 2, "open_link": 1]
        )

        #expect(await budget.consume("web_search"))
        #expect(await budget.consume("web_search"))
        #expect(await budget.consume("web_search") == false)
        #expect(await budget.consume("open_link"))
        #expect(await budget.consume("open_link") == false)
        #expect(await budget.consume("get_weather"))
    }

    @Test func totalLimitWins() async {
        let budget = AgentToolBudget(total: 2)
        #expect(await budget.consume("a"))
        #expect(await budget.consume("b"))
        #expect(await budget.consume("c") == false)
    }
}
