import Foundation

/// Every failure the file tools can report. Messages are model-facing, so they
/// stay in English, fit on one line and always name the next action.
nonisolated enum AgentRuntimeError: Error, Equatable, Sendable {
    case invalidPath
    case notFound(path: String, suggestion: String?)
    case notRead(String)
    case stale(String)
    case patchNotFound(String)
    case patchAmbiguous(path: String, count: Int)
    case tooLarge(path: String, bytes: Int, limit: Int)
    case patchTooLarge(characters: Int, limit: Int)
    case quotaExceeded
    case binary(String)
    case unsupportedExtension(String)
    case emptyPatch
    case emptyQuery
    case unknownTool(String)
    case alreadyApplied(String)
    case alreadyWritten(String)
    case toolBudgetExhausted
    case outputLimitReached
    case timeLimitReached

    static let allowedExtensions = [
        "html", "htm", "css", "js", "mjs", "json", "svg", "md", "txt",
    ]

    /// Validation failures are errors. Budget and time stops are instructions:
    /// the model should answer instead of retrying, so they are not shown as a
    /// failed tool call.
    var isError: Bool {
        switch self {
        case .alreadyApplied, .alreadyWritten, .toolBudgetExhausted,
            .outputLimitReached, .timeLimitReached:
            return false
        default:
            return true
        }
    }

    var message: String {
        switch self {
        case .invalidPath:
            return
                "ERROR: path escapes the project folder. Use a relative path such as app.js."
        case .notFound(let path, let suggestion):
            if let suggestion {
                return
                    "ERROR: \(path) does not exist. Did you mean \"\(suggestion)\"?"
            }
            return "ERROR: \(path) does not exist. Call list_files first."
        case .notRead(let path):
            return
                "ERROR: \(path) has not been read in this turn. Call read_file before writing."
        case .stale(let path):
            return
                "ERROR: \(path) changed after it was read. Read it again before writing."
        case .patchNotFound(let path):
            return
                "ERROR: the \"old\" fragment was not found in \(path). Read the file and copy the exact text, including indentation."
        case .patchAmbiguous(let path, let count):
            return
                "ERROR: the \"old\" fragment occurs \(count) times in \(path). Include more surrounding lines so it is unique."
        case .tooLarge(let path, let bytes, let limit):
            return
                "ERROR: \(path) is \(Self.grouped(bytes)) bytes; the limit is \(Self.grouped(limit)). Split the change into smaller patches."
        case .patchTooLarge(let characters, let limit):
            return
                "ERROR: the patch is \(Self.grouped(characters)) characters; the limit is \(Self.grouped(limit)). Split the change into smaller patches."
        case .quotaExceeded:
            return
                "ERROR: the project limit of 32 files / 512 KB is reached. Delete or shorten a file first."
        case .binary(let path):
            return
                "ERROR: \(path) contains a NUL byte. Only UTF-8 text files are supported."
        case .unsupportedExtension(let path):
            let allowed = Self.allowedExtensions.joined(separator: ", ")
            return
                "ERROR: \(path) is not supported. Allowed: \(allowed)."
        case .emptyPatch:
            return
                "ERROR: the \"old\" fragment is empty. Provide the exact text to replace."
        case .emptyQuery:
            return
                "ERROR: search_files needs a non-empty query. Pass the text you are looking for."
        case .unknownTool(let name):
            return
                "ERROR: unknown tool \"\(name)\". Available: list_files, read_file, search_files, write_file, patch_file."
        case .alreadyApplied(let path):
            return
                "Already applied: this exact patch to \(path) was applied earlier in this turn."
        case .alreadyWritten(let path):
            return
                "Already written: \(path) already has this exact content; nothing changed."
        case .toolBudgetExhausted:
            return
                "STOP: the tool budget for this turn is exhausted.\nAnswer with what you changed and what remains, without new calls."
        case .outputLimitReached:
            return
                "STOP: tool output limit reached. Patch the file you already read,\nor answer without reading more files."
        case .timeLimitReached:
            return
                "STOP: the time limit for this turn is reached.\nAnswer with what you changed and what remains, without new calls."
        }
    }

    /// Adds thousands separators without depending on the user's locale: the
    /// text is read by the model, not displayed in the app.
    static func grouped(_ value: Int) -> String {
        let digits = String(max(0, value))
        var result = ""
        for (offset, character) in digits.reversed().enumerated() {
            if offset > 0, offset % 3 == 0 { result.append(",") }
            result.append(character)
        }
        return String(result.reversed())
    }
}
