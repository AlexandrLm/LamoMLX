import Foundation
import NaturalLanguage

/// Reads `[n]` markers in model output. Small models also write "[1, 3]",
/// "[1-3]", "【2】" or "[^2]"; all of them become plain numbers.
nonisolated enum CitationParser {
    static let markerPattern = #"(?:\[\^?|【)\s*(\d{1,3}(?:\s*(?:[,;]|–|-|—)\s*\d{1,3})*)\s*(?:\]|】)"#

    private static let regex = try? NSRegularExpression(pattern: markerPattern)

    static func numbers(in text: String) -> [Int] {
        guard let regex else { return [] }
        var result: [Int] = []
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            guard let group = Range(match.range(at: 1), in: text) else { continue }
            result.append(contentsOf: expand(String(text[group])))
        }
        return result
    }

    /// "1, 3" → [1, 3]; "2-4" → [2, 3, 4].
    static func expand(_ group: String) -> [Int] {
        var result: [Int] = []
        for part in group.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let bounds = part.split(whereSeparator: { "-–—".contains($0) })
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if bounds.count == 2, bounds[0] <= bounds[1], bounds[1] - bounds[0] <= 10 {
                result.append(contentsOf: bounds[0]...bounds[1])
            } else if let single = bounds.first {
                result.append(single)
            }
        }
        return result
    }

    static func strippingMarkers(_ text: String) -> String {
        guard let regex else { return text }
        let range = NSRange(text.startIndex..., in: text)
        let stripped = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        return stripped
            .replacingOccurrences(of: #" +([.,;:!?])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
    }
}

/// The checked answer: markers normalized, unsupported ones removed, missing
/// ones added, and numbers renumbered in order of appearance.
nonisolated struct VerifiedAnswer: Sendable, Equatable {
    var text: String
    var citations: [NotebookCitation]
    /// Factual sentences backed by a passage, 0...1. Sentences without
    /// claims (a lead-in, "Вот что известно:") are not counted.
    var supportRatio: Double
    var claimCount: Int
    /// The model said the passages do not contain the answer.
    var saysNotFound: Bool

    /// Under half of the claims are backed by the passages: show what the
    /// sources actually say under the answer.
    var needsFallback: Bool {
        saysNotFound || (claimCount > 0 && supportRatio < 0.5)
    }
}

nonisolated enum CitationVerifier {
    /// Share of a sentence's informative stems found in the passage.
    static let lexicalSupport = 0.5
    /// Gemma cosine between a sentence and a passage that states it.
    static let semanticSupport: Float = 0.62
    /// A sentence needs this many informative stems to count as a claim.
    static let claimStems = 3

    struct Sentence {
        var range: Range<String.Index>
        var text: String
        var cited: [Int]
    }

    /// The answer without copied headers and with readable references.
    /// Vectors must be made of the sentences of this text: the raw answer can
    /// have more of them.
    static func cleaned(_ answer: String, passages: [NotebookPassage]) -> String {
        AnswerCleanup.leadingNotFound(
            AnswerCleanup.namingInlineReferences(
                AnswerCleanup.strippingCopiedLabels(
                    AnswerCleanup.strippingBoundaryLines(answer),
                    titles: Set(passages.map(\.sourceTitle)), labels: Set(passages.map(\.label))))
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `sentenceVectors` and `passageVectors` are optional Gemma vectors; the
    /// lexical check alone is used without them.
    static func verify(
        answer: String,
        passages: [NotebookPassage],
        sentenceVectors: [[Float]]? = nil,
        passageVectors: [Int: [Float]] = [:]
    ) -> VerifiedAnswer {
        let trimmed = cleaned(answer, passages: passages)
        let byNumber = Dictionary(passages.map { ($0.number, $0) }, uniquingKeysWith: { a, _ in a })
        let notFound = saysNotFound(trimmed)
        guard !trimmed.isEmpty, !passages.isEmpty else {
            return VerifiedAnswer(
                text: CitationParser.strippingMarkers(trimmed), citations: [], supportRatio: 0,
                claimCount: 0, saysNotFound: notFound)
        }

        let sentences = split(trimmed)
        let passageStems = byNumber.mapValues { passage in
            TextTokens.informativeStems(passage.text + " " + passage.headingPath)
        }

        var claimCount = 0
        var supported = 0
        // Final markers per sentence, as original passage numbers.
        var assigned: [[Int]] = []
        var supportByPassage: [Int: Double] = [:]
        var sentencesByPassage: [Int: [String]] = [:]

        for (index, sentence) in sentences.enumerated() {
            let clean = CitationParser.strippingMarkers(sentence.text)
            let stems = TextTokens.informativeStems(clean)
            let vector = sentenceVectors.flatMap { index < $0.count ? $0[index] : nil }

            func support(_ number: Int) -> Double {
                guard let passage = passageStems[number], !stems.isEmpty else { return 0 }
                let lexical = Double(stems.intersection(passage).count) / Double(stems.count)
                var semantic = 0.0
                if let vector, let passageVector = passageVectors[number] {
                    let cosine = VectorCodec.cosine(vector, passageVector)
                    semantic = cosine >= semanticSupport ? Double(cosine) : 0
                }
                return max(lexical, semantic)
            }

            let isClaim = stems.count >= claimStems && !isMeta(clean)
            guard isClaim else {
                // Keep valid markers on short sentences, drop invalid ones.
                let valid = sentence.cited.filter { byNumber[$0] != nil && support($0) > 0 }
                assigned.append(unique(valid))
                continue
            }
            claimCount += 1

            var kept = sentence.cited.filter { number in
                byNumber[number] != nil && support(number) >= lexicalSupport
            }
            if kept.isEmpty {
                // Re-attach to the passage that actually states it.
                let best = byNumber.keys.map { ($0, support($0)) }.max { $0.1 < $1.1 }
                if let best, best.1 >= lexicalSupport {
                    kept = [best.0]
                } else {
                    // A summary sentence spans passages ("основана в 2011 …;
                    // выручка 2,8 млрд …"): cite the few that cover it together.
                    kept = jointSupport(stems: stems, passageStems: passageStems)
                }
            }
            kept = unique(kept)
            if !kept.isEmpty {
                supported += 1
                for number in kept {
                    supportByPassage[number] = max(supportByPassage[number] ?? 0, support(number))
                    sentencesByPassage[number, default: []].append(clean)
                }
            }
            assigned.append(kept)
        }

        // Renumber in order of first appearance: the reader sees 1, 2, 3.
        var renumber: [Int: Int] = [:]
        for numbers in assigned {
            for number in numbers where renumber[number] == nil {
                renumber[number] = renumber.count + 1
            }
        }

        // Rebuild the text sentence by sentence; whatever lies between
        // sentences (newlines, list markers) is kept as written.
        var output = ""
        var cursor = trimmed.startIndex
        for (sentence, numbers) in zip(sentences, assigned) {
            // Gaps keep their newlines and list markers but lose stray
            // citation markers the sentence splitter left outside sentences.
            output += CitationParser.strippingMarkers(
                String(trimmed[cursor..<sentence.range.lowerBound]))
            output += place(
                markers: numbers.compactMap { renumber[$0] },
                in: CitationParser.strippingMarkers(sentence.text))
            cursor = sentence.range.upperBound
        }
        output += CitationParser.strippingMarkers(String(trimmed[cursor...]))

        let citations: [NotebookCitation] = renumber.sorted { $0.value < $1.value }.compactMap {
            original, number in
            guard let passage = byNumber[original] else { return nil }
            return citation(
                number: number, passage: passage,
                claims: sentencesByPassage[original] ?? [],
                support: supportByPassage[original] ?? 0)
        }

        output = output.replacingOccurrences(
            of: #"[ \t]+\n"#, with: "\n", options: .regularExpression)
        return VerifiedAnswer(
            text: output.trimmingCharacters(in: .whitespacesAndNewlines),
            citations: citations,
            supportRatio: claimCount == 0 ? 1 : Double(supported) / Double(claimCount),
            claimCount: claimCount,
            saysNotFound: notFound)
    }

    /// A citation for one passage; the quote is the passage sentence that
    /// best matches the claims citing it.
    static func citation(
        number: Int, passage: NotebookPassage, claims: [String], support: Double
    ) -> NotebookCitation {
        let claimStems = TextTokens.informativeStems(claims.joined(separator: " "))
        var bestChunk = passage.chunks[0]
        var bestQuote = ""
        var bestScore = -1.0
        for chunk in passage.chunks {
            for sentence in NotebookText.sentences(chunk.chunk.text) {
                let score = claimStems.isEmpty
                    ? 0 : TextTokens.coverage(of: claimStems, in: sentence)
                if score > bestScore {
                    bestScore = score
                    bestQuote = sentence
                    bestChunk = chunk
                }
            }
        }
        return NotebookCitation(
            number: number, chunkID: bestChunk.id, sourceID: passage.sourceID,
            sourceTitle: passage.sourceTitle, page: bestChunk.chunk.pageFrom,
            headingPath: passage.headingPath, passage: passage.text,
            quote: bestQuote.isEmpty ? String(passage.text.prefix(240)) : bestQuote,
            boxes: bestChunk.chunk.boxes, support: support)
    }

    /// Passages shown under a weak answer.
    static func fallback(from passages: [NotebookPassage], limit: Int = 3) -> [NotebookCitation] {
        passages.sorted { $0.score > $1.score }.prefix(limit).enumerated().map { index, passage in
            citation(number: index + 1, passage: passage, claims: [], support: passage.score)
        }
    }

    // MARK: - Sentences

    static func split(_ text: String) -> [Sentence] {
        var result: [Sentence] = []
        // Split by lines first: list items and headings are separate claims
        // even without final punctuation.
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
            let line = text[lineStart..<lineEnd]
            if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                result.append(contentsOf: sentences(in: text, range: lineStart..<lineEnd))
            }
            lineStart = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
        }
        return result
    }

    private static func sentences(in text: String, range: Range<String.Index>) -> [Sentence] {
        let line = String(text[range])
        var pieces: [Range<String.Index>] = []
        // Markers that follow the final period belong to the sentence before:
        // "… exports. [1] Costs …". Sentence detection on the line, then
        // trailing markers are moved back.
        let tokenizer = NLTokenizerBox.sentences(line)
        for piece in tokenizer {
            let lower = text.index(range.lowerBound, offsetBy: line.distance(from: line.startIndex, to: piece.lowerBound))
            let upper = text.index(range.lowerBound, offsetBy: line.distance(from: line.startIndex, to: piece.upperBound))
            pieces.append(lower..<upper)
        }
        var result: [Sentence] = []
        for piece in pieces {
            var value = String(text[piece])
            var bounds = piece
            // Leading markers of this piece belong to the previous sentence.
            if let leading = leadingMarkers(value), !result.isEmpty {
                result[result.count - 1].cited.append(contentsOf: CitationParser.numbers(in: leading))
                let cut = text.index(bounds.lowerBound, offsetBy: leading.count)
                bounds = cut..<bounds.upperBound
                value = String(text[bounds])
            }
            let trimmedValue = value.trimmingCharacters(in: .whitespaces)
            guard !trimmedValue.isEmpty else {
                continue
            }
            // Trim whitespace from the range so rebuilt text keeps spacing.
            let startOffset = value.prefix(while: { $0 == " " }).count
            let endOffset = value.reversed().prefix(while: { $0 == " " || $0 == "\t" }).count
            let lower = text.index(bounds.lowerBound, offsetBy: startOffset)
            let upper = text.index(bounds.upperBound, offsetBy: -endOffset)
            result.append(
                Sentence(
                    range: lower..<upper, text: String(text[lower..<upper]),
                    cited: CitationParser.numbers(in: trimmedValue)))
        }
        return result
    }

    private static func leadingMarkers(_ text: String) -> String? {
        let pattern = #"^\s*((?:(?:\[\^?|【)\s*\d{1,3}(?:\s*(?:[,;]|–|-|—)\s*\d{1,3})*\s*(?:\]|】)\s*)+)"#
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    /// Markers go before the final punctuation: "… exports [1]."
    static func place(markers: [Int], in sentence: String) -> String {
        let trimmed = sentence.trimmingCharacters(in: .whitespaces)
        guard !markers.isEmpty else { return trimmed }
        let tags = markers.map { "[\($0)]" }.joined()
        if let last = trimmed.last, ".!?;:…".contains(last) {
            let body = trimmed.dropLast().trimmingCharacters(in: .whitespaces)
            return body + " " + tags + String(last)
        }
        return trimmed + " " + tags
    }

    private static func unique(_ numbers: [Int]) -> [Int] {
        var seen = Set<Int>()
        return numbers.filter { seen.insert($0).inserted }
    }

    /// Lead-ins and wrap-ups that state nothing about the documents.
    static func isMeta(_ sentence: String) -> Bool {
        let lower = sentence.lowercased()
        let markers = [
            "вот что", "согласно источникам", "по данным источников", "в источниках",
            "here is", "here's", "based on the passages", "according to the passages",
            "если нужно", "надеюсь", "i hope", "let me know",
        ]
        return lower.count < 80 && markers.contains(where: lower.hasPrefix)
    }

    /// Greedy cover: up to three passages whose stems together cover at
    /// least `lexicalSupport` of the sentence, each adding something.
    static func jointSupport(stems: Set<String>, passageStems: [Int: Set<String>]) -> [Int] {
        guard stems.count >= 6 else { return [] }
        var covered = Set<String>()
        var picked: [Int] = []
        while picked.count < 3 {
            var bestNumber: Int?
            var bestGain = 0
            for number in passageStems.keys.sorted() where !picked.contains(number) {
                let passage: Set<String> = passageStems[number] ?? []
                let gain = stems.intersection(passage).subtracting(covered).count
                if gain > bestGain {
                    bestGain = gain
                    bestNumber = number
                }
            }
            guard let number = bestNumber, bestGain >= 2 else { break }
            picked.append(number)
            covered.formUnion(stems.intersection(passageStems[number] ?? []))
            if Double(covered.count) / Double(stems.count) >= lexicalSupport {
                return picked.sorted()
            }
        }
        return []
    }

    /// The answer says that the sources lack the fact. Its first sentence
    /// decides: small models refuse and then describe at length what they did
    /// find. A later sentence counts in a short answer, and only without a
    /// citation: "it also says … but does not mention dishwashers [1]" comes
    /// after an answer. A long one can end with it: "Therefore, there is no
    /// information about …".
    static func saysNotFound(_ text: String) -> Bool {
        let sentences = NLTokenizerBox.sentences(text).map { text[$0].lowercased() }
        guard let first = sentences.first else { return false }
        if isRefusal(first) { return true }
        let isShort = text.count < 400
        let later = isShort ? sentences.dropFirst() : sentences.dropFirst().suffix(2)
        return later.contains { sentence in
            (isShort || sentence.range(of: conclusionPattern, options: .regularExpression) != nil)
                && isRefusal(sentence) && CitationParser.numbers(in: sentence).isEmpty
        }
    }

    private static let conclusionPattern =
        #"^[\s*]*(?:therefore|thus|so|based on|таким образом|поэтому|следовательно|итак|итог)\b"#

    private static let refusalPattern = [
        #"не (?:был[аои]? )?(?:указ|упом|сказ|говор|содерж|привод|привед|найд|наш[её]л|сообщ|уточн|описа)"#,
        #"\bнет (?:[а-яё]+ ){0,4}(?:информаци|сведени|данных|упоминани|указани|ответа)"#,
        #"(?:источник|отрывк|фрагмент|документ|текст)[а-я]* (?:этого )?нет\b"#,
        #"недостаточно (?:информаци|данных|сведени)"#, #"\bотсутству[а-я]+ в\b"#, #"не могу (?:найти|ответить)"#,
        #"\b(?:do|does|did)(?: not|n['’]t) (?:\w+ )?(?:contain|mention|state|specify|say|provide|include|give|address|indicate)"#,
        #"(?:\bnot|n['’]t) (?:\w+ )?(?:mentioned|specified|stated|provided|given|included|indicated)\b"#,
        #"\bno (?:\w+ )?(?:information|mention|indication|data|details)\b"#,
        #"\bnone of (?:[\w'’]+ ){1,5}(?:contain|mention|state|specify|say|provide|include|give|address|indicate)"#,
        #"\b(?:can ?not|can['’]t|unable to) (?:answer|find|determine)"#,
    ].joined(separator: "|")

    /// "Spain is not mentioned by name, but the policy allows 25 days" goes on
    /// to answer.
    private static func isRefusal(_ sentence: String) -> Bool {
        guard let range = sentence.range(of: refusalPattern, options: .regularExpression) else {
            return false
        }
        let rest = sentence[range.upperBound...]
        let goesOn = rest.range(
            of: #",? \b(?:but|however|но|однако|зато)\b.*\[\d"#, options: .regularExpression)
        return goesOn == nil
    }
}

/// Sentence ranges of a string.
nonisolated enum NLTokenizerBox {
    static func sentences(_ text: String) -> [Range<String.Index>] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var ranges: [Range<String.Index>] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            ranges.append(range)
            return true
        }
        return ranges.isEmpty ? [text.startIndex..<text.endIndex] : ranges
    }
}

/// Repairs small-model output before verification and display.
nonisolated enum AnswerCleanup {
    /// Some models (LFM3 1.7B on long overviews) keep reasoning after an
    /// empty `<think></think>` prefill and close it with a stray `</think>`.
    /// Everything before the last closing tag is reasoning, not the answer.
    static func splitReasoning(_ text: String) -> (reasoning: String, answer: String) {
        guard let close = text.range(of: "</think>", options: .backwards) else {
            return ("", text)
        }
        let reasoning = text[..<close.lowerBound]
            .replacingOccurrences(of: "<think>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = String(text[close.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (reasoning, answer)
    }

    /// MiniCPM5-1B sometimes echoes the data boundary ("[END EXTERNAL DATA
    /// #…]") at the end of its answer.
    static func strippingBoundaryLines(_ text: String) -> String {
        text.components(separatedBy: "\n")
            .filter { line in
                let body = line.trimmingCharacters(in: .whitespaces)
                return !(body.hasPrefix("[EXTERNAL DATA #") || body.hasPrefix("[END EXTERNAL DATA #"))
            }
            .joined(separator: "\n")
    }

    /// Small models use a marker as a word: "В [1] сказано, что …", "[2]
    /// states …". The verifier moves markers to the end of the sentence, so
    /// the word they stood for is written out: "В источнике [1] сказано …".
    static func namingInlineReferences(_ text: String) -> String {
        guard text.contains(where: { $0 == "[" || $0 == "【" }) else { return text }
        // "[1] и [3]" loses its "и" together with the markers.
        let joined = replacingMatches(of: neighbours, in: text) { match, text in
            markers(in: text.substring(with: match.range))
        }
        return inlineRules.reduce(joined) { text, rule in
            replacingMatches(of: rule.regex, in: text) { match, text in
                let numbers = text.substring(with: match.range(at: 2))
                let isOne = CitationParser.numbers(in: numbers).count == 1
                return text.substring(with: match.range(at: 1)) + (isOne ? rule.one : rule.several)
                    + " " + markers(in: numbers)
            }
        }
    }

    private struct InlineRule {
        let regex: NSRegularExpression?
        let one: String
        let several: String

        init(_ pattern: String, _ one: String, _ several: String) {
            regex = try? NSRegularExpression(pattern: pattern)
            self.one = one
            self.several = several
        }
    }

    private static let marker = CitationParser.markerPattern
        .replacingOccurrences(of: #"(\d{1,3}(?:"#, with: #"(?:\d{1,3}(?:"#)
    private static let neighbours = try? NSRegularExpression(
        pattern: marker + #"(?:(?:\s*,\s*|\s+(?:и|или|and|or)\s+|\s*)"# + marker + ")+")

    /// The first group stays, the second holds the markers.
    private static let inlineRules: [InlineRule] = {
        let group = "((?:" + marker + ")+)"
        // The marker is a subject when a sentence begins with it and goes on
        // in lower case. Before a capital letter it belongs to the sentence
        // that has just ended.
        let start = #"((?:^|[.!?:»"”]\s+|\n)[ \t]*(?:[-*•][ \t]+)?)"#
        let clause = #"(\b(?:что|но|однако|that|but|while|whereas|because)\s+)"#
        let russian = #"(?=\s+[а-яё])"#
        let english = #"(?=\s+[a-z])"#
        let noun = #"(?:[Tt]he\s+)?(?:[Pp]assages?\s+)?"#
        return [
            InlineRule(#"(\b[Вв])о?\s+"# + group, " источнике", " источниках"),
            InlineRule(#"(\b[Ии]з)\s+"# + group, " источника", " источников"),
            InlineRule(#"(\b(?:[Сс]огласно|[Пп]о))\s+"# + group, " источнику", " источникам"),
            InlineRule(
                #"(\b(?:[Ii]n|[Ff]rom|[Pp]er|[Bb]y|[Aa]ccording to|[Bb]ased on))\s+"# + noun
                    + group, " the source", " the sources"),
            InlineRule(start + noun + group + english, "The source", "The sources"),
            InlineRule(start + group + russian, "Источник", "Источники"),
            InlineRule(clause + noun + group + english, "the source", "the sources"),
            InlineRule(clause + group + russian, "источник", "источники"),
        ]
    }()

    private static func markers(in text: String) -> String {
        CitationParser.numbers(in: text).map { "[\($0)]" }.joined()
    }

    private static func replacingMatches(
        of regex: NSRegularExpression?, in text: String,
        with replacement: (NSTextCheckingResult, NSString) -> String
    ) -> String {
        guard let regex else { return text }
        let source = text as NSString
        var result = ""
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            result += source.substring(
                with: NSRange(location: cursor, length: match.range.location - cursor))
            result += replacement(match, source)
            cursor = match.range.upperBound
        }
        return result + source.substring(from: cursor)
    }

    /// An answer whose first paragraph says the sources lack the fact, with
    /// no citation, is that paragraph alone: LFM3 1.7B goes on to walk every
    /// passage ("Раздел — не упоминает …"), which reads as a cited answer.
    static func leadingNotFound(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let breakRange = trimmed.range(of: "\n\n") else { return text }
        let first = String(trimmed[..<breakRange.lowerBound])
        guard CitationVerifier.saysNotFound(first), CitationParser.numbers(in: first).isEmpty
        else { return text }
        return first
    }

    /// Small models sometimes start a line by copying the passage header
    /// ("Отчёт · Глава › Раздел — …"). The header is removed up to its
    /// separator; the statement after it stays.
    static func strippingCopiedLabels(
        _ text: String, titles: Set<String>, labels: Set<String> = []
    ) -> String {
        guard !titles.isEmpty else { return text }
        let separators = [" — ", " – ", ": "]
        var text = text
        // An exact copy is a header wherever it stands.
        for label in labels where !titles.contains(label) {
            for separator in separators {
                text = text.replacingOccurrences(of: label + separator, with: "")
            }
        }
        var lines = text.components(separatedBy: "\n")
        // The header alone on a line, with the statement below it.
        if lines.count > 1 {
            lines.removeAll { line in
                let body = CitationParser.strippingMarkers(line)
                    .trimmingCharacters(in: CharacterSet(charactersIn: " -*:"))
                return labels.contains(body) && !titles.contains(body)
            }
        }
        for index in lines.indices {
            let line = lines[index]
            let body = line.drop { $0 == " " || $0 == "-" || $0 == "*" }
            let head = body.prefix(240)
            // A title may contain a separator itself ("Дневник: лето 2025"),
            // so the search begins after the title and the heading path.
            let titleEnd = titles.filter { head.hasPrefix($0) }.max { $0.count < $1.count }
                .map { head.index(head.startIndex, offsetBy: $0.count) }
            let pathEnd = head.range(of: "›", options: .backwards)?.upperBound
            let from = max(titleEnd ?? head.startIndex, pathEnd ?? head.startIndex)
            guard
                let cut = separators.compactMap({
                    head.range(of: $0, range: from..<head.endIndex)
                })
                    .min(by: { $0.lowerBound < $1.lowerBound })
            else { continue }
            // A header is "Title · section › subsection" or a bare heading
            // path: prose rarely contains "›" or a "Title · " prefix.
            let candidate = body[..<cut.lowerBound]
            let looksLikeLabel =
                candidate.contains("›") || candidate.contains(" · стр.")
                || titles.contains(where: { candidate.hasPrefix($0 + " · ") })
            guard looksLikeLabel else { continue }
            let prefix = line[..<body.startIndex]
            lines[index] = String(prefix) + String(body[cut.upperBound...])
        }
        return lines.joined(separator: "\n")
    }
}
