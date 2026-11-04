import Foundation

/// Keeps the expensive part of Markdown parsing out of the streaming path.
///
/// Model output only ever grows, so everything before the last blank line that
/// is not inside a fenced code block can be parsed once. Each update reparses
/// only the live tail and reuses the blocks that came before it.
@MainActor
final class MarkdownParseCache {
    private struct Line {
        let raw: String
        let trimmed: String
        let end: String.Index
    }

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
        stableEndOffset = newSource.distance(from: newSource.startIndex, to: stableEnd)
        blocks = MarkdownParser.parse(String(newSource[stableStart..<stableEnd]))

        let tail = MarkdownParser.parse(
            String(newSource[stableEnd...]), startingAt: blocks.count)
        blocks.append(contentsOf: tail)
        tailCount = tail.count
    }

    /// Offset just past the last blank line that is outside a code fence and
    /// cannot change the meaning of what follows.
    ///
    /// Plain paragraphs, headings, tables and quotes end at a blank line, so
    /// cutting there is safe. A loose list does not: another item of the same
    /// kind after the blank line still belongs to the same list. The same is
    /// true for a trailing blank line while the model is still writing list
    /// items, which is why an open list keeps everything after it in the tail.
    private static func stableEnd(in text: String, from start: String.Index) -> String.Index {
        var lines: [Line] = []
        var cursor = start

        while cursor < text.endIndex {
            let newline = text[cursor...].firstIndex(of: "\n")
            let end = newline ?? text.endIndex
            let raw = String(text[cursor..<end])
            lines.append(
                Line(
                    raw: raw,
                    trimmed: raw.trimmingCharacters(in: .whitespaces),
                    end: end
                )
            )
            cursor = end == text.endIndex ? text.endIndex : text.index(after: end)
        }

        var candidate = start
        var openFence: String?
        var previous: Line?
        var pendingBlank: String.Index?

        for line in lines {
            if let fence = openFence {
                // Only the same marker, at least as long, closes the block.
                if MarkdownParser.isFenceClosing(line.trimmed, fence: fence) {
                    openFence = nil
                }
                previous = line
                continue
            }

            if let fence = MarkdownParser.fenceOpening(line.trimmed) {
                openFence = fence
                previous = line
                continue
            }

            if line.trimmed.isEmpty {
                pendingBlank = line.end == text.endIndex
                    ? line.end
                    : text.index(after: line.end)
                continue
            }

            if let blank = pendingBlank {
                if let previous,
                    !MarkdownParser.continuesAcrossBlankLine(
                        previous: previous.trimmed,
                        previousRaw: previous.raw,
                        next: line.trimmed
                    )
                {
                    candidate = blank
                }
                pendingBlank = nil
            }

            previous = line
        }

        // A trailing blank line is safe after ordinary blocks, but not after a
        // list item that may still receive siblings.
        if let blank = pendingBlank, let previous,
            !MarkdownParser.endsOpenList(
                previous: previous.trimmed,
                previousRaw: previous.raw
            )
        {
            candidate = blank
        }

        return candidate
    }
}
