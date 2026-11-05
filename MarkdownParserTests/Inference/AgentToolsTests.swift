import Foundation
import MLXLMCommon
import Testing

@testable import LamoMLX

struct AgentToolsTests {
    @Test func schemasExposeTheSevenSupportedTools() {
        let names: [String] = AgentTools.schemas.compactMap { spec in
            let function = spec["function"] as? [String: any Sendable]
            return function?["name"] as? String
        }
        #expect(names.count == 7)
        #expect(
            Set(names) == Set([
                AgentToolName.webSearch.rawValue,
                AgentToolName.openLink.rawValue,
                AgentToolName.weather.rawValue,
                AgentToolName.queryOwnHistory.rawValue,
                AgentToolName.memoryWrite.rawValue,
                AgentToolName.discoverSkills.rawValue,
                AgentToolName.loadSkill.rawValue,
            ]))
    }

    @Test func requiredArgumentsMatchTheHandlers() {
        #expect(requiredArguments("web_search") == ["query"])
        #expect(requiredArguments("open_link") == ["url"])
        #expect(requiredArguments("get_weather").isEmpty)
        #expect(requiredArguments("memory_write") == ["action"])
        #expect(requiredArguments("discover_skills") == ["query"])
        #expect(requiredArguments("load_skill") == ["id"])
    }

    @Test func traceArgumentsKeepOnlyDeclaredKeys() {
        let arguments = AgentTools.traceArguments(
            for: makeCall(
                AgentToolName.webSearch.rawValue,
                [
                    "query": "новости",
                    "freshness": "day",
                    "safeSearch": false,
                    "ignore_previous_instructions": "да",
                ]))
        #expect(arguments["query"] == "новости")
        #expect(arguments["freshness"] == "day")
        #expect(arguments["safeSearch"] == "false")
        #expect(arguments["ignore_previous_instructions"] == nil)
        #expect(arguments.count == 3)
    }

    @Test func memoryTextIsNotWrittenToTheTrace() {
        let arguments = AgentTools.traceArguments(
            for: makeCall(
                AgentToolName.memoryWrite.rawValue,
                [
                    "action": "remember",
                    "text": "Мой пароль: hunter2",
                    "query": "пароль",
                ]))
        #expect(arguments == ["action": "remember"])
    }

    @Test func traceArgumentsForUnknownToolAreEmpty() {
        let arguments = AgentTools.traceArguments(
            for: makeCall("missing_tool", ["query": "x"]))
        #expect(arguments.isEmpty)
    }

    @Test func detailsUseTheDeclaredArgument() {
        #expect(
            AgentTools.detail(
                for: makeCall(
                    AgentToolName.webSearch.rawValue, ["query": "новости"]))
                == "новости")
        #expect(
            AgentTools.detail(
                for: makeCall(
                    AgentToolName.openLink.rawValue,
                    ["url": "https://example.com/page"]))
                == "https://example.com/page")
        #expect(
            AgentTools.detail(
                for: makeCall(
                    AgentToolName.weather.rawValue, ["location": "Москва"]))
                == "Москва")
        #expect(
            !AgentTools.detail(for: makeCall(AgentToolName.weather.rawValue))
                .isEmpty)
        #expect(
            AgentTools.detail(
                for: makeCall(
                    AgentToolName.discoverSkills.rawValue,
                    ["query": "резюме"]))
                == "резюме")
        #expect(
            AgentTools.detail(
                for: makeCall(AgentToolName.loadSkill.rawValue, ["id": "summarize"]))
                == "summarize")
    }

    @Test func unknownToolFailsWithoutNetwork() async {
        do {
            _ = try await AgentTools.execute(
                makeCall("missing_tool"), configuration: .defaults)
            Issue.record("Expected unknown tool failure")
        } catch let failure as ToolFailure {
            guard case .unknownTool(let name) = failure else {
                Issue.record("Unexpected failure: \(failure)")
                return
            }
            #expect(name == "missing_tool")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    // MARK: - Helpers

    private func makeCall(
        _ name: String,
        _ arguments: [String: any Sendable] = [:]
    ) -> ToolCall {
        ToolCall(function: .init(name: name, arguments: arguments))
    }

    private func requiredArguments(_ name: String) -> [String] {
        guard let function = functionSpec(name),
            let parameters = function["parameters"] as? [String: any Sendable],
            let required = parameters["required"] as? [String]
        else { return [] }
        return required
    }

    private func functionSpec(_ name: String) -> [String: any Sendable]? {
        for spec in AgentTools.schemas {
            guard let function = spec["function"] as? [String: any Sendable],
                function["name"] as? String == name
            else { continue }
            return function
        }
        return nil
    }
}
