import Foundation
import MLXLMCommon

/// Dispatches the five file tools. It never touches the live project: every
/// mutation goes through `AgentRunContext` into the staging workspace.
nonisolated struct AgentFileToolSet: AgentToolSet {
    var schemas: [ToolSpec] {
        AgentFileToolName.allCases.map(\.schema)
    }

    func execute(
        _ call: ToolCall,
        context: AgentRunContext
    ) async -> AgentToolOutcome {
        guard let name = AgentFileToolName(rawValue: call.function.name) else {
            return .failure(.unknownTool(call.function.name))
        }

        switch context.beginCall(name) {
        case .denied(let error):
            return .stop(error)
        case .allowed:
            break
        }

        do {
            switch name {
            case .listFiles:
                return ListFilesTool.perform(call, context: context)
            case .readFile:
                return try ReadFileTool.perform(call, context: context)
            case .searchFiles:
                return try SearchFilesTool.perform(call, context: context)
            case .writeFile:
                return try WriteFileTool.perform(call, context: context)
            case .patchFile:
                return try PatchFileTool.perform(call, context: context)
            }
        } catch let error as AgentRuntimeError {
            return .failure(error)
        } catch {
            return AgentToolOutcome(
                text: "ERROR: \(error.localizedDescription)",
                isError: true)
        }
    }

    /// Short label for the running activity row. Content and patch bodies are
    /// deliberately excluded.
    static func detail(for call: ToolCall) -> String {
        guard let name = AgentFileToolName(rawValue: call.function.name) else {
            return ToolSupport.shortened(call.function.name, limit: 110)
        }
        switch name {
        case .listFiles:
            let glob = ToolSupport.stringArgument(for: call, key: "glob")
            return glob.isEmpty
                ? "project" : ToolSupport.shortened(glob, limit: 110)
        case .readFile, .writeFile, .patchFile:
            let path = ToolSupport.stringArgument(for: call, key: "path")
            return path.isEmpty
                ? call.function.name : ToolSupport.shortened(path, limit: 110)
        case .searchFiles:
            let query = ToolSupport.stringArgument(for: call, key: "query")
            return query.isEmpty
                ? call.function.name : ToolSupport.shortened(query, limit: 110)
        }
    }

    /// Declared keys only, so a malformed call cannot smuggle arbitrary text
    /// into the debug trace. File contents are never logged.
    static func traceArguments(for call: ToolCall) -> [String: String] {
        guard let name = AgentFileToolName(rawValue: call.function.name) else {
            return [:]
        }
        let keys: [String]
        switch name {
        case .listFiles:
            keys = ["glob"]
        case .readFile, .writeFile, .patchFile:
            keys = ["path"]
        case .searchFiles:
            keys = ["query", "prefix"]
        }

        var values: [String: String] = [:]
        for key in keys {
            let value = ToolSupport.stringArgument(for: call, key: key)
            if !value.isEmpty { values[key] = value }
        }
        return values
    }
}
import Foundation
import MLXLMCommon

/// Stable tool names. The raw value is what the model sees and what the
/// dispatcher receives, so it must not be localized.
nonisolated enum AgentFileToolName: String, CaseIterable, Sendable {
    case listFiles = "list_files"
    case readFile = "read_file"
    case searchFiles = "search_files"
    case writeFile = "write_file"
    case patchFile = "patch_file"

    var schema: ToolSpec {
        switch self {
        case .listFiles: return ListFilesTool.definition.schema
        case .readFile: return ReadFileTool.definition.schema
        case .searchFiles: return SearchFilesTool.definition.schema
        case .writeFile: return WriteFileTool.definition.schema
        case .patchFile: return PatchFileTool.definition.schema
        }
    }
}
