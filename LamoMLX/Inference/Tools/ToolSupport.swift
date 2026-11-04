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
        _ url: URL, maxBytes: Int = maxResponseBytes
    ) async throws -> (Data, URLResponse) {
        // Validate both the URL syntax and every resolved address before the
        // request leaves the device.
        guard NetworkSafety.isAllowed(url), let host = url.host,
            await NetworkSafety.isPublicHost(host)
        else { throw ToolFailure.blockedURL }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("MLXChat/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("ru,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        let delegate = SafeFetchDelegate(maxBytes: maxBytes)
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
        default:
            return ""
        }
    }

    static func shortened(_ text: String, limit: Int) -> String {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > limit else { return cleaned }
        return String(cleaned.prefix(max(0, limit - 1))) + "…"
    }
}

/// Per-task delegate: checks every redirect hop before it is followed and
/// cancels the task once the body grows past the cap.
private final class SafeFetchDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maxBytes: Int
    private let lock = NSLock()
    private var redirectsLeft = 5
    private var receivedBytes = 0
    private var exceeded = false

    init(maxBytes: Int) {
        self.maxBytes = maxBytes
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

        Task {
            let isPublic = await NetworkSafety.isPublicHost(host)
            completionHandler(isPublic ? request : nil)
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
    case emptyPage
    case responseTooLarge
    case unknownTool(String)

    var errorDescription: String? {
        switch self {
        case .badURL:
            return "Некорректная ссылка."
        case .blockedURL:
            return "Ссылка ведёт в локальную сеть или на недопустимый адрес."
        case .httpStatus(let code):
            return "Сервер ответил кодом \(code)."
        case .emptyPage:
            return "На странице не нашлось текста."
        case .responseTooLarge:
            return "Ответ оказался слишком большим."
        case .unknownTool(let name):
            return "Неизвестный инструмент: \(name)."
        }
    }
}
