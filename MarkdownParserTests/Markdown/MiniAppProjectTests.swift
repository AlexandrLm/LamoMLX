import Testing

@testable import LamoMLX

struct MiniAppProjectTests {
    @Test func pathTaggedFilesFormProjectAndOnlyOneFileChanges() throws {
        let first = """
            ```html path="index.html"
            <div id="app"></div>
            ```
            ```css path="styles.css"
            #app { color: red; }
            ```
            ```js path="app.js"
            document.querySelector("#app").textContent = "one";
            ```
            """

        let project = try #require(
            MiniAppProject.updated(from: first, existing: nil))
        #expect(project.files.count == 3)
        #expect(project.entryHTML?.path == "index.html")

        let second = """
            ```js path="app.js"
            document.querySelector("#app").textContent = "two";
            ```
            """
        let updated = try #require(
            MiniAppProject.updated(from: second, existing: project))

        #expect(updated.files.count == 3)
        #expect(updated.file(named: "app.js")?.content.contains("two") == true)
        #expect(updated.file(named: "styles.css") == project.file(named: "styles.css"))
        #expect(updated.file(named: "index.html") == project.file(named: "index.html"))
    }

    @Test func untaggedMultiFileAnswerBecomesProject() throws {
        let answer = """
            ```html
            <main>Hi</main>
            ```
            ```css
            main { color: red; }
            ```
            ```js
            console.log("hi");
            ```
            """

        let project = try #require(
            MiniAppProject.updated(from: answer, existing: nil))
        #expect(project.files.map(\.path) == ["index.html", "styles.css", "app.js"])
        #expect(project.page().contains("main { color: red; }"))
    }

    @Test func untaggedBlocksDoNotOverwriteExistingProject() throws {
        let project = try #require(
            MiniAppProject.updated(
                from: """
                    ```html path="index.html"
                    <main>Hi</main>
                    ```
                    """,
                existing: nil))

        let unchanged = MiniAppProject.updated(
            from: "```js\nconsole.log('example')\n```",
            existing: project)
        #expect(unchanged == project)
    }

    @Test func aPartiallyStreamedHtmlBlockCanBePreviewed() throws {
        let partial = """
            ```html path="index.html"
            <!DOCTYPE html>
            <html>
            <body><h1>Working
            """

        let project = try #require(
            MiniAppProject.updated(from: partial, existing: nil))

        #expect(project.isRunnable)
        #expect(project.file(named: "index.html")?.content.contains("Working") == true)
    }

    @Test func projectNeedsAnHTMLFile() {
        let answer = """
            ```js path="app.js"
            console.log("hi")
            ```
            """
        #expect(MiniAppProject.updated(from: answer, existing: nil) == nil)
    }

    @Test func filePathsStayInsideTheVirtualFolder() {
        #expect(MiniAppFile(path: "../secret.js", content: "") == nil)
        #expect(MiniAppFile(path: "/app.js", content: "")?.path == "app.js")
        #expect(MiniAppFile(path: "./src\\app.js", content: "")?.path == "src/app.js")
        #expect(MiniAppFile(path: "src/../app.js", content: "") == nil)
    }

    @Test func promptContextCarriesFilesAndEditRules() throws {
        let html = try #require(
            MiniAppFile(path: "index.html", content: "<main>Hi</main>"))
        let js = try #require(
            MiniAppFile(path: "app.js", content: "console.log('hi')"))
        let project = MiniAppProject(files: [html, js])

        let context = project.promptContext()
        #expect(context.contains("AGENT MODE"))
        #expect(context.contains("MINI-APP PROJECT"))
        #expect(context.contains("work autonomously"))
        #expect(context.contains("index.html"))
        #expect(context.contains("app.js"))
        #expect(context.contains("js path=\"app.js\""))
        #expect(context.contains("Do not repeat unchanged files"))
    }
}
