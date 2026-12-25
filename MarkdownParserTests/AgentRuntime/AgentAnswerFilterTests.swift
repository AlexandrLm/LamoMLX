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
