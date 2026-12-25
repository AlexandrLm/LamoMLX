import Foundation

/// Finds the parts of long pages that answer the question. The model gets a
/// few exact paragraphs instead of the top of every page, so the answer fits a
/// small context even when it sits deep in the text.
nonisolated enum PassagePicker {
    struct Source: Sendable {
        /// Shown when nothing in the text matches: what the search service or
        /// the article itself says first.
        let lead: String
        let text: String
        /// Paragraphs at the top to keep whatever the question is. A fact box
        /// says "Stable release" where a person asks for the latest version.
        var opening = 0
    }

    static let windowSize = 420
    private static let maxWindowsPerSource = 4

    private struct Window {
        let source: Int
        let position: Int
        let text: String
        let stems: Set<String>
        let phrases: Set<String>
        var score = 0.0
    }

    /// One excerpt per source, in the order of the sources. Together they stay
    /// within `limit` characters. A source with nothing on the subject gets an
    /// empty one: a small model takes a neighbouring topic for the answer.
    static func excerpts(for question: String, from sources: [Source], limit: Int) -> [String] {
        let wanted = TextTokens.informativeStems(question)
        let phrases = phrases(in: question)
        var all: [Window] = []
        for (index, source) in sources.enumerated() {
            let texts = [source.lead].filter { !$0.isEmpty } + windows(in: source.text)
            all += texts.enumerated().map {
                Window(
                    source: index, position: $0.offset, text: $0.element,
                    stems: TextTokens.informativeStems($0.element),
                    phrases: Self.phrases(in: $0.element).intersection(phrases))
            }
        }

        // A word every paragraph has ("2026", "Baikal") says little about
        // where the answer is; a rare one says a lot.
        var weights: [String: Double] = [:]
        for stem in wanted {
            let count = all.count { $0.stems.contains(stem) }
            if count > 0 { weights[stem] = log(1 + Double(all.count) / Double(count)) }
        }
        let total = weights.values.reduce(0, +)
        guard total > 0 else { return sources.map { shortened($0, to: limit / max(1, sources.count)) } }

        for index in all.indices {
            let window = all[index]
            let matched = window.stems.intersection(wanted).reduce(0) { $0 + (weights[$1] ?? 0) }
            guard matched > 0 else { continue }
            // "Stable release" side by side is the fact itself; the same words
            // apart are a story about it.
            let together = window.phrases.reduce(0.0) { sum, phrase in
                sum + phrase.split(separator: " ").reduce(0) { $0 + (weights[String($1)] ?? 0) }
            }
            // Search services put the best page first, and pages put the main
            // facts first: the opening lines and the fact box.
            all[index].score =
                (matched + 0.5 * together) / total
                + (window.position <= 4 ? 0.12 : 0)
                - 0.06 * Double(window.source)
        }

        let ranked = all.filter { $0.score > 0 }.sorted { $0.score > $1.score }
        let best = ranked.first?.score ?? 0
        let openings = all.filter { window in
            let source = sources[window.source]
            let first = source.lead.isEmpty ? 0 : 1
            return window.position >= first && window.position < first + source.opening
        }
        var chosen: [Window] = []
        var used = 0
        for window in openings + ranked.filter({ $0.score >= best * 0.4 }) {
            guard used + window.text.count <= limit,
                chosen.count(where: { $0.source == window.source }) < maxWindowsPerSource,
                !chosen.contains(where: { repeats(window, $0) })
            else { continue }
            chosen.append(window)
            used += window.text.count
        }

        return sources.indices.map { index in
            var excerpt = ""
            var last: Int?
            for part in chosen.filter({ $0.source == index }).sorted(by: { $0.position < $1.position }) {
                if let last { excerpt += part.position == last + 1 ? "\n" : "\n…\n" }
                excerpt += part.text
                last = part.position
            }
            return excerpt
        }
    }

    /// Neighbouring words that both carry meaning, as pairs of stems.
    private static func phrases(in text: String) -> Set<String> {
        let words = TextTokens.words(in: text)
        return Set(zip(words, words.dropFirst()).compactMap { first, second in
            guard TextTokens.isInformative(first), TextTokens.isInformative(second) else { return nil }
            return TextTokens.stem(first) + " " + TextTokens.stem(second)
        })
    }

    /// Paragraphs glued or split to about `windowSize` characters. Short lines
    /// (headings, table rows) stay with what follows them.
    static func windows(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        func close() {
            if !current.isEmpty { result.append(current) }
            current = ""
        }
        for line in text.split(separator: "\n") {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard line.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            for piece in pieces(of: line) {
                if !current.isEmpty, current.count + piece.count > windowSize { close() }
                current += (current.isEmpty ? "" : "\n") + piece
            }
        }
        close()
        return result
    }

    private static func pieces(of line: String) -> [String] {
        guard line.count > windowSize else { return [line] }
        var result: [String] = []
        var current = ""
        line.enumerateSubstrings(in: line.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence else { return }
            var rest = Substring(sentence)
            if !current.isEmpty, current.count + rest.count > windowSize {
                result.append(current)
                current = ""
            }
            // A "sentence" without full stops: a menu or a long table row.
            while rest.count > windowSize {
                result.append(String(rest.prefix(windowSize)))
                rest = rest.dropFirst(windowSize)
            }
            current += rest
        }
        if !current.isEmpty { result.append(current) }
        return result.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The same news text comes from several sites.
    private static func repeats(_ window: Window, _ other: Window) -> Bool {
        let smaller = min(window.stems.count, other.stems.count)
        guard smaller > 0 else { return true }
        return Double(window.stems.intersection(other.stems).count) / Double(smaller) > 0.75
    }

    private static func shortened(_ source: Source, to limit: Int) -> String {
        ToolSupport.shortened(source.lead.isEmpty ? source.text : source.lead, limit: limit)
    }
}
