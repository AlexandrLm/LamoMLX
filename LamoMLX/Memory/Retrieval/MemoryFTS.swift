import Foundation

/// Builds a safe FTS5 MATCH expression. Every user token is quoted, so FTS
/// operators (`NEAR`, `*`, `-`, `:`) can never change the query shape.
nonisolated enum MemoryFTS {
    static func matchQuery(for text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let rawTokens = folded.split { character in
            !character.isLetter && !character.isNumber
        }
        var seen = Set<String>()
        var tokens: [String] = []
        for token in rawTokens {
            let value = String(token)
            guard value.count >= 2 || value.unicodeScalars.contains(where: { $0.value > 0x2E80 })
            else { continue }
            guard value.count <= 64, seen.insert(value).inserted else { continue }
            tokens.append(value)
            if tokens.count == 12 { break }
        }
        guard !tokens.isEmpty else { return "" }
        return tokens.map { token in
            let escaped = token.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\"*"
        }.joined(separator: " OR ")
    }
}
