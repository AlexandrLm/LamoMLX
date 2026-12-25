import Foundation

/// Finds the fragment a model wants to replace.
///
/// A small model rarely copies code byte for byte: it keeps the line numbers
/// `read_file` printed, drops trailing spaces, changes the indentation or
/// escapes line breaks twice. The exact text is tried first; every looser step
/// is taken only when the one before found nothing, and only a single match is
/// ever replaced.
nonisolated enum AgentPatchMatcher {
    enum Failure: Error, Equatable {
        /// `nearLine` is the 1-based line where the first recognizable line of
        /// the fragment was found, if any.
        case notFound(nearLine: Int?)
        case ambiguous(lines: [Int])
    }

    /// The whole text of the file after the replacement.
    static func replacing(
        _ old: String, with new: String, in content: String
    ) -> Result<String, Failure> {
        // The app shows and edits files with \n; a stray \r would only make
        // every later comparison fail.
        let content = unixLines(content)
        var candidates = [(old: unixLines(old), new: unixLines(new))]

        if let old = withoutLineNumbers(candidates[0].old) {
            candidates.append(
                (old, withoutLineNumbers(candidates[0].new) ?? candidates[0].new))
        }
        if !candidates[0].old.contains("\n"), candidates[0].old.contains("\\n") {
            candidates.append((unescaped(candidates[0].old), unescaped(candidates[0].new)))
        }

        for candidate in candidates {
            let found = ranges(of: candidate.old, in: content)
            if found.count == 1 {
                return .success(content.replacingCharacters(in: found[0], with: candidate.new))
            }
            if found.count > 1 {
                return .failure(.ambiguous(lines: found.map { line(of: $0.lowerBound, in: content) }))
            }
        }

        for candidate in candidates {
            for comparison in [Comparison.trailingSpace, .indentation] {
                switch replacingLines(candidate.old, with: candidate.new, in: content, comparison) {
                case .success(let text): return .success(text)
                case .failure(.ambiguous(let lines)): return .failure(.ambiguous(lines: lines))
                case .failure(.notFound): continue
                }
            }
        }
        return .failure(.notFound(nearLine: nearestLine(to: candidates.map(\.old), in: content)))
    }

    // MARK: - Whole lines

    private enum Comparison {
        case trailingSpace
        case indentation

        func key(_ line: String) -> String {
            switch self {
            case .trailingSpace: String(line.reversed().drop(while: \.isWhitespace).reversed())
            case .indentation: line.trimmingCharacters(in: .whitespaces)
            }
        }
    }

    private static func replacingLines(
        _ old: String, with new: String, in content: String, _ comparison: Comparison
    ) -> Result<String, Failure> {
        let oldLines = withoutBlankEdges(old.components(separatedBy: "\n"))
        guard !oldLines.isEmpty else { return .failure(.notFound(nearLine: nil)) }

        var lines = content.components(separatedBy: "\n")
        guard lines.count >= oldLines.count else { return .failure(.notFound(nearLine: nil)) }

        let wanted = oldLines.map(comparison.key)
        let keys = lines.map(comparison.key)
        let starts = (0...(lines.count - wanted.count)).filter { start in
            wanted.indices.allSatisfy { keys[start + $0] == wanted[$0] }
        }
        guard let start = starts.first else { return .failure(.notFound(nearLine: nil)) }
        guard starts.count == 1 else { return .failure(.ambiguous(lines: starts.map { $0 + 1 })) }

        // An empty replacement deletes the lines instead of leaving a blank one.
        var newLines = new.isEmpty ? [] : withoutBlankEdges(new.components(separatedBy: "\n"))
        if comparison == .indentation {
            newLines = reindented(
                newLines, from: indentation(of: oldLines[0]), to: indentation(of: lines[start]))
        }
        lines.replaceSubrange(start..<(start + wanted.count), with: newLines)
        return .success(lines.joined(separator: "\n"))
    }

    /// Moves a block written at another depth to where the file has it.
    private static func reindented(
        _ lines: [String], from old: String, to actual: String
    ) -> [String] {
        guard old != actual else { return lines }
        return lines.map { line in
            guard !line.allSatisfy(\.isWhitespace) else { return line }
            if line.hasPrefix(old) { return actual + line.dropFirst(old.count) }
            return actual + line.drop(while: \.isWhitespace)
        }
    }

    private static func indentation(of line: String) -> String {
        String(line.prefix(while: { $0 == " " || $0 == "\t" }))
    }

    private static func withoutBlankEdges(_ lines: [String]) -> [String] {
        let isBlank: (String) -> Bool = { $0.allSatisfy(\.isWhitespace) }
        guard let first = lines.firstIndex(where: { !isBlank($0) }),
            let last = lines.lastIndex(where: { !isBlank($0) })
        else { return [] }
        return Array(lines[first...last])
    }

    // MARK: - Repairs

    static func unixLines(_ text: String) -> String {
        guard text.contains("\r") || text.contains("\r\n") else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// `12| let x = 1` → `let x = 1`, when every line that has text carries a
    /// number. Nil when the text was not copied from a numbered listing.
    static func withoutLineNumbers(_ text: String) -> String? {
        var stripped: [String] = []
        var numbered = false
        for line in text.components(separatedBy: "\n") {
            if line.allSatisfy(\.isWhitespace) {
                stripped.append(line)
                continue
            }
            let body = line.drop(while: { $0 == " " })
            let digits = body.prefix(while: { $0.isASCII && $0.isNumber })
            let rest = body.dropFirst(digits.count)
            guard !digits.isEmpty, rest.first == "|" else { return nil }
            let code = rest.dropFirst()
            stripped.append(String(code.first == " " ? code.dropFirst() : code))
            numbered = true
        }
        return numbered ? stripped.joined(separator: "\n") : nil
    }

    /// Undoes one extra level of JSON escaping.
    static func unescaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\t", with: "\t")
            .replacingOccurrences(of: "\\\"", with: "\"")
    }

    // MARK: - Search

    private static func ranges(of needle: String, in text: String) -> [Range<String.Index>] {
        guard !needle.isEmpty else { return [] }
        var result: [Range<String.Index>] = []
        var start = text.startIndex
        while let found = text.range(of: needle, options: .literal, range: start..<text.endIndex) {
            result.append(found)
            start = found.upperBound
        }
        return result
    }

    private static func line(of index: String.Index, in text: String) -> Int {
        text[..<index].reduce(into: 1) { count, character in
            if character == "\n" { count += 1 }
        }
    }

    private static func nearestLine(to fragments: [String], in content: String) -> Int? {
        let keys = content.components(separatedBy: "\n").map(Comparison.indentation.key)
        for fragment in fragments {
            for line in fragment.components(separatedBy: "\n") {
                let key = Comparison.indentation.key(line)
                // A lone brace is everywhere and points nowhere.
                guard key.count >= 6 else { continue }
                if let index = keys.firstIndex(of: key) { return index + 1 }
            }
        }
        return nil
    }
}
