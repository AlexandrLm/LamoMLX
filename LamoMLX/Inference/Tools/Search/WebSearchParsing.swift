import Foundation

/// Result parsing for DuckDuckGo and SearXNG. Kept apart from the request
/// orchestration so the HTML and JSON shapes can change independently.
nonisolated extension WebSearchTool {
    // MARK: - DuckDuckGo parsing

    private static let resultBlockPattern =
        #"(?is)<div\b[^>]*\bclass\s*=\s*(?:"[^"]*\bresult\b[^"]*"|'[^']*\bresult\b[^']*')[^>]*>"#

    /// Parses results by blocks, so the title and snippet always belong to the
    /// same result and ads are discarded. Attribute order and extra CSS classes
    /// are accepted; DuckDuckGo changes both without notice.
    static func parseResults(_ html: String) -> [FoundPage] {
        let html = WebText.removingNonContent(html)
        let starts = WebText.ranges(in: html, pattern: resultBlockPattern)
        guard !starts.isEmpty else { return fallbackResults(html) }

        var candidates: [FoundPage] = []
        var seen = Set<String>()
        let limit = min(starts.count, maxParsedBlocks)

        for index in 0..<limit {
            let start = starts[index]
            let end = index + 1 < starts.count ? starts[index + 1].lowerBound : html.endIndex
            let block = String(html[start.lowerBound..<end])
            let startTag = String(html[start])
            if startTag.contains("result--ad") { continue }

            let anchors = WebText.anchors(in: block)
            guard
                let titleAnchor = anchors.first(where: {
                    classTokens(of: $0).contains("result__a")
                }),
                let href = WebText.attribute("href", in: titleAnchor.attributes),
                let url = allowedURL(decodeDuckDuckGoURL(href)),
                seen.insert(ToolSupport.canonicalKey(for: url)).inserted
            else { continue }

            let title = ToolSupport.shortened(
                WebText.clean(titleAnchor.innerHTML), limit: 180)
            guard !title.isEmpty else { continue }

            let snippet = anchors
                .first(where: { classTokens(of: $0).contains("result__snippet") })
                .map { WebText.clean($0.innerHTML) }
                .map { ToolSupport.shortened($0, limit: 280) } ?? ""

            candidates.append(
                FoundPage(title: title, url: url.absoluteString, snippet: snippet))
        }

        if !candidates.isEmpty { return selectPages(candidates) }
        return fallbackResults(html)
    }

    private static func fallbackResults(_ html: String) -> [FoundPage] {
        // A challenge page is not "no results"; surfacing an empty list lets
        // the caller distinguish the two.
        if isChallengePage(html) || html.contains("no-results") { return [] }

        var candidates: [FoundPage] = []
        var seen = Set<String>()
        for anchor in WebText.anchors(in: html) {
            guard let href = WebText.attribute("href", in: anchor.attributes),
                let url = allowedURL(href),
                seen.insert(ToolSupport.canonicalKey(for: url)).inserted
            else { continue }

            let title = ToolSupport.shortened(
                WebText.clean(anchor.innerHTML), limit: 180)
            guard !title.isEmpty else { continue }

            candidates.append(FoundPage(title: title, url: url.absoluteString, snippet: ""))
        }
        return selectPages(candidates)
    }

    private static func classTokens(of anchor: WebText.Anchor) -> Set<String> {
        guard let value = WebText.attribute("class", in: anchor.attributes) else {
            return Set()
        }
        return Set(value.split(whereSeparator: { $0.isWhitespace }).map(String.init))
    }

    /// Keeps the first two hits per domain, then fills the remaining slots from
    /// the overflow. Four snippets from one site are rarely useful.
    static func selectPages(_ candidates: [FoundPage]) -> [FoundPage] {
        var selected: [FoundPage] = []
        var overflow: [FoundPage] = []
        var perDomain: [String: Int] = [:]

        for hit in candidates {
            let domain = hit.domain.lowercased()
            if perDomain[domain, default: 0] < maxHitsPerDomain,
                selected.count < maxHits
            {
                selected.append(hit)
                perDomain[domain, default: 0] += 1
            } else {
                overflow.append(hit)
            }
        }

        for hit in overflow where selected.count < maxHits {
            selected.append(hit)
        }
        return selected
    }

    /// Only http(s), without local addresses and without the search engine's
    /// own service links.
    private static func allowedURL(_ string: String) -> URL? {
        guard let url = URL(string: string),
            NetworkSafety.isAllowed(url),
            let host = url.host?.lowercased(),
            host != "duckduckgo.com",
            !host.hasSuffix(".duckduckgo.com")
        else { return nil }
        return url
    }

    static func isChallengePage(_ html: String) -> Bool {
        html.contains("anomaly-modal")
            || html.contains("anomaly.js")
            || html.contains("bots use DuckDuckGo too")
            || html.contains("challenge-form")
    }

    private static func decodeDuckDuckGoURL(_ href: String) -> String {
        var value = href.replacingOccurrences(of: "&amp;", with: "&")
        if value.hasPrefix("//") {
            value = "https:\(value)"
        }
        if let components = URLComponents(string: value),
            let target = components.queryItems?.first(where: { $0.name == "uddg" })?.value
        {
            return target
        }
        return value
    }

    // MARK: - SearXNG parsing

    static func parseSearXNG(_ data: Data) throws -> [FoundPage] {
        struct Response: Decodable {
            struct Item: Decodable {
                let title: String?
                let url: String?
                let content: String?
                let publishedDate: String?
            }

            let results: [Item]?
        }

        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw SearchFailure.invalidResponse
        }

        var candidates: [FoundPage] = []
        var seen = Set<String>()
        for item in response.results ?? [] {
            guard let rawURL = item.url,
                let url = allowedURL(rawURL),
                seen.insert(ToolSupport.canonicalKey(for: url)).inserted
            else { continue }

            let title = ToolSupport.shortened(
                WebText.clean(item.title ?? ""), limit: 180)
            guard !title.isEmpty else { continue }

            let snippet = ToolSupport.shortened(
                WebText.clean(item.content ?? ""), limit: 280)
            candidates.append(
                FoundPage(
                    title: title, url: url.absoluteString, snippet: snippet,
                    published: item.publishedDate.flatMap(WebText.day)))
        }
        return selectPages(candidates)
    }
}
