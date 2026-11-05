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
}
