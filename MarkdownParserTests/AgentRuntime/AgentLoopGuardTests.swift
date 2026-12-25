import Testing

@testable import LamoMLX

struct AgentLoopGuardTests {
    @Test(arguments: ["Готово. ", "a", "Файлы: index.html, app.js.\nНичего не меняю.\n\n"])
    func anEndlessAnswerIsNoticed(unit: String) {
        var guardian = AgentLoopGuard()
        let text = "Вот список файлов проекта.\n" + String(repeating: unit, count: 400)
        #expect(text.contains { guardian.isLooping(after: String($0)) })
    }

    @Test func ordinaryTextAndCodeAreNotLoops() {
        var guardian = AgentLoopGuard()
        let rows = (1...80).map { "<tr><td>\($0)</td><td>Строка \($0 * 7)</td></tr>\n" }.joined()
        let text = String(repeating: "-", count: 80) + "\n" + rows + "<br>\n<br>\n<br>\n"
        #expect(!text.contains { guardian.isLooping(after: String($0)) })
    }
}
