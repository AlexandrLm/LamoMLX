import Foundation

/// Every failure the file tools can report. Messages are model-facing, so they
/// stay in English, fit on one line and always name the next action.
nonisolated enum AgentRuntimeError: Error, Equatable, Sendable {
    case invalidPath
    case notFound(path: String, suggestion: String?)
    case notRead(String)
    case stale(String)
    case patchNotFound(String, nearLine: Int?)
    case patchAmbiguous(path: String, lines: [Int])
    /// A new name one letter away from a file that is already there.
    case lookalike(path: String, existing: String)
    case missingArgument(tool: String, name: String)
    case lastPage(String)
    case tooLarge(path: String, bytes: Int, limit: Int)
    case patchTooLarge(characters: Int, limit: Int)
    case quotaExceeded
    case binary(String)
    case unsupportedExtension(String)
    case emptyPatch
    /// "old" and "new" are equal.
    case samePatch(String)
    case emptyQuery
    case unknownTool(String)
    case alreadyApplied(String)
    case alreadyWritten(String)
    case alreadyRead(path: String, lines: ClosedRange<Int>)
    case toolLimitReached(String)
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
        case .alreadyApplied, .alreadyWritten, .alreadyRead, .toolLimitReached,
            .toolBudgetExhausted, .outputLimitReached, .timeLimitReached:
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
        case .patchNotFound(let path, let nearLine):
            let hint =
                nearLine.map {
                    "Similar text is at line \($0). Copy it exactly as it is in the file."
                } ?? "Read the file and copy the exact text."
            return "ERROR: the \"old\" fragment was not found in \(path). \(hint)"
        case .patchAmbiguous(let path, let lines):
            let places = lines.prefix(6).map(String.init).joined(separator: ", ")
            return
                "ERROR: the \"old\" fragment occurs \(lines.count) times in \(path) (lines \(places)). Include more surrounding lines so it is unique."
        case .lookalike(let path, let existing):
            return
                "ERROR: \(existing) already exists and \(path) looks like the same file. Use \(existing). If you do need a separate file, repeat this call."
        case .missingArgument(let tool, let name):
            return
                "ERROR: \(tool) was called without \"\(name)\". Repeat the call with every required argument."
        case .lastPage(let path):
            return
                "ERROR: \(path) is the only page of the app and cannot be deleted. Change it instead."
        case .tooLarge(let path, let bytes, let limit):
            return
                "ERROR: \(path) is \(Self.grouped(bytes)) bytes; the limit is \(Self.grouped(limit)). Split the change into smaller patches."
        case .patchTooLarge(let characters, let limit):
            return
                "ERROR: the patch is \(Self.grouped(characters)) characters; the limit is \(Self.grouped(limit)). Split the change into smaller patches."
        case .quotaExceeded:
            return
                "ERROR: the project limit of 32 files / 512 KB is reached. Delete a file you do not need or shorten one."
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
        case .samePatch(let path):
            return
                "ERROR: \"new\" is the same as \"old\", so \(path) was not changed. Put the corrected code into \"new\", or patch another place."
        case .emptyQuery:
            return
                "ERROR: search_files needs a non-empty query. Pass the text you are looking for."
        case .unknownTool(let name):
            return
                "ERROR: unknown tool \"\(name)\". Available: \(AgentFileToolName.allCases.map(\.rawValue).joined(separator: ", "))."
        case .alreadyApplied(let path):
            return
                "Already applied: this exact patch to \(path) was applied earlier in this turn."
        case .alreadyWritten(let path):
            return
                "Already written: \(path) already has this exact content; nothing changed."
        case .alreadyRead(let path, let lines):
            return
                "Already read: lines \(lines.lowerBound)–\(lines.upperBound) of \(path) are above and have not changed. Use them."
        case .toolLimitReached(let tool):
            return
                "STOP: \(tool) cannot be used again in this turn.\nWork with what you have, or answer."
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

extension AgentRuntimeError {
    /// The same failure for the person watching the agent work: a few words
    /// beside the file name, in the language of the app.
    var reason: String {
        switch self {
        case .invalidPath: String(localized: "неверный путь")
        case .notFound: String(localized: "файла нет")
        case .notRead: String(localized: "файл ещё не прочитан")
        case .stale: String(localized: "файл изменился")
        case .patchNotFound: String(localized: "фрагмент не найден")
        case .patchAmbiguous: String(localized: "фрагмент встречается несколько раз")
        case .lookalike: String(localized: "похожий файл уже есть")
        case .samePatch: String(localized: "ничего не изменилось")
        case .missingArgument, .emptyPatch, .emptyQuery: String(localized: "неполный вызов")
        case .lastPage: String(localized: "единственная страница")
        case .tooLarge, .patchTooLarge: String(localized: "слишком большой файл")
        case .quotaExceeded: String(localized: "проект заполнен")
        case .binary, .unsupportedExtension: String(localized: "такой файл не поддерживается")
        case .unknownTool: String(localized: "нет такого инструмента")
        case .alreadyApplied, .alreadyWritten, .alreadyRead: String(localized: "уже сделано")
        case .toolLimitReached, .toolBudgetExhausted, .outputLimitReached:
            String(localized: "лимит шагов")
        case .timeLimitReached: String(localized: "лимит времени")
        }
    }
}
