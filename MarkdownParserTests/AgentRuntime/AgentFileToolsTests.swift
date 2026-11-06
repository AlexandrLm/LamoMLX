import Foundation
import MLXLMCommon
import Testing

@testable import LamoMLX

struct AgentFileToolsTests {
    @Test func schemasExposeTheFiveFileTools() {
        let names: [String] = AgentFileToolSet().schemas.compactMap { spec in
            let function = spec["function"] as? [String: any Sendable]
            return function?["name"] as? String
        }
        #expect(
            Set(names) == Set(AgentFileToolName.allCases.map(\.rawValue)))
    }

    @Test func listFilesDescribesAnEmptyFolder() async {
        let outcome = await run(.listFiles, context: context(nil))
        #expect(!outcome.isError)
        #expect(outcome.text.contains("empty"))
        #expect(outcome.text.contains("Create index.html first"))
    }

    @Test func listFilesFiltersByGlob() async {
        let project = project([
            ("index.html", "<h1></h1>"),
            ("app.js", "x"),
            ("js/util.js", "y"),
            ("styles.css", "z"),
        ])
        let outcome = await run(
            .listFiles, ["glob": "*.js"], context: context(project))
        #expect(outcome.text.contains("app.js"))
        #expect(outcome.text.contains("js/util.js"))
        #expect(!outcome.text.contains("styles.css"))
    }

    @Test func readFileReturnsTheRequestedWindowWithNumbers() async {
        let project = project([("app.js", numberedLines(200))])
        let outcome = await run(
            .readFile,
            ["path": "app.js", "start_line": 10, "line_count": 5],
            context: context(project))

        #expect(outcome.text.contains("200 lines")) // total file length
        #expect(outcome.text.contains("10| line 10"))
        #expect(outcome.text.contains("14| line 14"))
        #expect(!outcome.text.contains("9| line 9"))
        #expect(outcome.text.contains("[END app.js]"))
    }

    @Test func readFileDefaultsToEightyAndCapsAtOneSixty() async {
        let project = project([("app.js", numberedLines(200))])
        let defaultRead = await run(
            .readFile, ["path": "app.js"], context: context(project))
        #expect(defaultRead.text.contains("80| line 80"))
        #expect(!defaultRead.text.contains("81| line 81"))

        let capped = await run(
            .readFile,
            ["path": "app.js", "line_count": 999],
            context: context(project))
        #expect(capped.text.contains("160| line 160"))
        #expect(!capped.text.contains("161| line 161"))
    }

    @Test func readFileStaysInsideTheCharacterLimit() async {
        let longLine = String(repeating: "x", count: 100)
        let content = (1...200).map { "\($0) \(longLine)" }
            .joined(separator: "\n")
        let outcome = await run(
            .readFile, ["path": "app.js"],
            context: context(project([("app.js", content)])))

        #expect(outcome.text.count <= AgentRunPolicy.standard.maxReadCharacters)
        #expect(outcome.text.contains("[TRUNCATED"))
    }

    @Test func readFileRecordsTheWholeFileForLaterWrites() async throws {
        let project = project([("app.js", "let a = 1\n")])
        let ctx = context(project)

        _ = await run(.readFile, ["path": "app.js"], context: ctx)
        let write = await run(
            .writeFile,
            ["path": "app.js", "content": "let a = 2\n"],
            context: ctx)
        #expect(write.text.hasPrefix("Wrote app.js"))
        #expect(ctx.snapshot()["app.js"] == "let a = 2\n")
    }

    @Test func writingAnUnreadExistingFileIsRejected() async {
        let project = project([("app.js", "old")])
        let outcome = await run(
            .writeFile, ["path": "app.js", "content": "new"],
            context: context(project))

        #expect(outcome.isError)
        #expect(outcome.text.contains("has not been read"))
        #expect(!outcome.text.contains("\n"))
    }

    @Test func newFilesNeedNoReadAndBecomeReadable() async {
        let ctx = context(nil)
        let create = await run(
            .writeFile,
            ["path": "js/app.js", "content": "let a = 1\n"],
            context: ctx)
        #expect(create.text.hasPrefix("Wrote js/app.js"))

        let patch = await run(
            .patchFile,
            ["path": "js/app.js", "old": "1", "new": "2"],
            context: ctx)
        #expect(patch.text == "Patched js/app.js.")
        #expect(await ctx.snapshot()["js/app.js"] == "let a = 2\n")
    }

    @Test func patchRequiresAnEarlierRead() async {
        let project = project([("app.js", "a")])
        let outcome = await run(
            .patchFile, ["path": "app.js", "old": "a", "new": "b"],
            context: context(project))
        #expect(outcome.isError)
        #expect(outcome.text.contains("has not been read"))
    }

    @Test func repeatingTheSamePatchDoesNotApplyItTwice() async {
        let project = project([("app.js", "a")])
        let ctx = context(project)
        _ = await run(.readFile, ["path": "app.js"], context: ctx)

        let first = await run(
            .patchFile, ["path": "app.js", "old": "a", "new": "b"],
            context: ctx)
        #expect(first.text == "Patched app.js.")

        let second = await run(
            .patchFile, ["path": "app.js", "old": "a", "new": "b"],
            context: ctx)
        #expect(!second.isError)
        #expect(second.text.contains("Already applied"))
        #expect(await ctx.snapshot()["app.js"] == "b")
    }

    @Test func readingAfterAPatchReturnsFreshContent() async {
        let project = project([("app.js", "a\nb\n")])
        let ctx = context(project)
        _ = await run(.readFile, ["path": "app.js"], context: ctx)
        _ = await run(
            .patchFile, ["path": "app.js", "old": "b", "new": "c"],
            context: ctx)

        let read = await run(.readFile, ["path": "app.js"], context: ctx)
        #expect(read.text.contains("c"))
        #expect(!read.text.contains("b"))
    }

    @Test func aTypoInANewNameSuggestsTheExistingFile() async {
        let project = project([("app.js", "x")])
        let outcome = await run(
            .writeFile, ["path": "app.jss", "content": "y"],
            context: context(project))

        #expect(outcome.isError)
        #expect(outcome.text.contains("Did you mean \"app.js\""))
    }

    @Test func patchReportsMissingAndAmbiguousFragments() async {
        let project = project([("app.js", "x\nx\nx\nalpha\n")])
        let ctx = context(project)
        _ = await run(.readFile, ["path": "app.js"], context: ctx)

        let missing = await run(
            .patchFile, ["path": "app.js", "old": "beta", "new": "b"],
            context: ctx)
        #expect(missing.text.contains("was not found"))

        let ambiguous = await run(
            .patchFile, ["path": "app.js", "old": "x", "new": "y"],
            context: ctx)
        #expect(ambiguous.text.contains("occurs 3 times"))

        let deletion = await run(
            .patchFile, ["path": "app.js", "old": "alpha\n", "new": ""],
            context: ctx)
        #expect(deletion.text == "Patched app.js.")
        #expect(await ctx.snapshot()["app.js"] == "x\nx\nx\n")
    }

    @Test func searchFilesFindsLinesAndFiltersByPrefix() async {
        let project = project([
            ("app.js", "const button = 1\n"),
            ("js/util.js", "const button = 2\n"),
            ("styles.css", ".button {}\n"),
        ])
        let all = await run(
            .searchFiles, ["query": "button"], context: context(project))
        #expect(all.text.contains("app.js:1| const button = 1"))
        #expect(all.text.contains("js/util.js:1| const button = 2"))
        #expect(all.text.contains("[END SEARCH]"))

        let prefixed = await run(
            .searchFiles, ["query": "button", "prefix": "js"],
            context: context(project))
        #expect(prefixed.text.contains("js/util.js:1|"))
        #expect(!prefixed.text.contains("app.js:1|"))
    }

    @Test func everyFileErrorIsOneEnglishLine() async {
        let project = project([("app.js", "x")])
        let outcomes = [
            await run(
                .writeFile, ["path": "../app.js", "content": "x"],
                context: context(project)),
            await run(
                .writeFile, ["path": "app.js", "content": "y"],
                context: context(project)),
            await run(
                .patchFile, ["path": "app.js", "old": "x", "new": "y"],
                context: context(project)),
            await run(
                .writeFile, ["path": "app.wasm", "content": "x"],
                context: context(project)),
        ]

        for outcome in outcomes {
            #expect(outcome.isError)
            #expect(!outcome.text.contains("\n"), "\(outcome.text)")
            #expect(outcome.text.hasPrefix("ERROR:"))
        }
    }

    @Test func totalToolBudgetStopsFurtherCalls() async {
        let policy = AgentRunPolicy(maxToolCalls: 1)
        let ctx = context(nil, policy: policy)

        let first = await run(.listFiles, context: ctx)
        #expect(!first.text.hasPrefix("STOP"))

        let second = await run(.listFiles, context: ctx)
        #expect(!second.isError)
        #expect(second.text.hasPrefix("STOP"))
        #expect(second.text.contains("tool budget"))
    }

    @Test func perToolLimitStopsRepeatedReads() async {
        let policy = AgentRunPolicy(perTool: [.readFile: 1])
        let project = project([("app.js", "x")])
        let ctx = context(project, policy: policy)

        let first = await run(.readFile, ["path": "app.js"], context: ctx)
        #expect(!first.text.hasPrefix("STOP"))
        let second = await run(.readFile, ["path": "app.js"], context: ctx)
        #expect(second.text.hasPrefix("STOP"))
    }

    @Test func exhaustedOutputBudgetStopsReads() async {
        let policy = AgentRunPolicy(
            minOutputCharacters: 100, maxOutputCharacters: 100)
        let project = project([("app.js", numberedLines(200))])
        let outcome = await run(
            .readFile, ["path": "app.js"],
            context: context(project, policy: policy))

        #expect(!outcome.isError)
        #expect(outcome.text.hasPrefix("STOP"))
        #expect(outcome.text.contains("output limit"))
    }

    @Test func aStoppedReadDoesNotUnlockWriting() async {
        let policy = AgentRunPolicy(
            minOutputCharacters: 100, maxOutputCharacters: 100)
        let project = project([("app.js", numberedLines(200))])
        let ctx = context(project, policy: policy)

        let read = await run(.readFile, ["path": "app.js"], context: ctx)
        #expect(read.text.hasPrefix("STOP"))

        let write = await run(
            .writeFile, ["path": "app.js", "content": "x"],
            context: ctx)
        #expect(write.text.contains("has not been read"))
    }

    @Test func aPastTheEndReadDoesNotUnlockWriting() async {
        let project = project([("app.js", "line\n")])
        let ctx = context(project)

        let read = await run(
            .readFile, ["path": "app.js", "start_line": 500],
            context: ctx)
        #expect(read.text.contains("past the end"))

        let write = await run(
            .writeFile, ["path": "app.js", "content": "x"],
            context: ctx)
        #expect(write.text.contains("has not been read"))
    }

    @Test func writeFileReturnsStopWhenOutputBudgetIsExhausted() async {
        let policy = AgentRunPolicy(
            minOutputCharacters: 1, maxOutputCharacters: 1)
        let ctx = context(nil, policy: policy)
        #expect(ctx.consumeOutput(1))

        let outcome = await run(
            .writeFile,
            ["path": "index.html", "content": "<h1>x</h1>"],
            context: ctx)

        #expect(!outcome.isError)
        #expect(outcome.text.hasPrefix("STOP"))
    }

    @Test func patchFileReturnsStopWhenOutputBudgetIsExhausted() async {
        let policy = AgentRunPolicy(
            minOutputCharacters: 1, maxOutputCharacters: 1)
        let ctx = context(project([("app.js", "a")]), policy: policy)
        _ = try? ctx.read("app.js")
        #expect(ctx.consumeOutput(1))

        let outcome = await run(
            .patchFile,
            ["path": "app.js", "old": "a", "new": "b"],
            context: ctx)

        #expect(!outcome.isError)
        #expect(outcome.text.hasPrefix("STOP"))
    }

    // MARK: - Helpers

    private func run(
        _ name: AgentFileToolName,
        _ arguments: [String: any Sendable] = [:],
        context: AgentRunContext
    ) async -> AgentToolOutcome {
        await AgentFileToolSet().execute(
            ToolCall(function: .init(name: name.rawValue, arguments: arguments)),
            context: context)
    }

    private func context(
        _ project: MiniAppProject?,
        policy: AgentRunPolicy = .standard
    ) -> AgentRunContext {
        AgentRunContext(
            project: project,
            policy: policy,
            contextTokens: 8_192)
    }

    private func project(_ files: [(String, String)]) -> MiniAppProject {
        MiniAppProject(
            files: files.compactMap { file in
                MiniAppFile(path: file.0, content: file.1)
            })
    }

    private func numberedLines(_ count: Int) -> String {
        (1...count).map { "line \($0)" }.joined(separator: "\n")
    }
}
