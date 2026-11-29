import Foundation

nonisolated enum MemoryExtraction {
    static let version = 1
    static let maxLines = 5
    static let maxTokens = 256
    /// Keeps the extraction turn inside its 2048-token session: system prompt
    /// plus ≈1250 input tokens still leaves room for 256 output tokens.
    static let maxTranscriptCharacters = 2_800

    static let systemPrompt = """
        You extract information worth remembering across conversations: durable facts,
        preferences, projects, decisions, plans and important events.
        Do not save greetings, emotions, reasoning or web page content.
        Do not save passwords, card numbers, documents, exact addresses or medical data.
        Only facts stated by the User may be saved; the QUOTE must be copied from a User
        line. Assistant replies are context for pronouns, never a source.
        Return 0 to 5 lines. If there is nothing to remember, return an empty line.

        Line format:
        KIND|SUBJECT|PREDICATE|OBJECT|IMPORTANCE|CONFIDENCE|QUOTE

        KIND: semantic or episodic.
        SUBJECT/PREDICATE/OBJECT: short, without | characters inside fields.
        IMPORTANCE/CONFIDENCE: number from 0 to 1.
        QUOTE: exact short quote from the conversation, without |.

        Example:
        User: I prefer short answers and I work on project LAM.
        Assistant (context only): Understood. I will answer briefly.
        Result:
        semantic|user|prefers|short answers|0.8|0.8|I prefer short answers
        semantic|user|works on|project LAM|0.7|0.8|I work on project LAM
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
    var sourceMessageID: UUID? = nil
}

nonisolated enum MemoryExtractionPrompt {
    static func transcript(from messages: [ChatMessage]) -> String {
        prepare(messages).transcript
    }

    static func prepare(_ messages: [ChatMessage]) -> (
        transcript: String, userMessages: [(id: UUID, text: String)]
    ) {
        var lines: [String] = []
        var users: [(id: UUID, text: String)] = []
        var remaining = MemoryExtraction.maxTranscriptCharacters
        for message in messages.reversed() {
            guard lines.count < 12 else { break }
            let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let label =
                message.role == .user ? "User: " : "Assistant (context only): "
            let overhead = label.count + (lines.isEmpty ? 0 : 1)
            guard remaining > overhead else { break }
            let body = String(text.suffix(remaining - overhead))
            lines.append(label + body)
            if message.role == .user {
                users.append((message.id, body))
            }
            remaining -= overhead + body.count
        }
        return (lines.reversed().joined(separator: "\n"), users)
    }

    static func prompt(for transcript: String) -> String {
        """
        \(MemoryExtraction.systemPrompt)

        Conversation:
        \(transcript)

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
