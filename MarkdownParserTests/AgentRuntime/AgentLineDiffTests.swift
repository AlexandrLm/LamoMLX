import Testing

@testable import LamoMLX

struct AgentLineDiffTests {
    @Test func anEditIsShownWithItsSurroundings() {
        let old = (1...20).map { "line \($0)" }.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "line 10\n", with: "changed\nadded\n")
        let lines = AgentLineDiff.lines(from: old, to: new, context: 1)

        #expect(lines.map(\.kind) == [.gap(8), .same, .removed, .added, .added, .same, .gap(9)])
        #expect(lines.map(\.number) == [nil, 9, 10, 10, 11, 12, nil])
        #expect(AgentLineDiff.counts(from: old, to: new) == (2, 1))
    }

    @Test func aNewFileIsAllAdditions() {
        let lines = AgentLineDiff.lines(from: "", to: "a\nb\n")
        #expect(lines.map(\.kind) == [.added, .added])
        #expect(AgentLineDiff.lines(from: "a", to: "a").map(\.kind) == [.gap(1)])
    }
}
