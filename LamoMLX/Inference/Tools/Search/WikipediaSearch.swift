import Foundation

/// Search in Wikipedia through its public API. No key and no account; the
/// articles are CC BY-SA, so every answer keeps a link to its article.
nonisolated enum WikipediaSearch {
    static let maxArticles = 4

    static func pages(for query: String) async throws -> [FoundPage] {
        let language = SearchLanguage.code(for: query)
        let found = try await articles(for: query, language: language)
        // A small Wikipedia may have nothing on the subject.
        guard found.isEmpty, language != "en" else { return found }
        return try await articles(for: query, language: "en")
    }

    static func isArticle(_ page: FoundPage) -> Bool { articleURL(for: page) != nil }

    /// The article as readers see it. Unlike the plain-text extract it keeps
    /// the fact box and tables, where dates, scores and versions are.
    static func text(of page: FoundPage) async throws -> String {
        guard let url = articleURL(for: page) else { throw ToolFailure.badURL }
        let (data, _) = try await ToolSupport.fetch(url, maxBytes: 3_000_000, timeout: 8)
        return try articleText(data)
    }

    // MARK: - Requests

    static func searchURL(query: String, language: String) -> URL? {
        apiURL(language, [
            "action": "query", "generator": "search", "gsrsearch": query,
            "gsrlimit": String(maxArticles), "prop": "extracts|info", "inprop": "url",
            "exintro": "1", "explaintext": "1", "exlimit": String(maxArticles),
        ])
    }

    static func articleURL(for page: FoundPage) -> URL? {
        guard let url = URL(string: page.url), let host = url.host,
            host.hasSuffix(".wikipedia.org"), url.path.hasPrefix("/wiki/")
        else { return nil }
        return apiURL(String(host.prefix { $0 != "." }), [
            "action": "parse", "page": String(url.path.dropFirst("/wiki/".count)),
            "prop": "text", "redirects": "1", "disableeditsection": "1", "disabletoc": "1",
            "disablelimitreport": "1",
        ])
    }

    private static func apiURL(_ language: String, _ parameters: [String: String]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "\(language).wikipedia.org"
        components.path = "/w/api.php"
        components.queryItems =
            parameters.sorted { $0.key < $1.key }.map(URLQueryItem.init(name:value:))
            + [
                URLQueryItem(name: "format", value: "json"),
                URLQueryItem(name: "formatversion", value: "2"),
            ]
        // A plus sign is a space to the server, so "C++" needs it escaped.
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    private static func articles(for query: String, language: String) async throws -> [FoundPage] {
        guard let url = searchURL(query: query, language: language) else {
            throw WebSearchTool.SearchFailure.invalidRequest
        }
        let data: Data
        do {
            data = try await ToolSupport.fetch(url).0
        } catch let error as URLError where error.code == .cannotFindHost && language != "en" {
            return []
        }
        return try parse(data)
    }

    // MARK: - Parsing

    static func parse(_ data: Data) throws -> [FoundPage] {
        struct Response: Decodable {
            struct Query: Decodable { let pages: [Page] }
            struct Page: Decodable {
                let index: Int
                let title: String
                let fullurl: String
                let extract: String?
            }
            let query: Query?
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw WebSearchTool.SearchFailure.invalidResponse
        }
        return (response.query?.pages ?? []).sorted { $0.index < $1.index }.map { page in
            FoundPage(
                title: page.title, url: page.fullurl,
                snippet: ToolSupport.shortened(page.extract ?? "", limit: 400))
        }
    }

    static func articleText(_ data: Data) throws -> String {
        struct Response: Decodable {
            struct Parse: Decodable { let text: String }
            let parse: Parse?
        }
        guard let html = try? JSONDecoder().decode(Response.self, from: data).parse?.text else {
            throw WebSearchTool.SearchFailure.invalidResponse
        }
        // Lists of links to other articles close the page; some pages also
        // start with one, and that is not the end of the text.
        let middle = html.index(html.startIndex, offsetBy: html.count / 3)
        let links = html.range(of: "class=\"navbox", range: middle..<html.endIndex)
        let end = links.flatMap { html[..<$0.lowerBound].lastIndex(of: "<") }
        let body = end.map { String(html[..<$0]) } ?? html
        return WebText.clean(WebText.removing(bibliography, from: body))
    }

    private static let bibliography = [
        #"(?is)<ol[^>]*class="[^"]*references.*?</ol>"#,
        #"(?is)<sup[^>]*class="[^"]*(?:reference|noprint).*?</sup>"#,
    ]
}
