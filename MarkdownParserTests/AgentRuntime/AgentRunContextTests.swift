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
        #expect(context.beginCall(.readFile) == .denied(.toolLimitReached("read_file")))
        // The rest of the turn goes on without that tool.
        #expect(context.beginCall(.writeFile) == .denied(.toolLimitReached("write_file")))
        #expect(context.remainingCalls == AgentRunPolicy.standard.maxToolCalls - 1)
    }

    @Test func aFileThatIsReadyIsSavedAfterTheTimeLimit() {
        let context = AgentRunContext(
            project: nil,
            policy: AgentRunPolicy(timeLimit: .seconds(180)),
            contextTokens: 8_192,
            startedAt: ContinuousClock().now - .seconds(181))

        #expect(context.beginCall(.writeFile) == .allowed)
        #expect(context.beginCall(.readFile) == .denied(.timeLimitReached))
        #expect(context.beginCall(.writeFile) == .denied(.timeLimitReached))
    }

    @Test func aModelThatIgnoresStopEndsTheTurn() {
        let context = AgentRunContext(
            project: nil,
            policy: AgentRunPolicy(maxToolCalls: 1, maxRefusedCalls: 2),
            contextTokens: 8_192)
        let stop = AgentToolOutcome.stop(.toolBudgetExhausted)

        #expect(context.beginCall(.listFiles) == .allowed)
        #expect(context.finishCall(AgentToolOutcome(text: "ok")) == .proceed)
        _ = context.beginCall(.listFiles)
        #expect(context.finishCall(stop) == .proceed)
        _ = context.beginCall(.listFiles)
        #expect(context.finishCall(stop) == .finish)
    }

    @Test func callsThatChangeNothingEndTheTurn() {
        let context = AgentRunContext(
            project: nil, policy: AgentRunPolicy(maxIdleCalls: 2), contextTokens: 8_192)
        let error = AgentToolOutcome.failure(.emptyQuery)

        #expect(context.finishCall(error) == .proceed)
        #expect(context.finishCall(AgentToolOutcome(text: "ok")) == .proceed)
        #expect(context.finishCall(error) == .proceed)
        // A fresh window once, then the end.
        #expect(context.finishCall(error) == .retry)
        #expect(context.finishCall(error) == .proceed)
        #expect(context.finishCall(error) == .finish)
    }

    /// With the files in the prompt, a model that reads and rewrites them
    /// after its edit has nothing left to do.
    @Test func lookingAtFinishedWorkEndsTheStep() throws {
        let project = MiniAppProject(files: [MiniAppFile(path: "index.html", content: "old")!])
        let context = AgentRunContext(
            project: project, policy: AgentRunPolicy(maxIdleCalls: 2), contextTokens: 8_192)
        let read = AgentToolOutcome(text: "<p>")
        context.beginWindow(tokens: 100)

        #expect(context.finishCall(read) == .proceed)
        #expect(context.finishCall(read) == .proceed)
        #expect(context.finishCall(read) == .proceed)
        for content in ["new", "newer"] {
            _ = try context.write("index.html", content: content)
            #expect(context.finishCall(AgentToolOutcome(text: "ok")) == .proceed)
            #expect(context.finishCall(read) == .proceed)
        }
        #expect(context.finishCall(read) == .done)
    }

    @Test func aFullWindowAsksForAFreshOneWithoutLosingTheWork() throws {
        let context = AgentRunContext(
            project: nil, policy: .standard, contextTokens: 1_000)
        context.beginWindow(tokens: 500)
        // Too long to be shown in the prompt of a window this small.
        let page = "<h1>x</h1>" + String(repeating: "<p>text</p>\n", count: 80)
        _ = try context.write("index.html", content: page)
        #expect(context.finishCall(AgentToolOutcome(text: "ok")) == .proceed)

        context.recordUsage(tokens: 720)
        #expect(context.finishCall(AgentToolOutcome(text: "ok")) == .restart)

        context.beginWindow(tokens: 300)
        #expect(context.finishCall(AgentToolOutcome(text: "ok")) == .proceed)
        #expect(context.journal == ["Created index.html"])
        #expect(context.result().changedPaths == ["index.html"])
        // The new window has not seen the file.
        #expect(throws: AgentRuntimeError.notRead("index.html")) {
            try context.patch("index.html", old: "<h1>x", new: "<h1>y")
        }
    }

    @Test func aTurnGoesOnFromStagedEdits() throws {
        let project = MiniAppProject(
            files: [
                MiniAppFile(path: "index.html", content: "old")!,
                MiniAppFile(path: "app.js", content: "mine")!,
            ])
        let staged = AgentRunResult(
            baseline: ["index.html": "old", "app.js": "old"],
            changed: ["index.html": "new", "app.js": "agent", "styles.css": "body {}"])
        let context = AgentRunContext(
            project: project, resuming: staged, policy: .standard, contextTokens: 8_192)

        // The file edited by hand in between keeps the person's version.
        #expect(
            context.snapshot() == [
                "index.html": "new", "app.js": "mine", "styles.css": "body {}",
            ])
        #expect(context.result().changed == ["index.html": "new", "styles.css": "body {}"])
        #expect(context.result().baseline["index.html"] == "old")
    }

    @Test func onlyNewProblemsAreReported() throws {
        let project = MiniAppProject(
            files: [
                MiniAppFile(path: "index.html", content: "<h1>x</h1>")!,
                MiniAppFile(path: "old.js", content: "let = ;")!,
            ])
        let context = AgentRunContext(
            project: project, policy: .standard, contextTokens: 8_192)
        #expect(context.newProblems().isEmpty)

        _ = try context.write("app.js", content: "function broken( {")
        #expect(context.newProblems().map(\.path) == ["app.js"])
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

    @Test func aDeletedFileIsRemovedUnlessItWasEdited() {
        let project = MiniAppProject(
            files: [
                MiniAppFile(path: "index.html", content: "entry")!,
                MiniAppFile(path: "old.js", content: "old")!,
                MiniAppFile(path: "kept.js", content: "manual")!,
            ])
        let result = AgentRunResult(
            baseline: ["index.html": "entry", "old.js": "old", "kept.js": "old"],
            current: ["index.html": "entry"])
        let commit = result.committing(into: project)

        #expect(commit.project?.files.map(\.path) == ["index.html", "kept.js"])
        #expect(commit.conflicts == ["kept.js"])
    }

    @Test func aReversedTurnRestoresTheProject() {
        let before = MiniAppProject(
            files: [
                MiniAppFile(path: "index.html", content: "entry")!,
                MiniAppFile(path: "old.js", content: "old")!,
            ])
        let result = AgentRunResult(
            baseline: ["index.html": "entry", "old.js": "old"],
            current: ["index.html": "new entry", "app.js": "new"])
        let after = result.committing(into: before).project

        #expect(after?.files.map(\.path) == ["index.html", "app.js"])
        #expect(result.reversed.merged(into: after).project == before)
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
