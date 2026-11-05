import Foundation

nonisolated enum MemoryExtraction {
    static let version = 1
    static let maxLines = 5
    static let maxTokens = 256
    static let maxTranscriptCharacters = 6_000

    static let systemPrompt = """
        You extract information worth remembering across conversations: durable facts,
        preferences, projects, decisions, plans and important events.
        Do not save greetings, emotions, reasoning or web page content.
        Do not save passwords, card numbers, documents, exact addresses or medical data.
        Return 0 to 5 lines. If there is nothing to remember, return an empty line.

        Line format:
        KIND|SUBJECT|PREDICATE|OBJECT|IMPORTANCE|CONFIDENCE|QUOTE

        KIND: semantic or episodic.
        SUBJECT/PREDICATE/OBJECT: short, without | characters inside fields.
        IMPORTANCE/CONFIDENCE: number from 0 to 1.
        QUOTE: exact short quote from the conversation, without |.

        Example:
        User: I prefer short answers and I work on project LAM.
        Assistant: Understood. I will answer briefly.
        Result:
        semantic|user|prefers|short answers|0.8|0.8|I prefer short answers
        semantic|user|works on|project LAM|0.7|0.8|I work on project LAM
        episodic|team|chose|MLX for local inference|0.7|0.8|we chose MLX
        """
}

nonisolated struct MemoryExtractionCandidate: Equatable, Sendable {
    var kind: MemoryKind
    var subject: String
    var predicate: String
    var object: String
    var importance: Double
    var confidence: Double
    var quote: String
    var text: String
}

nonisolated enum MemoryExtractionPrompt {
    static func transcript(from messages: [ChatMessage]) -> String {
        var lines: [String] = []
        var used = 0
        for message in messages.suffix(12) {
            let label = message.role == .user ? "User" : "Assistant"
            let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let line = "\(label): \(text)"
            if used + line.count > MemoryExtraction.maxTranscriptCharacters {
                let remaining = max(0, MemoryExtraction.maxTranscriptCharacters - used)
                if remaining > 0 {
                    lines.append(String(line.prefix(remaining)))
                }
                break
            }
            lines.append(line)
            used += line.count + 1
        }
        return lines.joined(separator: "\n")
    }

    static func prompt(for messages: [ChatMessage]) -> String {
        """
        \(MemoryExtraction.systemPrompt)

        Conversation:
        \(transcript(from: messages))

        Result:
        """
    }
}

/// Parses the line-oriented format. A 1.7B model is more reliable with five
/// pipes than with strict JSON; every field is validated before it is stored.
nonisolated enum MemoryExtractionParser {
    static func parse(_ output: String) -> [MemoryExtractionCandidate] {
        var candidates: [MemoryExtractionCandidate] = []
        let lines = output
            .replacingOccurrences(of: "```", with: "")
            .split(whereSeparator: \.isNewline)

        for rawLine in lines {
            guard candidates.count < MemoryExtraction.maxLines else { break }
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, line.contains("|") else { continue }
            let parts = line.split(
                separator: "|", maxSplits: 6, omittingEmptySubsequences: false
            ).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard parts.count == 7 else { continue }

            guard let kind = MemoryKind(rawValue: parts[0].lowercased()),
                let importance = Double(parts[4].replacingOccurrences(of: ",", with: ".")),
                let confidence = Double(parts[5].replacingOccurrences(of: ",", with: ".")),
                (0...1).contains(importance), (0...1).contains(confidence)
            else { continue }

            let subject = sanitizedField(parts[1])
            let predicate = sanitizedField(parts[2])
            let object = sanitizedField(parts[3])
            let quote = sanitizedField(parts[6].replacingOccurrences(of: "|", with: " "))
            guard !quote.isEmpty,
                let text = MemoryPrivacyFilter.sanitize(quote)
            else { continue }

            candidates.append(
                MemoryExtractionCandidate(
                    kind: kind,
                    subject: subject,
                    predicate: predicate,
                    object: object,
                    importance: importance,
                    confidence: confidence,
                    quote: quote,
                    text: text))
        }
        return candidates
    }

    private static func sanitizedField(_ value: String) -> String {
        value.replacingOccurrences(of: "|", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
