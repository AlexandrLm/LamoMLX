import Foundation
import MLXLMCommon

/// Reads the readable text of a web page and detects links in user messages.
nonisolated enum LinkReaderTool {
    struct Input: Codable, Sendable {
        let url: String
    }

    /// Structured page: the formatted text goes to the model, the title and
    /// final URL become a source chip in the transcript.
    struct LinkPage: Codable, Sendable, Equatable {
        let title: String
        let url: String
        let text: String

        func formatted(maxCharacters: Int = 3_500) -> String {
            let limited = String(text.prefix(maxCharacters))
            let suffix = text.count > maxCharacters ? "…" : ""
            return """
                Заголовок: \(title.isEmpty ? String(localized: "без названия") : title)
                Ссылка: \(url)

                \(limited)\(suffix)
                """
        }
    }

    private static let maxStoredCharacters = 12_000
    private static let cache = LinkPageCache()

    static let definition = Tool<Input, String>(
        name: AgentToolName.openLink.rawValue,
        description:
            "Открыть страницу по ссылке и прочитать её текст. "
            + "Используй, когда пользователь прислал URL или нужно изучить найденную страницу.",
        parameters: [
            .required(
                "url", type: .string,
                description: "Полная http(s)-ссылка на страницу.")
        ],
        handler: { input in
            try await read(string: input.url)
        }
    )

    static func execute(_ call: ToolCall) async throws -> LinkPage {
        let tool = Tool<Input, LinkPage>(
            schema: definition.schema,
            handler: { input in
                try await fetchPage(string: input.url)
            }
        )
        return try await call.execute(with: tool)
    }

    static func detail(for call: ToolCall) -> String {
        ToolSupport.shortened(
            ToolSupport.stringArgument(for: call, key: "url"),
            limit: 110
        )
    }

    /// The first web URL in a user message. A link is read automatically so a
    /// small model does not have to decide to call a tool just to see the page.
    static func firstURL(in text: String) -> URL? {
        guard
            let regex = try? NSRegularExpression(
                pattern: #"https?://[^\s<>"']+"#,
                options: [.caseInsensitive]
            )
        else { return nil }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
            let matchRange = Range(match.range, in: text)
        else { return nil }

        var raw = String(text[matchRange])
        while let last = raw.last, ".,;:!?)]}»\"'".contains(last) {
            raw.removeLast()
        }
        guard let url = URL(string: raw), NetworkSafety.isAllowed(url) else { return nil }
        return url
    }

    static func read(string: String) async throws -> String {
        try await fetchPage(string: string).formatted()
    }

    static func read(url: URL) async throws -> String {
        try await fetchPage(url: url).formatted()
    }

    static func fetchPage(string: String) async throws -> LinkPage {
        guard let url = normalizedURL(string) else { throw ToolFailure.badURL }
        return try await fetchPage(url: url)
    }

    static func fetchPage(
        url: URL,
        timeout: TimeInterval = 15
    ) async throws -> LinkPage {
        guard NetworkSafety.isAllowed(url) else { throw ToolFailure.badURL }

        let key = ToolSupport.canonicalKey(for: url)
        if let cached = await cache.value(for: key) { return cached }

        let (data, response) = try await ToolSupport.fetch(url, timeout: timeout)
        guard let html = WebText.decode(data, response: response) else {
            let type = (response as? HTTPURLResponse)?.mimeType ?? String(localized: "неизвестный")
            throw ToolFailure.unsupportedContent(type)
        }

        let finalURL = response.url ?? url
        let isHTML = WebText.isHTML(response)
        let title = isHTML
            ? ToolSupport.shortened(WebText.title(from: html), limit: 180)
            : ""
        let body = isHTML ? WebText.readableText(from: html) : html
        guard body.count >= 40 else { throw ToolFailure.emptyPage }

        let page = LinkPage(
            title: title,
            url: finalURL.absoluteString,
            text: String(body.prefix(maxStoredCharacters))
        )
        await cache.store(page, for: key)
        return page
    }

    private static func normalizedURL(_ string: String) -> URL? {
        var value = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.contains("://") {
            value = "https://\(value)"
        }
        guard let url = URL(string: value), NetworkSafety.isAllowed(url) else { return nil }
        return url
    }
}

/// Re-reading the same URL (automatic link preview, then an `open_link` call)
/// must not hit the network twice.
private actor LinkPageCache {
    private var entries: [String: (page: LinkReaderTool.LinkPage, date: Date)] = [:]
    private let ttl: TimeInterval = 120
    private let capacity = 8

    func value(for key: String) -> LinkReaderTool.LinkPage? {
        guard let entry = entries[key] else { return nil }
        guard Date().timeIntervalSince(entry.date) < ttl else {
            entries[key] = nil
            return nil
        }
        return entry.page
    }

    func store(_ page: LinkReaderTool.LinkPage, for key: String) {
        if entries.count >= capacity,
            let oldest = entries.min(by: { $0.value.date < $1.value.date })?.key
        {
            entries[oldest] = nil
        }
        entries[key] = (page, Date())
    }
}
