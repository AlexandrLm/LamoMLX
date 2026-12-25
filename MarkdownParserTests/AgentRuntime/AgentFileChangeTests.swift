import Testing

@testable import LamoMLX

struct AgentFileChangeTests {
    @Test func summarizesAddedAndModifiedFiles() throws {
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
        let modified = try #require(changes.first)
        let added = try #require(changes.dropFirst().first)
        #expect(modified.status == .modified)
        #expect(modified.addedLines == 1)
        #expect(modified.removedLines == 1)
        #expect(added.status == .added)
        #expect(added.addedLines == 1)
        #expect(added.removedLines == 0)
    }

    @Test func aDeletedFileCountsItsLines() {
        let result = AgentRunResult(baseline: ["old.js": "one\ntwo\n"], current: [:])
        #expect(
            result.changes() == [
                AgentFileChange(path: "old.js", addedLines: 0, removedLines: 2, status: .deleted)
            ])
    }

    @Test func aConflictIsLabelledAndKeepsProposedCounts() throws {
        let result = AgentRunResult(
            baseline: ["app.js": "old\n"],
            changed: ["app.js": "agent\n"])

        let changes = result.changes(conflicts: ["app.js"])

        #expect(changes.count == 1)
        let conflict = try #require(changes.first)
        #expect(conflict.status == .conflict)
        #expect(conflict.addedLines == 1)
        #expect(conflict.removedLines == 1)
    }
}
