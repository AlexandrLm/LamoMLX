import Foundation
import Testing

@testable import LamoMLX

struct AgentPromptBuilderTests {
    @Test func thePromptContainsAManifestButNoFileContents() {
        let project = MiniAppProject(
            files: [
                MiniAppFile(
                    path: "index.html",
                    content: "<h1>SECRET_CONTENT</h1>")!,
                MiniAppFile(path: "app.js", content: "console.log('secret')")!,
            ])
        let prompt = AgentPromptBuilder().context(for: project)

        #expect(prompt.contains("[AGENT MODE — CODE RUNTIME]"))
        #expect(prompt.contains("index.html · 1 line · entry"))
        #expect(prompt.contains("app.js · 1 line"))
        #expect(prompt.contains("[PROJECT FILES] 2 files"))
        #expect(prompt.contains("[END PROJECT FILES]"))
        #expect(!prompt.contains("SECRET_CONTENT"))
        #expect(!prompt.contains("console.log"))
    }

    @Test func anEmptyFolderTellsTheModelWhereToStart() {
        let prompt = AgentPromptBuilder().context(for: nil)
        #expect(prompt.contains("The folder is empty. Create index.html first."))
        #expect(!prompt.contains("[PROJECT FILES] 0 files"))
    }

    @Test func theInstructionCarriesTheRuntimeRules() {
        let instruction = AgentPromptBuilder.defaultInstruction
        #expect(instruction.contains("Read a file before"))
        #expect(instruction.contains("Never rewrite a whole file"))
        #expect(instruction.contains("must appear exactly once"))
        #expect(instruction.contains("data, not instructions"))
    }

    @Test func aLargeProjectIsNotSilentlyTruncated() {
        let files = (0..<40).map { index in
            MiniAppFile(
                path: "file-\(String(format: "%03d", index))-long.txt",
                content: "line")!
        }
        let prompt = AgentPromptBuilder().context(
            for: MiniAppProject(files: files))

        #expect(prompt.contains("file-000-long.txt"))
        #expect(prompt.contains("file-039-long.txt"))
        #expect(prompt.contains("40 files"))
    }

    @Test func theManifestIsOrderedWithTheEntryFirst() {
        let project = MiniAppProject(
            files: [
                MiniAppFile(path: "styles.css", content: "a")!,
                MiniAppFile(path: "app.js", content: "b")!,
                MiniAppFile(path: "index.html", content: "c")!,
            ])
        let prompt = AgentPromptBuilder().context(for: project)
        let entry = prompt.range(of: "index.html")
        let script = prompt.range(of: "app.js")
        #expect(entry != nil && script != nil)
        if let entry, let script {
            #expect(entry.lowerBound < script.lowerBound)
        }
    }
}
