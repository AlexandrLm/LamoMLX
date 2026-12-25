import Foundation
import MLXLMCommon

/// Small pieces shared by every network tool.
nonisolated enum ToolSupport {
    /// Enough for a long article, small enough that a hostile response cannot
    /// exhaust memory before it is parsed.
    static let maxResponseBytes = 1_500_000

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    static func fetch(
        _ url: URL,
        maxBytes: Int = maxResponseBytes,
        timeout: TimeInterval = 15
    ) async throws -> (Data, URLResponse) {
        try await fetch(URLRequest(url: url), maxBytes: maxBytes, timeout: timeout)
    }

    /// `followsRedirects` is off for a request that carries the user's key: it
    /// must not reach another server.
    static func fetch(
        _ request: URLRequest,
        maxBytes: Int = maxResponseBytes,
        timeout: TimeInterval = 15,
        followsRedirects: Bool = true
    ) async throws -> (Data, URLResponse) {
        let longestWait: TimeInterval = 3
        var attempt = 0
        while true {
            do {
                return try await fetchOnce(
                    request, maxBytes: maxBytes, timeout: timeout,
                    followsRedirects: followsRedirects)
            } catch let failure as ToolFailure
                where failure.isRetryable && attempt == 0
                && (failure.retryDelay ?? 0) <= longestWait
            {
                attempt += 1
                let delay = max(0, failure.retryDelay ?? 0.6)
                try await Task.sleep(
                    nanoseconds: UInt64(delay * 1_000_000_000))
            } catch let error as URLError
                where attempt == 0 && isTransient(error) {
                attempt += 1
                try await Task.sleep(nanoseconds: 600_000_000)
            }
        }
    }

    /// DNS/connection hiccups are worth one more attempt; cancellation and
    /// TLS failures are not.
    private static func isTransient(_ error: URLError) -> Bool {
        switch error.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost,
            .cannotFindHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    private static func fetchOnce(
        _ original: URLRequest,
        maxBytes: Int,
        timeout: TimeInterval,
        followsRedirects: Bool
    ) async throws -> (Data, URLResponse) {
        // Validate both the URL syntax and every resolved address before the
        // request leaves the device. URLSession resolves the name again, so a
        // DNS-rebinding race remains a residual risk; closing it would require
        // connecting to the validated address with a custom TLS stack.
        guard let url = original.url, NetworkSafety.isAllowed(url), let host = url.host,
            await NetworkSafety.isPublicHost(host)
        else { throw ToolFailure.blockedURL }

        var request = original
        request.timeoutInterval = timeout
        request.setValue("MLXChat/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("ru,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        request.setValue(
            "text/html,application/xhtml+xml,text/plain;q=0.9,*/*;q=0.8",
            forHTTPHeaderField: "Accept")

        let delegate = SafeFetchDelegate(
            maxBytes: maxBytes, redirects: followsRedirects ? 5 : 0)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: delegate)
        } catch {
            if delegate.exceededLimit { throw ToolFailure.responseTooLarge }
            throw error
        }
        if delegate.exceededLimit { throw ToolFailure.responseTooLarge }

        if let http = response as? HTTPURLResponse {
            if let header = http.value(forHTTPHeaderField: "Content-Length"),
                let expected = Int(header), expected > maxBytes
            {
                throw ToolFailure.responseTooLarge
            }
            if http.statusCode == 429 {
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
                    .flatMap(Double.init)
                throw ToolFailure.rateLimited(retryAfter: retryAfter)
            }
            guard (200..<300).contains(http.statusCode) else {
                throw ToolFailure.httpStatus(http.statusCode)
            }
        }
        return (data, response)
    }

    static func stringArgument(for call: ToolCall, key: String) -> String {
        guard let raw = call.function.arguments[key] else { return "" }
        switch raw {
        case .string(let value):
            return value
        case .int(let value):
            return String(value)
        case .double(let value):
            return String(value)
        case .bool(let value):
            return String(value)
        default:
            return ""
        }
    }

    static func shortened(_ text: String, limit: Int) -> String {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > limit else { return cleaned }
        return String(cleaned.prefix(max(0, limit - 1))) + "…"
    }

    // MARK: - URL canonicalization

    /// Strips fragments, `www.`, trailing slashes and tracking parameters so
    /// the same page is not treated as several search results or cached twice.
    static func canonicalKey(for url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url.absoluteString }

        components.fragment = nil
        components.scheme = components.scheme?.lowercased()
        components.host = normalizedHost(components.host)

        var path = components.path
        if path == "/" {
            path = ""
        } else if path.hasSuffix("/") {
            path.removeLast()
        }
        components.path = path

        if let items = components.queryItems {
            let kept = items
                .filter { !isTrackingParameter($0.name) }
                .sorted { lhs, rhs in
                    if lhs.name != rhs.name { return lhs.name < rhs.name }
                    return (lhs.value ?? "") < (rhs.value ?? "")
                }
            components.queryItems = kept.isEmpty ? nil : kept
        }

        return components.string ?? url.absoluteString
    }

    /// Only parameters known to be analytics/referral noise are removed;
    /// content-bearing query parameters such as `?id=` are preserved.
    static func isTrackingParameter(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix("utm_") { return true }
        return [
            "fbclid", "gclid", "yclid", "mc_cid", "mc_eid", "igshid",
            "_ga", "_gl",
        ].contains(lower)
    }

    private static func normalizedHost(_ host: String?) -> String? {
        guard let host else { return nil }
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }
}

/// Per-task delegate: checks every redirect hop before it is followed and
/// cancels the task once the body grows past the cap.
nonisolated private final class RedirectCompletion: @unchecked Sendable {
    private let handler: (URLRequest?) -> Void

    init(_ handler: @escaping (URLRequest?) -> Void) {
        self.handler = handler
    }

    func call(_ request: URLRequest?) {
        handler(request)
    }
}

private final class SafeFetchDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maxBytes: Int
    private let lock = NSLock()
    private var redirectsLeft: Int
    private var receivedBytes = 0
    private var exceeded = false

    init(maxBytes: Int, redirects: Int) {
        self.maxBytes = maxBytes
        redirectsLeft = redirects
    }

    var exceededLimit: Bool {
        lock.lock()
        defer { lock.unlock() }
        return exceeded
    }

    // The async variant crashes Swift 6.4 during SIL generation, so keep the
    // completion-handler form and resolve the new host off the delegate queue.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let hasBudget: Bool = withLock {
            guard redirectsLeft > 0 else { return false }
            redirectsLeft -= 1
            return true
        }
        guard hasBudget, let url = request.url, let host = url.host,
            NetworkSafety.isAllowed(url)
        else {
            completionHandler(nil)
            return
        }

        // The completion handler is not Sendable, but URLSession expects it to
        // be callable from any queue exactly once. Box it so the redirect
        // check can resolve the new host off the delegate queue.
        let completion = RedirectCompletion(completionHandler)
        Task {
            let isPublic = await NetworkSafety.isPublicHost(host)
            completion.call(isPublic ? request : nil)
        }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data
    ) {
        let overflow: Bool = withLock {
            receivedBytes += data.count
            if receivedBytes > maxBytes { exceeded = true }
            return exceeded
        }
        if overflow { dataTask.cancel() }
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

nonisolated enum ToolFailure: LocalizedError {
    case badURL
    case blockedURL
    case httpStatus(Int)
    case rateLimited(retryAfter: TimeInterval?)
    case emptyPage
    case responseTooLarge
    case unsupportedContent(String)
    case unknownTool(String)
    case toolDisabled(String)

    /// Transient failures are retried once. A 403 is a policy decision and is
    /// deliberately not retried.
    var isRetryable: Bool {
        switch self {
        case .rateLimited:
            return true
        case .httpStatus(let code):
            return (500..<600).contains(code)
        default:
            return false
        }
    }

    var retryDelay: TimeInterval? {
        if case .rateLimited(let retryAfter) = self { return retryAfter }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .badURL:
            return String(localized: "Некорректная ссылка.")
        case .blockedURL:
            return String(localized: "Ссылка ведёт в локальную сеть или на недопустимый адрес.")
        case .httpStatus(let code):
            return String(localized: "Сервер ответил кодом \(code).")
        case .rateLimited(let retryAfter):
            if let retryAfter {
                return
                    String(localized: "Слишком много запросов. Повторите через \(Int(retryAfter.rounded(.up))) с.")
            }
            return String(localized: "Слишком много запросов. Попробуйте позже.")
        case .emptyPage:
            return String(localized: "На странице не нашлось текста.")
        case .responseTooLarge:
            return String(localized: "Ответ оказался слишком большим.")
        case .unsupportedContent(let type):
            return String(localized: "Формат страницы не поддерживается: \(type).")
        case .unknownTool(let name):
            return String(localized: "Неизвестный инструмент: \(name).")
        case .toolDisabled(let name):
            return String(localized: "Инструмент отключён: \(name).")
        }
    }
}
