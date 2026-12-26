import Testing

@testable import LamoMLX

struct AgentAnswerFilterTests {
    @Test(arguments: [
        ("Так:\n```js\nlet count = 0;\nsave();\n```", true),
        ("Вот кнопка:\n```js\n  let count = 0;\n```", false),
        ("Вызов `save()` не нужен.", false),
        ("```html\n<button>−1</button>", true),
    ])
    func newCodeInAnAnswerIsNoticed(answer: String, isNew: Bool) throws {
        let project = MiniAppProject(
            files: [try #require(MiniAppFile(path: "app.js", content: "let count = 0;\n"))])
        #expect(AgentRunResult.printsNewCode(in: answer, for: project) == isNew)
    }

    @Test(arguments: [
        ("Кнопка «Очистить» добавлена.", true), ("Файл index.html обновлен.", true),
        ("Done: the color is pink.", true), ("В проекте один файл: index.html.", false),
        ("Кнопка считает нажатия.", false),
    ])
    func aClaimWithoutACallIsNoticed(answer: String, isClaim: Bool) {
        #expect(AgentRunResult.claimsChange(in: answer) == isClaim)
    }

    @Test func theMarksOfThePromptAreNotPartOfAFile() {
        let page = "<html>\n<p>[END]</p>\n</html>\n"
        #expect(WriteFileTool.repaired(page) == page)
        #expect(WriteFileTool.repaired("[FILE index.html]\n" + page + "[END index.html]\n") == page)
        #expect(WriteFileTool.repaired(page + "[END]") == page)
    }

    /// A small model may print the page instead of calling the tool.
    @Test func aPrintedPageIsSaved() async {
        let page = "<!doctype html>\n<html><body><h1>Вода</h1></body></html>"
        let context = AgentRunContext(project: nil, contextTokens: 8_192)
        context.beginWindow(tokens: 100)
        #expect(await context.adopt(printedIn: "Вот:\n```html\n\(page)\n```"))
        #expect(context.stagedProject.entryHTML?.content.contains("Вода") == true)

        let call = "```json\n{\"path\": \"index.html\", \"content\": \"<h1>Чай</h1>\\n\"}\n```"
        #expect(AgentRunResult.printedCall(in: call)?.content == "<h1>Чай</h1>\n")
        #expect(
            AgentRunResult.printedCall(
                in: "{\"name\": \"write_file\", \"arguments\": {\"path\": \"a.js\", \"content\": \"1\"}}")?
                .path == "a.js")
        #expect(AgentRunResult.printedCall(in: "body { color: red }") == nil)

        let other = AgentRunContext(project: nil, contextTokens: 8_192)
        other.beginWindow(tokens: 100)
        #expect(await other.adopt(printedIn: "Готово.") == false)
    }

    @Test func aRepeatedFileIsCutOff() {
        var filter = AgentAnswerFilter()
        var shown = ""
        var wasCut = false
        let answer =
            "Готово.\n\n```html\n" + String(repeating: "<p>x</p>\n", count: 30) + "```\nКонец."
        for character in answer {
            let (text, isListing) = filter.pass(String(character))
            shown += text
            if isListing {
                wasCut = true
                break
            }
        }
        #expect(wasCut)
        #expect(shown == "Готово.\n\n")
    }

    @Test(arguments: [
        "Вызов `save()` теперь в ``app.js``.",
        "Было:\n```js\nlet a = 1;\n```\nСтало:\n```js\nlet a = 2;\n```\nГотово.",
        "Не закрыт ```js\nlet a",
    ])
    func shortSnippetsStay(answer: String) {
        for size in [1, 3, 7] {
            var filter = AgentAnswerFilter()
            var shown = ""
            var rest = Substring(answer)
            while !rest.isEmpty {
                let (text, isListing) = filter.pass(String(rest.prefix(size)))
                #expect(!isListing)
                shown += text
                rest = rest.dropFirst(size)
            }
            #expect(shown + filter.finish() == answer)
        }
    }
}
