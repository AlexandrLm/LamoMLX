import Foundation

/// A search result on its way to the model: what the service said about the
/// page and, once it is read, the page itself.
nonisolated struct FoundPage: Sendable, Equatable {
    let title: String
    let url: String
    let snippet: String
    var published: String?
    var text = ""

    /// What reading the page adds to the result.
    struct Content: Sendable {
        let text: String
        var published: String?
    }

    var domain: String {
        let host = URL(string: url)?.host?.lowercased() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

nonisolated extension [FoundPage] {
    /// Reads the first pages at once, so the model gets text instead of
    /// guessing which link to open. A page that is slow or unreadable keeps
    /// its snippet; the rest do not wait for it.
    func reading(
        first count: Int, within limit: Duration,
        load: @escaping @Sendable (FoundPage) async throws -> FoundPage.Content
    ) async -> [FoundPage] {
        var pages = self
        await withTaskGroup(of: (Int, FoundPage.Content?)?.self) { group in
            for (index, page) in prefix(count).enumerated() where page.text.isEmpty {
                group.addTask { (index, try? await load(page)) }
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            var waiting = prefix(count).count { $0.text.isEmpty }
            while waiting > 0, let result = await group.next(), let (index, content) = result {
                if let content {
                    pages[index].text = content.text
                    pages[index].published = content.published ?? pages[index].published
                }
                waiting -= 1
            }
            group.cancelAll()
        }
        return pages
    }
}
