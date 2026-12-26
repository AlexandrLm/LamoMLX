import Foundation
import MLXLMCommon

/// Dispatches the file tools. It never touches the live project: every
/// mutation goes through `AgentRunContext` into the staging workspace.
nonisolated struct AgentFileToolSet: AgentToolSet {
    /// A small model picks the right tool more often when there are few. With
    /// every file in the prompt there is nothing to list or search; reading
    /// stays, because models look at a file before they change it.
    private func tools(for editing: AgentEditing) -> [AgentFileToolName] {
        switch editing {
        case .patching: AgentFileToolName.allCases
        case .rewriting: [.readFile, .writeFile, .deleteFile]
        case .rewritingPage: [.writeFile, .deleteFile]
        }
    }

    func schemas(for editing: AgentEditing) -> [ToolSpec] {
        tools(for: editing).map { $0.schema(rewritingFiles: editing != .patching) }
    }

    func names(for editing: AgentEditing) -> [String] {
        tools(for: editing).map(\.rawValue)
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
            case .deleteFile:
                return try DeleteFileTool.perform(call, context: context)
            }
        } catch let error as AgentRuntimeError {
            if case .patchNotFound(let path, let line) = error {
                return PatchFileTool.mismatch(error, path: path, near: line, context: context)
            }
            return .failure(error)
        } catch {
            return AgentToolOutcome(
                text: "ERROR: \(error.localizedDescription)",
                isError: true)
        }
    }

    /// The file or the query a step is about. Content and patch bodies are
    /// deliberately excluded. Empty when the call names nothing.
    static func detail(for call: ToolCall) -> String {
        guard let name = AgentFileToolName(rawValue: call.function.name) else {
            return ToolSupport.shortened(call.function.name, limit: 110)
        }
        switch name {
        case .listFiles:
            return ToolSupport.shortened(
                AgentToolArguments(call: call).optional("glob") ?? "", limit: 110)
        case .readFile, .writeFile, .patchFile, .deleteFile:
            let path = AgentToolArguments(call: call).optional("path") ?? ""
            return ToolSupport.shortened(
                AgentWorkspace.validatedPath(path) ?? path, limit: 110)
        case .searchFiles:
            return ToolSupport.shortened(
                AgentToolArguments(call: call).optional("query") ?? "", limit: 110)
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
        case .readFile, .writeFile, .patchFile, .deleteFile:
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
    case deleteFile = "delete_file"

    /// Changes the project, as opposed to looking at it.
    var isEdit: Bool {
        switch self {
        case .writeFile, .patchFile, .deleteFile: true
        case .listFiles, .readFile, .searchFiles: false
        }
    }

    func schema(rewritingFiles: Bool) -> ToolSpec {
        switch self {
        case .listFiles: return ListFilesTool.definition.schema
        case .readFile: return ReadFileTool.definition.schema
        case .searchFiles: return SearchFilesTool.definition.schema
        case .writeFile: return WriteFileTool.definition(rewritingFiles: rewritingFiles).schema
        case .patchFile: return PatchFileTool.definition.schema
        case .deleteFile: return DeleteFileTool.definition.schema
        }
    }
}
