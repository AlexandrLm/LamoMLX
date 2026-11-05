import Foundation

/// A compact DEBUG trace of one tool call.
///
/// The line is meant for the Xcode console: it shows which tool the model
/// picked, the declared arguments after redaction, how long the handler ran,
/// its status and the size of the text returned to the model. It never writes
/// to disk and never sends anything anywhere.
nonisolated enum AgentToolTrace {
    enum Outcome: String, Sendable {
        case ok
        case error
        case cached
        case rejected
        case budget
    }

    struct Pending: Sendable {
        let name: String
        let arguments: [String: String]
        let start: ContinuousClock.Instant
    }

    /// Arguments longer than this are clipped so one trace line stays readable.
    private static let maxValueCharacters = 180
    private static let maxErrorCharacters = 160

    private static let sensitiveKeyFragments = [
        "token", "secret", "password", "passwd", "apikey", "api_key",
        "authorization", "cookie", "session", "credential",
    ]

    static func begin(name: String, arguments: [String: String]) -> Pending {
        Pending(
            name: name,
            arguments: sanitizedArguments(arguments),
            start: ContinuousClock.now
        )
    }

    static func finish(
        _ pending: Pending,
        outcome: Outcome,
        result: String? = nil,
        error: String? = nil
    ) {
        let line = format(
            name: pending.name,
            arguments: pending.arguments,
            outcome: outcome,
            duration: ContinuousClock.now - pending.start,
            resultBytes: result.map { $0.utf8.count },
            error: error
        )
        emit(line)
    }

    /// Builds one deterministic line; separated from `finish` so tests can
    /// inspect it without capturing the console.
    static func format(
        name: String,
        arguments: [String: String],
        outcome: Outcome,
        duration: Duration,
        resultBytes: Int?,
        error: String?
    ) -> String {
        var parts = ["[tool]", name.isEmpty ? "unknown" : name]
        parts.append("args={\(formattedArguments(arguments))}")
        parts.append("status=\(outcome.rawValue)")
        parts.append("duration=\(formattedDuration(duration))")
        if let resultBytes {
            parts.append("result=\(formattedBytes(resultBytes))")
        }
        if let error, !error.isEmpty {
            parts.append("error=\"\(flattened(error, limit: maxErrorCharacters))\"")
        }
        return parts.joined(separator: " ")
    }

    // MARK: - Redaction

    /// Keeps only printable single-line values. Keys that name credentials are
    /// replaced entirely; URLs additionally lose user info and secret query
    /// parameters.
    static func sanitizedArguments(_ arguments: [String: String]) -> [String: String] {
        arguments.reduce(into: [:]) { result, entry in
            result[entry.key] = sanitizedValue(entry.value, for: entry.key)
        }
    }

    static func sanitizedValue(_ value: String, for key: String) -> String {
        if isSensitive(key) { return "<redacted>" }
        if key.lowercased() == "url" { return sanitizedURL(value) }
        return flattened(value, limit: maxValueCharacters)
    }

    /// Removes credentials from a URL before it reaches the console.
    static func sanitizedURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard var components = URLComponents(string: trimmed) else {
            return flattened(trimmed, limit: maxValueCharacters)
        }
        if components.user != nil { components.user = "<redacted>" }
        if components.password != nil { components.password = "<redacted>" }
        if let items = components.queryItems {
            components.queryItems = items.map { item in
                isSensitive(item.name)
                    ? URLQueryItem(name: item.name, value: "<redacted>")
                    : item
            }
        }
        let result = components.string ?? trimmed
        return flattened(result, limit: maxValueCharacters)
    }

    private static func isSensitive(_ key: String) -> Bool {
        let lower = key.lowercased()
        return sensitiveKeyFragments.contains { lower.contains($0) }
    }

    // MARK: - Formatting

    private static func formattedArguments(_ arguments: [String: String]) -> String {
        arguments.keys.sorted().map { key in
            "\(key)=\"\(flattened(arguments[key] ?? "", limit: maxValueCharacters))\""
        }.joined(separator: ", ")
    }

    private static func flattened(_ text: String, limit: Int) -> String {
        let singleLine = text
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .replacingOccurrences(of: "\"", with: "'")
        guard singleLine.count > limit else { return singleLine }
        return String(singleLine.prefix(max(0, limit - 1))) + "…"
    }

    private static func formattedDuration(_ duration: Duration) -> String {
        let milliseconds = max(0, milliseconds(duration))
        guard milliseconds >= 1_000 else { return "\(milliseconds)ms" }
        let seconds = String(
            format: "%.1f",
            locale: Locale(identifier: "en_US_POSIX"),
            Double(milliseconds) / 1_000
        )
        return "\(seconds)s"
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        let parts = duration.components
        return Int(parts.seconds) * 1_000
            + Int(parts.attoseconds / 1_000_000_000_000_000)
    }

    private static func formattedBytes(_ bytes: Int) -> String {
        guard bytes >= 1_024 else { return "\(bytes)B" }
        let kilobytes = String(
            format: "%.1f",
            locale: Locale(identifier: "en_US_POSIX"),
            Double(bytes) / 1_024
        )
        return "\(kilobytes)KB"
    }

    private static func emit(_ line: String) {
        #if DEBUG
            print(line)
        #endif
    }
}
