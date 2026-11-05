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

    @Test func policyGivesEverySchemaAPositiveCap() {
        let schemaNames: [String] = AgentTools.schemas.compactMap { spec in
            let function = spec["function"] as? [String: any Sendable]
            return function?["name"] as? String
        }

        #expect(!schemaNames.isEmpty)
        #expect(schemaNames.count == AgentToolPolicy.perToolNames.count)
        for name in schemaNames {
            #expect((AgentToolPolicy.perToolNames[name] ?? 0) > 0, "\(name)")
        }
        #expect(
            AgentToolPolicy.totalCalls
                >= (AgentToolPolicy.perTool.values.max() ?? 0))
    }

    @Test func policyBudgetEnforcesTheDeclaredCaps() async {
        let budget = AgentToolPolicy.makeBudget()
        let webLimit = AgentToolPolicy.perTool[.webSearch] ?? 0

        for _ in 0..<webLimit {
            #expect(await budget.consume(AgentToolName.webSearch.rawValue))
        }
        #expect(
            await budget.consume(AgentToolName.webSearch.rawValue) == false)
    }

    @Test func everyDeclaredToolHasANameCase() {
        #expect(AgentToolPolicy.perTool.count == AgentToolName.allCases.count - 0)
    }
}
