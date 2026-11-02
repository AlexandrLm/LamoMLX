import Foundation
import MLXLMCommon

/// Reads the readable text of a web page and detects links in user messages.
nonisolated enum LinkReaderTool {
    struct Input: Codable, Sendable {
        let url: String
    }

    static let definition = Tool<Input, String>(
        name: AgentToolName.openLink.rawValue,
        description:
            "Открыть страницу по ссылке и прочитать её текст. Используй, когда пользователь прислал URL или нужно изучить найденную страницу.",
        parameters: [
            .required(
                "url", type: .string,
                description: "Полная http(s)-ссылка на страницу.")
        ],
        handler: { input in
            try await read(string: input.url)
        }
    )

    static func execute(_ call: ToolCall) async throws -> String {
        try await call.execute(with: definition)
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
        guard let url = URL(string: raw),
            let scheme = url.scheme?.lowercased(),
            ["http", "https"].contains(scheme),
            let host = url.host,
            !isPrivateHost(host)
        else { return nil }
        return url
    }

    static func read(string: String) async throws -> String {
        guard let url = normalizedURL(string) else { throw ToolFailure.badURL }
        return try await read(url: url)
    }

    static func read(url: URL) async throws -> String {
        guard let scheme = url.scheme?.lowercased(),
            ["http", "https"].contains(scheme),
            let host = url.host,
            !isPrivateHost(host)
        else { throw ToolFailure.badURL }

        let (data, response) = try await ToolSupport.fetch(url)
        let finalURL = response.url ?? url
        let html = String(decoding: data.prefix(1_500_000), as: UTF8.self)
        let title = ToolSupport.shortened(WebText.title(from: html), limit: 180)
        let body = WebText.clean(html)

        guard body.count >= 40 else { throw ToolFailure.emptyPage }
        return """
            Заголовок: \(title.isEmpty ? "без названия" : title)
            Ссылка: \(finalURL.absoluteString)

            \(String(body.prefix(3500)))
            """
    }

    private static func normalizedURL(_ string: String) -> URL? {
        var value = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.contains("://") {
            value = "https://\(value)"
        }
        guard let url = URL(string: value),
            let scheme = url.scheme?.lowercased(),
            ["http", "https"].contains(scheme),
            let host = url.host,
            !isPrivateHost(host)
        else { return nil }
        return url
    }

    private static func isPrivateHost(_ host: String) -> Bool {
        let value = host.lowercased()
        return value == "localhost"
            || value == "0.0.0.0"
            || value == "::1"
            || value.hasSuffix(".local")
            || value.hasPrefix("127.")
            || value.hasPrefix("10.")
            || value.hasPrefix("192.168.")
            || value.hasPrefix("169.254.")
    }
}
