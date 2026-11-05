import Foundation

/// One row of the project manifest. It deliberately carries no file content:
/// the prompt gets names, sizes and line counts, nothing else.
nonisolated struct AgentFileEntry: Identifiable, Equatable, Sendable {
    let path: String
    let lineCount: Int
    let byteCount: Int
    let kind: MiniAppFile.Kind
    let isEntry: Bool

    var id: String { path }

    var manifestLine: String {
        var parts = [
            path,
            lineCount == 1 ? "1 line" : "\(lineCount) lines",
        ]
        if isEntry { parts.append("entry") }
        return parts.joined(separator: " · ")
    }

    var sizeLabel: String { Self.humanSize(byteCount) }

    static func humanSize(_ bytes: Int) -> String {
        guard bytes >= 1_024 else { return "\(bytes) B" }
        let value = Double(bytes) / 1_024
        return String(
            format: "%.1f KB",
            locale: Locale(identifier: "en_US_POSIX"),
            value)
    }

    /// A trailing newline terminates the last line; it does not start a new
    /// one. Empty files have zero lines.
    static func lineCount(in content: String) -> Int {
        lines(in: content).count
    }

    static func lines(in content: String) -> [String] {
        guard !content.isEmpty else { return [] }
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var result = normalized.components(separatedBy: "\n")
        if normalized.hasSuffix("\n") { result.removeLast() }
        return result
    }

    static func kind(for path: String) -> MiniAppFile.Kind {
        switch (path as NSString).pathExtension.lowercased() {
        case "html", "htm", "xhtml": return .html
        case "css": return .css
        case "js", "mjs": return .script
        default: return .other
        }
    }
}
