import Testing

@testable import LamoMLX

struct AgentFileChangeTests {
    @Test func summarizesAddedAndModifiedFiles() {
        let result = AgentRunResult(
            baseline: [
                "app.js": "one\ntwo\n",
                "index.html": "<h1>entry</h1>\n",
            ],
            changed: [
                "app.js": "one\nchanged\n",
                "styles.css": "body {}\n",
            ])

        let changes = result.changes()

        #expect(changes.map(\.path) == ["app.js", "styles.css"])
        #expect(changes[0].status == .modified)
        #expect(changes[0].addedLines == 1)
        #expect(changes[0].removedLines == 1)
        #expect(changes[1].status == .added)
        #expect(changes[1].addedLines == 1)
        #expect(changes[1].removedLines == 0)
    }

    @Test func aConflictIsLabelledAndKeepsProposedCounts() {
        let result = AgentRunResult(
            baseline: ["app.js": "old\n"],
            changed: ["app.js": "agent\n"])

        let changes = result.changes(conflicts: ["app.js"])

        #expect(changes.count == 1)
        #expect(changes[0].status == .conflict)
        #expect(changes[0].addedLines == 1)
        #expect(changes[0].removedLines == 1)
    }
}
