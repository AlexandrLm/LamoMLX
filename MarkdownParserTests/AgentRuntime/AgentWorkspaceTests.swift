import Foundation
import Testing

@testable import LamoMLX

struct AgentWorkspaceTests {
    @Test func projectContentsBecomeStagingFiles() throws {
        let workspace = AgentWorkspace(
            project: project([
                ("app.js", "console.log(1)"),
                ("index.html", "<h1>Hi</h1>"),
            ]))

        let script = try workspace.read("app.js")
        #expect(script == "console.log(1)")
        #expect(
            workspace.snapshot() == [
                "app.js": "console.log(1)",
                "index.html": "<h1>Hi</h1>",
            ])

        let manifest = workspace.manifest()
        #expect(manifest.map(\.path) == ["index.html", "app.js"])
        let entry = try #require(manifest.first)
        let other = try #require(manifest.dropFirst().first)
        #expect(entry.isEntry)
        #expect(entry.lineCount == 1)
        #expect(!other.isEntry)
    }

    @Test func emptyProjectHasAnEmptyManifest() {
        let workspace = AgentWorkspace(project: nil)
        #expect(workspace.manifest().isEmpty)
        #expect(workspace.snapshot().isEmpty)
        #expect(workspace.totalBytes == 0)
    }

    @Test func pathsCannotEscapeTheFolder() {
        let invalid = [
            "../secret.js",
            "//etc/passwd",
            "a//b.js",
            "a\\b.js",
            "a/../b.js",
            "./../app.js",
            "bad\0.js",
            String(repeating: "a", count: 161) + ".js",
        ]
        for path in invalid {
            #expect(
                AgentWorkspace.validatedPath(path) == nil,
                "accepted: \(path)")
        }

        #expect(AgentWorkspace.validatedPath("js/app.js") == "js/app.js")
        #expect(AgentWorkspace.validatedPath("./app.js") == "app.js")
        #expect(AgentWorkspace.validatedPath("  app.js  ") == "app.js")
        // The root of the virtual folder, not of the disk.
        #expect(AgentWorkspace.validatedPath("/app.js") == "app.js")
    }

    @Test func fileSizeLimitIsSixtyFourKilobytes() throws {
        var workspace = AgentWorkspace(project: nil)
        let atLimit = String(repeating: "a", count: 65_536)
        try workspace.write("exact.txt", content: atLimit)
        let stored = try workspace.read("exact.txt")
        #expect(stored == atLimit)

        #expect(throws: AgentRuntimeError.self) {
            try workspace.write(
                "big.txt", content: atLimit + "a")
        }
        #expect(stored.count == 65_536)
    }

    @Test func projectFileCountIsCappedAtThirtyTwo() throws {
        var workspace = AgentWorkspace(project: nil)
        let names = (0..<32).map { index -> String in
            let characters = Array("abcdefghijklmnopqrstuvwxyz0123456789")
            let character = String(characters[index])
            return String(repeating: character, count: 3) + ".txt"
        }
        for name in names {
            try workspace.write(name, content: "x")
        }
        #expect(workspace.snapshot().count == 32)

        #expect(throws: AgentRuntimeError.self) {
            try workspace.write("fresh.txt", content: "x")
        }
    }

    @Test func projectBytesAreCappedAtFiveHundredTwelveKilobytes() throws {
        var workspace = AgentWorkspace(project: nil)
        let content = String(repeating: "a", count: 60_000)
        for index in 0..<8 {
            try workspace.write("chunk-\(index)-long.txt", content: content)
        }

        #expect(throws: AgentRuntimeError.self) {
            try workspace.write("overflow-long.txt", content: content)
        }
    }

    @Test func binaryAndUnsupportedFilesAreRejected() {
        var workspace = AgentWorkspace(project: nil)
        #expect(throws: AgentRuntimeError.self) {
            try workspace.write("app.js", content: "a\0b")
        }
        #expect(throws: AgentRuntimeError.self) {
            try workspace.write("app.wasm", content: "text")
        }
        #expect(throws: AgentRuntimeError.self) {
            try workspace.write("README", content: "text")
        }
        try? workspace.write("data.json", content: "{}")
        #expect((try? workspace.read("data.json")) == "{}")
    }

    @Test func writeReadAndPatchKeepTheStagingCopyConsistent() throws {
        var workspace = AgentWorkspace(project: nil)
        try workspace.write("js/app.js", content: "let a = 1\nlet b = 2\n")
        let created = try workspace.read("js/app.js")
        #expect(created == "let a = 1\nlet b = 2\n")

        try workspace.patch("js/app.js", old: "let a = 1", new: "let a = 10")
        let patched = try workspace.read("js/app.js")
        #expect(patched == "let a = 10\nlet b = 2\n")

        #expect(throws: AgentRuntimeError.self) {
            try workspace.patch("js/app.js", old: "missing", new: "x")
        }
        #expect(throws: AgentRuntimeError.self) {
            try workspace.patch("js/app.js", old: "let", new: "const")
        }
    }

    @Test func patchCanDeleteAFragment() throws {
        var workspace = AgentWorkspace(
            project: project([("app.js", "alpha\nbeta\ngamma\n")]))
        try workspace.patch("app.js", old: "beta\n", new: "")
        let updated = try workspace.read("app.js")
        #expect(updated == "alpha\ngamma\n")
    }

    @Test func searchFindsLinesAndHonoursThePrefix() {
        let workspace = AgentWorkspace(
            project: project([
                ("app.js", "const button = 1\nconst label = 2\n"),
                ("js/util.js", "const button = 3\n"),
                ("styles.css", ".button { color: red }\n"),
            ]))

        let all = workspace.search("button")
        #expect(all.map(\.path) == ["app.js", "js/util.js", "styles.css"])
        #expect(all.first?.line == 1)
        #expect(all.first?.text == "const button = 1")

        let prefixed = workspace.search("button", prefix: "js")
        #expect(prefixed.map(\.path) == ["js/util.js"])
        #expect(workspace.search("button", prefix: "js/").map(\.path) == ["js/util.js"])
        #expect(workspace.search("button", prefix: ".").count == 3)
        #expect(workspace.search("button", prefix: "../").isEmpty)
    }

    @Test func typoSuggestionsMatchExistingPaths() {
        let workspace = AgentWorkspace(
            project: project([
                ("index.html", "<h1></h1>"),
                ("app.js", "x"),
            ]))
        #expect(workspace.suggestion(for: "app.jss") == "app.js")
        #expect(workspace.suggestion(for: "APP.JS") == "app.js")
        #expect(workspace.suggestion(for: "js/app.js") == "app.js")
        #expect(workspace.suggestion(for: "completely-different.js") == nil)
    }

    @Test func onlyMisspelledNamesAreLookalikes() {
        let workspace = AgentWorkspace(
            project: project([
                ("index.html", "<h1></h1>"), ("styles.css", "x"), ("ui.js", "x"),
                ("level1.js", "x"),
            ]))
        #expect(workspace.lookalike(of: "style.css") == "styles.css")
        #expect(workspace.lookalike(of: "db.js") == nil)
        #expect(workspace.lookalike(of: "level2.js") == nil)
        #expect(workspace.lookalike(of: "styles.js") == nil)
        #expect(workspace.lookalike(of: "css/style.css") == nil)
    }

    @Test func pathsIgnoreTheCaseOfLetters() throws {
        var workspace = AgentWorkspace(project: project([("App.js", "old")]))
        try workspace.write("app.js", content: "new")
        #expect(workspace.snapshot() == ["App.js": "new"])
    }

    @Test func theOnlyPageCannotBeDeleted() throws {
        var workspace = AgentWorkspace(
            project: project([("index.html", "<h1></h1>"), ("app.js", "x")]))
        try workspace.delete("app.js")
        #expect(workspace.snapshot().keys.sorted() == ["index.html"])
        #expect(throws: AgentRuntimeError.lastPage("index.html")) {
            try workspace.delete("index.html")
        }
    }

    @Test func manifestAlwaysListsEveryFileIncludingLargeProjects() {
        let files = (0..<40).map { index in
            ("file-\(String(format: "%03d", index))-long.txt", "line")
        }
        let workspace = AgentWorkspace(project: project(files))
        #expect(workspace.manifest().count == 40)
        #expect(workspace.manifest().first?.path == "file-000-long.txt")
    }

    @Test func lineCountingHandlesTrailingNewlinesAndEmptyFiles() {
        #expect(AgentFileEntry.lineCount(in: "") == 0)
        #expect(AgentFileEntry.lineCount(in: "a") == 1)
        #expect(AgentFileEntry.lineCount(in: "a\n") == 1)
        #expect(AgentFileEntry.lineCount(in: "a\nb\n") == 2)
        #expect(AgentFileEntry.lineCount(in: "a\r\nb\r\n") == 2)
    }

    @Test func humanSizeUsesBytesThenKilobytes() {
        #expect(AgentFileEntry.humanSize(512) == "512 B")
        #expect(AgentFileEntry.humanSize(1_024) == "1.0 KB")
        #expect(AgentFileEntry.humanSize(18_842) == "18.4 KB")
    }

    // MARK: - Helpers

    private func project(_ files: [(String, String)]) -> MiniAppProject {
        MiniAppProject(
            files: files.compactMap { file in
                MiniAppFile(path: file.0, content: file.1)
            })
    }
}
