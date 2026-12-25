import Foundation

#if canImport(CoreFoundation)
    import CoreFoundation
#endif

/// Converts the HTML returned by search and page requests into readable text.
nonisolated enum WebText {
    struct Anchor: Sendable {
        let attributes: String
        let innerHTML: String
    }

    static let supportedMIMETypes: Set<String> = [
        "text/html", "application/xhtml+xml", "text/plain",
    ]

    // MARK: - Readable text

    static func clean(_ text: String) -> String {
        var result = text
        result = replacing(result, pattern: #"(?s)<!--.*?-->"#, with: " ")
        result = replacing(
            result,
            pattern: #"(?is)<(script|style|noscript|svg|head|nav|footer|aside|form|template|iframe|"#
                + #"button|select|textarea)[^>]*>.*?</\1>"#,
            with: " "
        )
        result = replacing(
            result,
            pattern: #"(?i)<(input|source|track|wbr)\b[^>]*>"#,
            with: " "
        )
        result = replacing(result, pattern: #"(?i)<br\s*/?>"#, with: "\n")
        result = replacing(
            result,
            pattern: #"(?i)</(p|div|li|h[1-6]|tr|section|article|blockquote|main|header|footer)>"#,
            with: "\n"
        )
        result = replacing(result, pattern: #"(?s)<[^>]+>"#, with: " ")
        result = decodeEntities(result)
        result = replacing(result, pattern: #"[\t\x{00A0} ]+"#, with: " ")
        // Tags became spaces: "Spain , France" and "( 2026 )".
        result = replacing(result, pattern: #" +([,.;:!?)\]»])"#, with: "$1")
        result = replacing(result, pattern: #"([(\[«]) +"#, with: "$1")
        result = replacing(result, pattern: #"\n[ \t]*\n+"#, with: "\n\n")
        result = replacing(result, pattern: #"[ \t]+\n"#, with: "\n")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Prefer the document's main content block; fall back to the whole page
    /// when the semantic element is missing or suspiciously small.
    static func readableText(from html: String) -> String {
        for pattern in [
            #"(?is)<main\b[^>]*>(.*?)</main>"#,
            #"(?is)<article\b[^>]*>(.*?)</article>"#,
        ] {
            guard let candidate = firstCapture(in: html, pattern: pattern) else { continue }
            let cleaned = clean(candidate)
            if cleaned.count >= 200 { return cleaned }
        }
        return clean(html)
    }

    static func title(from html: String) -> String {
        firstCapture(in: html, pattern: #"(?is)<title[^>]*>(.*?)</title>"#)
            .map(clean) ?? ""
    }

    /// Removes elements that can contain `<a>`-shaped strings but are not part
    /// of the visible result list. Used before search-result parsing.
    static func removingNonContent(_ html: String) -> String {
        var result = replacing(html, pattern: #"(?s)<!--.*?-->"#, with: " ")
        result = replacing(
            result,
            pattern: #"(?is)<(script|style|noscript|svg|head|template)[^>]*>.*?</\1>"#,
            with: " "
        )
        return result
    }

    static func removing(_ patterns: [String], from html: String) -> String {
        patterns.reduce(html) { replacing($0, pattern: $1, with: " ") }
    }

    // MARK: - Anchors and attributes

    static func anchors(in text: String) -> [Anchor] {
        captures(in: text, pattern: #"(?is)<a\b([^>]*)>(.*?)</a>"#).compactMap { groups in
            guard groups.count >= 2 else { return nil }
            return Anchor(attributes: groups[0], innerHTML: groups[1])
        }
    }

    /// Reads an attribute regardless of its position, quote style or the other
    /// attributes around it.
    static func attribute(_ name: String, in attributes: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        let pattern =
            #"(?is)(?:^|\s)\#(escaped)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))"#
        guard let groups = captures(in: attributes, pattern: pattern).first else {
            return nil
        }
        return groups.first { !$0.isEmpty }
    }

    static func captures(in text: String, pattern: String) -> [[String]] {
        guard let regex = regexes.regex(pattern) else { return [] }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).map { match in
            (1..<match.numberOfRanges).map { group in
                guard let range = Range(match.range(at: group), in: text) else {
                    return ""
                }
                return String(text[range])
            }
        }
    }

    static func ranges(in text: String, pattern: String) -> [Range<String.Index>] {
        guard let regex = regexes.regex(pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap {
            Range($0.range, in: text)
        }
    }

    private static func firstCapture(in text: String, pattern: String) -> String? {
        captures(in: text, pattern: pattern).first?.first
    }

    // MARK: - Charset

    static func isSupportedContentType(_ response: URLResponse?) -> Bool {
        guard let http = response as? HTTPURLResponse,
            let mime = http.mimeType?.lowercased(), !mime.isEmpty
        else { return true }
        return supportedMIMETypes.contains(mime)
    }

    static func isHTML(_ response: URLResponse?) -> Bool {
        guard let http = response as? HTTPURLResponse,
            let mime = http.mimeType?.lowercased(), !mime.isEmpty
        else { return true }
        return mime != "text/plain"
    }

    /// Decodes using the HTTP charset, then a `<meta charset>` hint, then UTF-8.
    /// Returns `nil` for a content type the reader should not treat as text.
    static func decode(_ data: Data, response: URLResponse?) -> String? {
        guard isSupportedContentType(response) else { return nil }
        let encoding = encoding(from: response) ?? metaEncoding(in: data) ?? .utf8
        return String(data: data, encoding: encoding)
            ?? String(decoding: data, as: UTF8.self)
    }

    private static func encoding(from response: URLResponse?) -> String.Encoding? {
        guard let http = response as? HTTPURLResponse,
            let name = http.textEncodingName, !name.isEmpty
        else { return nil }
        return encoding(named: name)
    }

    private static func metaEncoding(in data: Data) -> String.Encoding? {
        // ASCII tag names survive any single-byte encoding; Latin-1 never
        // fails, so the hint can be read before the real charset is known.
        guard let prefix = String(data: data.prefix(4_096), encoding: .isoLatin1)
        else { return nil }
        let pattern = #"(?i)<meta[^>]+charset\s*=\s*["']?\s*([a-zA-Z0-9._-]+)"#
        guard let name = captures(in: prefix, pattern: pattern).first?.first else {
            return nil
        }
        return encoding(named: name)
    }

    private static func encoding(named name: String) -> String.Encoding? {
        #if canImport(CoreFoundation)
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(
                name.trimmingCharacters(in: .whitespacesAndNewlines) as CFString)
            guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
            return String.Encoding(
                rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
        #else
            return nil
        #endif
    }

    // MARK: - Dates

    private static let months = [
        "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec",
    ]

    /// `2026-11-05T09:30:00+03:00` and `Thu, 05 Nov 2026 06:30:00 GMT` become
    /// `2026-11-05`, so a model can tell which page is newer. Anything else is
    /// kept short, as the page wrote it.
    static func day(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let day = captures(in: trimmed, pattern: #"^(\d{4}-\d{2}-\d{2})(?!\d)"#).first?.first {
            return day
        }
        if let parts = captures(in: trimmed, pattern: #"(?<!\d)(\d{1,2}) ([A-Za-z]{3})[a-z]* (\d{4})(?!\d)"#).first,
            let day = Int(parts[0]), let month = months.firstIndex(of: parts[1].lowercased())
        {
            return String(format: "%@-%02d-%02d", parts[2], month + 1, day)
        }
        return String(trimmed.prefix(32))
    }

    // MARK: - Regex helpers

    private static let regexes = RegexCache()

    private static func replacing(
        _ text: String, pattern: String, with template: String
    ) -> String {
        guard let regex = regexes.regex(pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(
            in: text, range: range, withTemplate: template)
    }

    /// `&amp;` comes last: `&amp;lt;` is the text "&lt;", not a tag.
    private static let namedEntities = [
        ("&quot;", "\""), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "),
        ("&laquo;", "«"), ("&raquo;", "»"), ("&ldquo;", "“"), ("&rdquo;", "”"),
        ("&lsquo;", "‘"), ("&rsquo;", "’"), ("&mdash;", "—"), ("&ndash;", "–"),
        ("&hellip;", "…"), ("&deg;", "°"), ("&times;", "×"), ("&amp;", "&"),
    ]

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = decodeNumericEntities(text)
        for (entity, replacement) in namedEntities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        return result
    }

    /// One pass: a long article has thousands of these, and replacing them in
    /// place moved the rest of the text every time.
    private static func decodeNumericEntities(_ text: String) -> String {
        guard let regex = regexes.regex("&#(x[0-9A-Fa-f]+|[0-9]+);") else { return text }
        let source = text as NSString
        let result = NSMutableString()
        var position = 0
        for match in regex.matches(
            in: text, range: NSRange(location: 0, length: source.length))
        {
            let raw = source.substring(with: match.range(at: 1)).lowercased()
            let value = raw.hasPrefix("x") ? UInt32(raw.dropFirst(), radix: 16) : UInt32(raw)
            guard let value, let scalar = UnicodeScalar(value) else { continue }
            result.append(
                source.substring(
                    with: NSRange(location: position, length: match.range.location - position)))
            result.append(String(Character(scalar)))
            position = match.range.upperBound
        }
        result.append(source.substring(from: position))
        return result as String
    }
}

/// The same handful of patterns is compiled for every page; keep them once.
/// Tool calls run one at a time, but the lock also covers concurrent previews
/// and smoke tests.
private nonisolated final class RegexCache: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: NSRegularExpression] = [:]

    func regex(_ pattern: String) -> NSRegularExpression? {
        lock.lock()
        if let cached = values[pattern] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard
            let regex = try? NSRegularExpression(
                pattern: pattern,
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            )
        else { return nil }

        lock.lock()
        values[pattern] = regex
        lock.unlock()
        return regex
    }
}
