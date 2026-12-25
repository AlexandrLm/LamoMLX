import Foundation

/// Line diff of one file: the counts next to its name and the lines the
/// workspace shows.
nonisolated enum AgentLineDiff {
    struct Line: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case same
            case added
            case removed
            /// Unchanged lines left out between two edits.
            case gap(Int)
        }

        let id: Int
        let kind: Kind
        let text: String
        /// Number in the new file; in the old one for a removed line.
        let number: Int?
    }

    static func counts(from old: String, to new: String) -> (added: Int, removed: Int) {
        let difference = AgentFileEntry.lines(in: new).difference(from: AgentFileEntry.lines(in: old))
        return (difference.insertions.count, difference.removals.count)
    }

    /// The changed lines with `context` unchanged ones around each edit.
    static func lines(from old: String, to new: String, context: Int = 3) -> [Line] {
        let before = AgentFileEntry.lines(in: old)
        let after = AgentFileEntry.lines(in: new)
        let difference = after.difference(from: before)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }

        var rows: [(kind: Line.Kind, text: String, number: Int)] = []
        var oldIndex = 0
        var newIndex = 0
        while oldIndex < before.count || newIndex < after.count {
            if oldIndex < before.count, removed.contains(oldIndex) {
                rows.append((.removed, before[oldIndex], oldIndex + 1))
                oldIndex += 1
            } else if newIndex < after.count, inserted.contains(newIndex) {
                rows.append((.added, after[newIndex], newIndex + 1))
                newIndex += 1
            } else {
                rows.append((.same, after[newIndex], newIndex + 1))
                oldIndex += 1
                newIndex += 1
            }
        }

        var isShown = [Bool](repeating: false, count: rows.count)
        for index in rows.indices where rows[index].kind != .same {
            for near in max(0, index - context)...min(rows.count - 1, index + context) {
                isShown[near] = true
            }
        }

        var result: [Line] = []
        var hidden = 0
        func closeGap() {
            guard hidden > 0 else { return }
            result.append(Line(id: result.count, kind: .gap(hidden), text: "", number: nil))
            hidden = 0
        }
        for index in rows.indices {
            guard isShown[index] else {
                hidden += 1
                continue
            }
            closeGap()
            result.append(
                Line(
                    id: result.count, kind: rows[index].kind, text: rows[index].text,
                    number: rows[index].number))
        }
        closeGap()
        return result
    }
}
