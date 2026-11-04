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

    /// A stable lexical overlap for MMR when no vectors are available.
    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let left = Set(lhs.split(separator: " ").filter { $0.count > 1 })
        let right = Set(rhs.split(separator: " ").filter { $0.count > 1 })
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        let intersection = left.intersection(right).count
        let union = left.union(right).count
        return union == 0 ? 0 : Double(intersection) / Double(union)
    }
}

/// Cheap gate before embedding or SQL. Only visible user text goes through it;
/// tool output is never a retrieval query.
nonisolated enum MemoryQueryAnalyzer {
    private static let skipPhrases: Set<String> = [
        "да", "нет", "ок", "окей", "стоп", "продолжай", "привет", "спасибо",
        "yes", "no", "ok", "okay", "stop", "continue", "hi", "hello", "thanks",
    ]

    private static let memoryQuestionPhrases = [
        "что мы обсуждали", "о чем говорили", "о чём говорили",
        "что я говорил", "что я рассказывал", "в прошлый раз",
        "напомни", "помнишь", "раньше говорили", "вчера обсуждали",
        "what did we discuss", "what did i say", "last time", "remember when",
    ]

    static func isMemoryQuestion(_ text: String) -> Bool {
        let lower = text.lowercased()
        return memoryQuestionPhrases.contains { lower.contains($0) }
    }

    static func shouldSearch(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return false }
        guard trimmed.split(whereSeparator: \.isWhitespace).count > 0 else { return false }
        let normalized = MemoryTextNormalizer.normalize(trimmed)
        guard !normalized.isEmpty else { return false }
        return !skipPhrases.contains(normalized)
    }
}

/// Deterministic parser for the commands the plan makes available before
/// automatic extraction. It never lets the model decide to delete memory.
nonisolated enum MemoryCommand: Equatable, Sendable {
    case remember(text: String)
    case forget(query: String)
    case recallProfile
    case clearAll
}

nonisolated enum MemoryCommandParser {
    static func parse(_ text: String) -> MemoryCommand? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        for prefix in ["запомни, что ", "запомни что ", "запомни: ", "запомни ", "remember that ", "remember: ", "remember "] {
            if lower.hasPrefix(prefix) {
                let value = String(trimmed.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : .remember(text: value)
            }
        }
        for prefix in ["забудь ", "забудь: ", "forget ", "forget: "] {
            if lower.hasPrefix(prefix) {
                let value = String(trimmed.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : .forget(query: value)
            }
        }
        if lower.contains("что ты помнишь обо мне") || lower.contains("what do you remember about me") {
            return .recallProfile
        }
        if lower == "очисти память" || lower == "clear memory" {
            return .clearAll
        }
        return nil
    }
}
