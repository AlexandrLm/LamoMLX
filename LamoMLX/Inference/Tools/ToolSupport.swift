import Foundation
import MLXLMCommon

/// Small pieces shared by every network tool.
nonisolated enum ToolSupport {
    static func fetch(_ url: URL) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("MLXChat/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("ru,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse,
            !(200..<300).contains(http.statusCode)
        {
            throw ToolFailure.httpStatus(http.statusCode)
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

nonisolated enum ToolFailure: LocalizedError {
    case badURL
    case httpStatus(Int)
    case emptyPage
    case unknownTool(String)

    var errorDescription: String? {
        switch self {
        case .badURL:
            return "Некорректная ссылка."
        case .httpStatus(let code):
            return "Сервер ответил кодом \(code)."
        case .emptyPage:
            return "На странице не нашлось текста."
        case .unknownTool(let name):
            return "Неизвестный инструмент: \(name)."
        }
    }
}
