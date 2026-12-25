import Foundation
import Testing

@testable import LamoMLX

struct AgentRunPolicyTests {
    @Test func theStandardPolicyMatchesTheDocumentedCaps() {
        let policy = AgentRunPolicy.standard
        #expect(policy.maxToolCalls == 28)
        #expect(policy.perTool[.listFiles] == 3)
        #expect(policy.perTool[.readFile] == 10)
        #expect(policy.perTool[.searchFiles] == 4)
        #expect(policy.perTool[.writeFile] == 8)
        #expect(policy.perTool[.patchFile] == 12)
        #expect(policy.perTool[.deleteFile] == 4)
        #expect(policy.defaultReadLines == 80)
        #expect(policy.maxReadLines == 160)
        #expect(policy.maxReadCharacters == 8_000)
        #expect(policy.maxPatchCharacters == 16_000)
        #expect(policy.timeLimit == .seconds(900))
    }

    @Test func everyFileToolHasAPositiveCap() {
        for name in AgentFileToolName.allCases {
            #expect(
                (AgentRunPolicy.standard.perTool[name] ?? 0) > 0,
                "missing cap for \(name.rawValue)")
        }
    }

    @Test func outputLimitScalesWithTheContextAndStaysInRange() {
        let policy = AgentRunPolicy.standard
        #expect(policy.outputLimit(contextTokens: 1_000) == 8_000)
        #expect(policy.outputLimit(contextTokens: 8_192) == 12_288)
        #expect(policy.outputLimit(contextTokens: 32_768) == 24_000)
        #expect(policy.outputLimit(contextTokens: 0) == 8_000)
    }

    @Test func makeContextCarriesTheBaselineAndBudget() {
        let project = MiniAppProject(
            files: [MiniAppFile(path: "index.html", content: "<h1></h1>")!])
        let context = AgentRunPolicy.standard.makeContext(
            project: project, contextTokens: 4_096)

        #expect(context.contextTokens == 4_096)
        #expect(context.snapshot()["index.html"] == "<h1></h1>")
        #expect(context.result().isEmpty)
        #expect(context.outputLimit == 8_000)
    }
}
