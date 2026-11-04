import Foundation

/// Keeps the expensive part of Markdown parsing out of the streaming path.
///
/// Model output only ever grows, so everything before the last blank line that
/// is not inside a fenced code block can be parsed once. Each update reparses
/// only the live tail and reuses the blocks that came before it.
@MainActor
final class MarkdownParseCache {
    private var source = ""
    private var stableEndOffset = 0
    private var blocks: [MarkdownBlock] = []
    private var tailCount = 0

    func blocks(for newSource: String) -> [MarkdownBlock] {
        if newSource == source {
            return blocks
        }

        if newSource.hasPrefix(source) {
            let stableStart = newSource.index(
                newSource.startIndex, offsetBy: stableEndOffset)
            let newEnd = Self.stableEnd(in: newSource, from: stableStart)
            let newOffset = newSource.distance(from: newSource.startIndex, to: newEnd)

            // Drop the previous live tail; stable content never changes.
            blocks.removeLast(tailCount)
            tailCount = 0

            if newOffset > stableEndOffset {
                blocks.append(
                    contentsOf: MarkdownParser.parse(
                        String(newSource[stableStart..<newEnd]),
                        startingAt: blocks.count
                    )
                )
                stableEndOffset = newOffset
            }

            let tailStart = newSource.index(
                newSource.startIndex, offsetBy: stableEndOffset)
            let tail = MarkdownParser.parse(
                String(newSource[tailStart...]), startingAt: blocks.count)
            blocks.append(contentsOf: tail)
            tailCount = tail.count
        } else {
            reset(to: newSource)
        }

        source = newSource
        return blocks
    }

    private func reset(to newSource: String) {
        let stableStart = newSource.startIndex
        let stableEnd = Self.stableEnd(in: newSource, from: stableStart)
        stableEndOffset = newSource.distance(from: stableStart, to: stableEnd)
        blocks = MarkdownParser.parse(String(newSource[stableStart..<stableEnd]))

        let tail = MarkdownParser.parse(
            String(newSource[stableEnd...]), startingAt: blocks.count)
        blocks.append(contentsOf: tail)
        tailCount = tail.count
    }

    /// Offset just past the last blank line that is outside a code fence.
    /// Blank lines always end paragraphs, lists and quotes in this parser, so
    /// cutting there cannot change the interpretation of either side.
    private static func stableEnd(in text: String, from start: String.Index) -> String.Index {
        var index = start
        var lineStart = start
        var openFence: String?
        var candidate = start

        while index < text.endIndex {
            guard text[index] == "\n" else {
                index = text.index(after: index)
                continue
            }

            let line = text[lineStart..<index].trimmingCharacters(in: .whitespaces)
            if let fence = openFence {
                // Only the same marker, at least as long, closes the block.
                if MarkdownParser.isFenceClosing(line, fence: fence) {
                    openFence = nil
                }
            } else if let fence = MarkdownParser.fenceOpening(line) {
                openFence = fence
            } else if line.isEmpty {
                candidate = text.index(after: index)
            }

            index = text.index(after: index)
            lineStart = index
        }

        return candidate
    }
}
