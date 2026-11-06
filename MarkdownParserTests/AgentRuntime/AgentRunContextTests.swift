import Foundation
import Testing

@testable import LamoMLX

struct AgentRunContextTests {
    @Test func totalBudgetStopsFurtherCalls() {
        let context = AgentRunContext(
            project: nil,
            policy: AgentRunPolicy(maxToolCalls: 1),
            contextTokens: 8_192)

        #expect(context.beginCall(.listFiles) == .allowed)
        #expect(
            context.beginCall(.listFiles)
                == .denied(.toolBudgetExhausted))
    }

    @Test func perToolBudgetStopsTheSameToolFirst() {
        let context = AgentRunContext(
            project: nil,
            policy: AgentRunPolicy(perTool: [.readFile: 1]),
            contextTokens: 8_192)

        #expect(context.beginCall(.readFile) == .allowed)
        #expect(context.beginCall(.readFile) == .denied(.toolBudgetExhausted))
    }

    @Test func outputBudgetIsCumulativeAndDoesNotOverflow() {
        let context = AgentRunContext(
            project: nil,
            policy: AgentRunPolicy(
                minOutputCharacters: 10, maxOutputCharacters: 10),
            contextTokens: 1_000)

        #expect(context.remainingOutputCharacters == 10)
        #expect(context.consumeOutput(6))
        #expect(!context.consumeOutput(5))
        #expect(context.remainingOutputCharacters == 4)
    }

    @Test func theTimeLimitIsEnforced() {
        let context = AgentRunContext(
            project: nil,
            policy: AgentRunPolicy(timeLimit: .seconds(180)),
            contextTokens: 8_192,
            startedAt: ContinuousClock().now - .seconds(181))

        #expect(
            context.beginCall(.listFiles)
                == .denied(.timeLimitReached))
    }

    @Test func resultContainsOnlyChangedPathsAndTheBaseline() throws {
        let context = AgentRunContext(
            project: nil,
            policy: .standard,
            contextTokens: 8_192)

        _ = try context.write("index.html", content: "<h1></h1>")
        let result = context.result()

        #expect(result.baseline.isEmpty)
        #expect(result.changed == ["index.html": "<h1></h1>"])
        #expect(result.changedPaths == ["index.html"])
        #expect(!result.isEmpty)
    }

    @Test func unchangedFilesAreNotCommitted() throws {
        let project = MiniAppProject(
            files: [MiniAppFile(path: "app.js", content: "x")!])
        let context = AgentRunContext(
            project: project,
            policy: .standard,
            contextTokens: 8_192)

        _ = try context.read("app.js")
        #expect(context.result().isEmpty)
    }

    // MARK: - Commit

    @Test func anEmptyEntryIsNotRunnable() {
        let project = MiniAppProject(
            files: [MiniAppFile(path: "index.html", content: "  \n")!])

        #expect(!project.isRunnable)
    }

    @Test func aSuccessfulNewProjectMustBeRunnable() {
        let result = AgentRunResult(
            baseline: [:],
            changed: [
                "index.html": "<h1></h1>",
                "app.js": "console.log(1)",
            ])
        let commit = result.committing(into: nil)

        #expect(commit.project?.isRunnable == true)
        #expect(commit.project?.file(named: "app.js")?.content == "console.log(1)")
        #expect(commit.conflicts.isEmpty)
    }

    @Test func aNewProjectWithoutEntryHtmlIsNotCommitted() {
        let result = AgentRunResult(
            baseline: [:],
            changed: ["app.js": "console.log(1)"])
        let commit = result.committing(into: nil)

        #expect(commit.project == nil)
    }

    @Test func anExistingProjectIsNotCommittedWhenItsEntryBecomesEmpty() {
        let project = MiniAppProject(
            files: [MiniAppFile(path: "index.html", content: "entry")!])
        let result = AgentRunResult(
            baseline: ["index.html": "entry"],
            changed: ["index.html": ""])

        let commit = result.committing(into: project)

        #expect(commit.project == nil)
    }

    @Test func onlyChangedFilesAreMergedIntoTheLiveProject() {
        let project = MiniAppProject(
            files: [
                MiniAppFile(path: "index.html", content: "old entry")!,
                MiniAppFile(path: "app.js", content: "old script")!,
            ])
        let result = AgentRunResult(
            baseline: [
                "index.html": "old entry",
                "app.js": "old script",
            ],
            changed: ["app.js": "new script"])
        let commit = result.committing(into: project)

        #expect(commit.project?.file(named: "index.html")?.content == "old entry")
        #expect(commit.project?.file(named: "app.js")?.content == "new script")
        #expect(commit.conflicts.isEmpty)
    }

    @Test func aManualEditDuringTheTurnBecomesAConflict() {
        let project = MiniAppProject(
            files: [
                MiniAppFile(path: "index.html", content: "entry")!,
                MiniAppFile(path: "app.js", content: "user edit")!,
            ])
        let result = AgentRunResult(
            baseline: [
                "index.html": "entry",
                "app.js": "old script",
            ],
            changed: [
                "index.html": "new entry",
                "app.js": "agent script",
            ])
        let commit = result.committing(into: project)

        #expect(commit.conflicts == ["app.js"])
        #expect(commit.project?.file(named: "app.js")?.content == "user edit")
        #expect(commit.project?.file(named: "index.html")?.content == "new entry")
    }

    @Test func untouchedUserFilesSurviveTheCommit() {
        let project = MiniAppProject(
            files: [
                MiniAppFile(path: "index.html", content: "entry")!,
                MiniAppFile(path: "styles.css", content: "user styles")!,
            ])
        let result = AgentRunResult(
            baseline: ["index.html": "entry"],
            changed: ["app.js": "console.log(1)"])
        let commit = result.committing(into: project)

        #expect(commit.project?.file(named: "styles.css")?.content == "user styles")
        #expect(commit.project?.file(named: "app.js")?.content == "console.log(1)")
    }

    @Test func anEmptyResultLeavesTheProjectAsIs() {
        let project = MiniAppProject(
            files: [MiniAppFile(path: "index.html", content: "entry")!])
        let commit = AgentRunResult(baseline: [:], changed: [:])
            .committing(into: project)

        #expect(commit.project == project)
        #expect(commit.conflicts.isEmpty)
    }
}
