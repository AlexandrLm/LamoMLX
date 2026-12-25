import Foundation
import NaturalLanguage

/// Cuts a streaming answer into sentences, so speech can start while the
/// model is still writing.
nonisolated struct VoiceSentenceSplitter {
    /// Shorter pieces ("Да.") are spoken together with the next sentence:
    /// separate synthesis of one word sounds clipped.
    static let minimumLength = 16
    /// The caller waits for the first words, so a long opening sentence is
    /// cut at a comma, where a voice pauses anyway.
    static let openingClause = 32...90

    private(set) var pending = ""
    private var isOpening = true

    /// Returns the sentences that are certainly complete. The last one is
    /// held back: "3." may still become "3.5".
    mutating func add(_ chunk: String) -> [String] {
        pending += chunk
        var ranges: [Range<String.Index>] = []
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = pending
        tokenizer.enumerateTokens(in: pending.startIndex..<pending.endIndex) { range, _ in
            ranges.append(range)
            return true
        }

        var sentences: [String] = []
        var start = pending.startIndex
        for range in ranges.dropLast() {
            let text = pending[start..<range.upperBound]
            guard text.trimmingCharacters(in: .whitespacesAndNewlines).count >= Self.minimumLength
            else { continue }
            sentences.append(String(text))
            start = range.upperBound
        }
        pending = String(pending[start...])
        if sentences.isEmpty, isOpening, let clause = takeOpeningClause() {
            sentences.append(clause)
        }
        if !sentences.isEmpty { isOpening = false }
        return sentences
    }

    /// The rest, when the model has finished.
    mutating func finish() -> String? {
        defer { pending = "" }
        let rest = pending.trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? nil : rest
    }

    private mutating func takeOpeningClause() -> String? {
        var length = 0
        var index = pending.startIndex
        while index < pending.endIndex, length < Self.openingClause.upperBound {
            let next = pending.index(after: index)
            length += 1
            // "1,5" is not a clause: a space has to follow, and a word after it.
            if length >= Self.openingClause.lowerBound, ",;:—–".contains(pending[index]),
                next < pending.endIndex, pending[next].isWhitespace,
                pending[next...].contains(where: \.isLetter)
            {
                let clause = String(pending[..<next])
                pending = String(pending[next...])
                return clause
            }
            index = next
        }
        return nil
    }
}

/// The part of a streaming answer that should be heard: complete sentences
/// without markup and without reasoning.
nonisolated struct SpokenAnswer {
    private var splitter = VoiceSentenceSplitter()
    private var ready: [String] = []
    private var skippedReasoning = false

    /// Returns true when what was said so far turned out to be reasoning: a
    /// small model sometimes closes a `<think>` it never opened.
    mutating func add(_ chunk: String, answerSoFar raw: String) -> Bool {
        if !skippedReasoning, let tag = raw.range(of: "</think>") {
            skippedReasoning = true
            splitter = VoiceSentenceSplitter()
            ready = splitter.add(String(raw[tag.upperBound...]))
            return true
        }
        ready += splitter.add(chunk)
        return false
    }

    /// The sentence that is not over yet.
    var pending: String { splitter.pending }

    mutating func finish() {
        if let rest = splitter.finish() { ready.append(rest) }
    }

    mutating func takeSentences() -> [String] {
        defer { ready = [] }
        return ready.map(VoiceSpeechText.clean).filter { !$0.isEmpty }
    }
}
