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
