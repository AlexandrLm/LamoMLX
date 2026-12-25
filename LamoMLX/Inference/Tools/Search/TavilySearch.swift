import Foundation

/// Search of the whole web with the user's own key. The service sends the text
/// of the pages along, so the app does not visit them.
nonisolated enum TavilySearch {
    static let signUpURL = URL(string: "https://app.tavily.com")!

    static func pages(
        for query: String, freshness: WebSearchTool.Freshness?, safeSearch: Bool, key: String
    ) async throws -> [FoundPage] {
        let request = try request(
            for: query, freshness: freshness, safeSearch: safeSearch, key: key)
        do {
            return try parse(await ToolSupport.fetch(request, followsRedirects: false).0)
        } catch ToolFailure.httpStatus(let code) where code == 401 || code == 403 {
            throw WebSearchTool.SearchFailure.invalidKey
        } catch ToolFailure.httpStatus(let code) where code == 432 || code == 433 {
            throw WebSearchTool.SearchFailure.quotaReached
        }
    }

    static func request(
        for query: String, freshness: WebSearchTool.Freshness?, safeSearch: Bool, key: String
    ) throws -> URLRequest {
        struct Body: Encodable {
            let query: String
            let max_results = 5
            let include_raw_content = "text"
            let include_published_date = true
            let safe_search: Bool
            let time_range: String?
        }
        var request = URLRequest(url: URL(string: "https://api.tavily.com/search")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        #if DEBUG
            // Lets a smoke test check the answers without anyone's key. The
            // service offers this mode for trying it out, not for apps.
            if key == keylessTestKey {
                request.setValue("keyless", forHTTPHeaderField: "X-Tavily-Access-Mode")
            }
        #endif
        if request.value(forHTTPHeaderField: "X-Tavily-Access-Mode") == nil {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(
            Body(query: query, safe_search: safeSearch, time_range: freshness?.rawValue))
        return request
    }

    #if DEBUG
        static let keylessTestKey = "keyless-smoke-test"
    #endif

    static func parse(_ data: Data) throws -> [FoundPage] {
        struct Response: Decodable {
            struct Item: Decodable {
                let title: String?
                let url: String
                let content: String?
                let raw_content: String?
                let published_date: String?
            }
            let results: [Item]
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw WebSearchTool.SearchFailure.invalidResponse
        }
        return response.results.compactMap { item in
            guard let url = URL(string: item.url), NetworkSafety.isAllowed(url) else { return nil }
            let content = item.content ?? ""
            return FoundPage(
                title: ToolSupport.shortened(item.title ?? url.host ?? "", limit: 180),
                url: item.url,
                snippet: ToolSupport.shortened(content, limit: PassagePicker.windowSize),
                published: item.published_date.flatMap(WebText.day),
                text: item.raw_content ?? content)
        }
    }
}
