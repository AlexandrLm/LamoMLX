import Foundation

nonisolated struct AgentSearchHit: Equatable, Sendable {
    let path: String
    let line: Int
    let text: String

    var displayLine: String {
        "\(path):\(line)| \(text)"
    }
}

/// Substring search and glob matching over the staging folder. Both are pure
/// functions so the tool layer stays easy to test.
nonisolated enum AgentTextSearch {
    static func search(
        files: [String: String],
        query: String,
        prefix: String? = nil,
        limit: Int = 40,
        lineCharacterLimit: Int = 200
    ) -> [AgentSearchHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        guard limit > 0 else { return [] }

        var hits: [AgentSearchHit] = []
        for path in files.keys.sorted() {
            if let prefix, !prefix.isEmpty,
                path != prefix, !path.hasPrefix(prefix + "/")
            {
                continue
            }

            for (index, line) in AgentFileEntry.lines(in: files[path] ?? "").enumerated() {
                guard
                    line.range(
                        of: needle,
                        options: [.caseInsensitive, .diacriticInsensitive]
                    ) != nil
                else { continue }

                var text = line
                if text.count > lineCharacterLimit {
                    text = String(text.prefix(lineCharacterLimit)) + "…"
                }
                hits.append(
                    AgentSearchHit(path: path, line: index + 1, text: text))
                if hits.count >= limit { return hits }
            }
        }
        return hits
    }

    /// Supports `*` (within one path component), `**` (across components) and
    /// `?`. A pattern without a slash is matched against the file name as well
    /// as the full path, so `*.js` finds nested scripts.
    static func matchesGlob(_ path: String, pattern rawPattern: String) -> Bool {
        let pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return true }

        let expression = regularExpression(for: pattern)
        if pattern.contains("/") {
            return path.range(of: expression, options: .regularExpression) != nil
        }

        let name = (path as NSString).lastPathComponent
        return name.range(of: expression, options: .regularExpression) != nil
            || path.range(of: expression, options: .regularExpression) != nil
    }

    /// Small, allocation-light Levenshtein distance used for typo suggestions.
    static func levenshteinDistance(_ lhs: String, _ rhs: String) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        guard !left.isEmpty else { return right.count }
        guard !right.isEmpty else { return left.count }

        var previous = Array(0...right.count)
        var current = [Int](repeating: 0, count: right.count + 1)

        for i in 1...left.count {
            current[0] = i
            for j in 1...right.count {
                let cost = left[i - 1] == right[j - 1] ? 0 : 1
                current[j] = min(
                    previous[j] + 1,
                    current[j - 1] + 1,
                    previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[right.count]
    }

    private static func regularExpression(for pattern: String) -> String {
        var result = "^"
        var index = pattern.startIndex

        while index < pattern.endIndex {
            let character = pattern[index]
            switch character {
            case "*":
                let next = pattern.index(after: index)
                if next < pattern.endIndex, pattern[next] == "*" {
                    let after = pattern.index(after: next)
                    if after < pattern.endIndex, pattern[after] == "/" {
                        // `**/` also matches zero directories.
                        result += "(?:.*/)?"
                        index = pattern.index(after: after)
                    } else {
                        result += ".*"
                        index = after
                    }
                } else {
                    result += "[^/]*"
                    index = next
                }
            case "?":
                result += "[^/]"
                index = pattern.index(after: index)
            default:
                result += NSRegularExpression.escapedPattern(
                    for: String(character))
                index = pattern.index(after: index)
            }
        }

        return result + "$"
    }
}
