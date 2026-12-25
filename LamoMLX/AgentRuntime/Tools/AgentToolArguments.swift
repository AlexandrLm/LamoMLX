import Foundation
import MLXLMCommon

/// Reads the arguments of a file tool call. A missing argument is an error and
/// never an empty string: `write_file` without `content` must not empty the
/// file, `patch_file` without `new` must not delete the fragment.
nonisolated struct AgentToolArguments {
    let call: ToolCall

    /// Names small models use for the same thing.
    private static let aliases: [String: [String]] = [
        "path": ["file_path", "filepath", "file", "filename", "file_name", "name"],
        "content": ["contents", "text", "code", "file_text", "data"],
        "old": ["old_text", "old_string", "old_str", "search", "find"],
        "new": ["new_text", "new_string", "new_str", "replace", "replacement"],
        "query": ["pattern", "text", "q"],
    ]

    func required(_ key: String) throws -> String {
        guard let value = optional(key) else {
            throw AgentRuntimeError.missingArgument(tool: call.function.name, name: key)
        }
        return value
    }

    func optional(_ key: String) -> String? {
        let names = [key] + (Self.aliases[key] ?? [])
        for name in names {
            if let value = call.function.arguments[name].flatMap(Self.text) { return value }
        }
        return nil
    }

    func integer(_ key: String) -> Int? {
        guard let raw = optional(key)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        return Int(raw) ?? Double(raw).flatMap { Int(exactly: $0.rounded()) }
    }

    /// The content of a `.json` file often arrives as an object, not as text.
    private static func text(_ value: JSONValue) -> String? {
        switch value {
        case .string(let value): return value
        case .int(let value): return String(value)
        case .double(let value): return String(value)
        case .bool(let value): return String(value)
        case .null: return nil
        case .array, .object:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) }
        }
    }
}
