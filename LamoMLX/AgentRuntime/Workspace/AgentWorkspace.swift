import Foundation

/// An in-memory copy of the chat's virtual folder. The agent only ever sees
/// this copy; the live `MiniAppProject` is updated after a successful turn.
nonisolated struct AgentWorkspace: Sendable {
    static let maxFileBytes = 65_536
    static let maxProjectBytes = 524_288
    static let maxFiles = 32
    static let maxManifestEntries = 64
    static let maxPathLength = 160
    static let maxPatchCharacters = 16_000

    private(set) var files: [String: String]
    private(set) var order: [String]

    init(project: MiniAppProject?) {
        var files: [String: String] = [:]
        var order: [String] = []

        for file in project?.files ?? [] {
            guard let path = Self.validatedPath(file.path) else { continue }
            if files[path] == nil { order.append(path) }
            files[path] = file.content
        }

        self.files = files
        self.order = order
    }

    var totalBytes: Int {
        files.values.reduce(0) { $0 + $1.utf8.count }
    }

    func fileExists(_ path: String) -> Bool {
        guard let path = Self.validatedPath(path) else { return false }
        return files[path] != nil
    }

    func read(_ path: String) throws -> String {
        guard let path = Self.validatedPath(path) else {
            throw AgentRuntimeError.invalidPath
        }
        guard let content = files[path] else {
            throw AgentRuntimeError.notFound(
                path: path, suggestion: suggestion(for: path))
        }
        guard !content.contains("\0") else {
            throw AgentRuntimeError.binary(path)
        }
        return content
    }

    mutating func write(_ path: String, content: String) throws {
        guard let path = Self.validatedPath(path) else {
            throw AgentRuntimeError.invalidPath
        }
        guard Self.extensionIsAllowed(path) else {
            throw AgentRuntimeError.unsupportedExtension(path)
        }
        guard !content.contains("\0") else {
            throw AgentRuntimeError.binary(path)
        }

        let bytes = content.utf8.count
        guard bytes <= Self.maxFileBytes else {
            throw AgentRuntimeError.tooLarge(
                path: path, bytes: bytes, limit: Self.maxFileBytes)
        }

        let existed = files[path] != nil
        guard existed || files.count < Self.maxFiles else {
            throw AgentRuntimeError.quotaExceeded
        }
        let updatedTotal = totalBytes - (files[path]?.utf8.count ?? 0) + bytes
        guard updatedTotal <= Self.maxProjectBytes else {
            throw AgentRuntimeError.quotaExceeded
        }

        if !existed { order.append(path) }
        files[path] = content
    }

    mutating func patch(_ path: String, old: String, new: String) throws {
        guard let path = Self.validatedPath(path) else {
            throw AgentRuntimeError.invalidPath
        }
        guard let content = files[path] else {
            throw AgentRuntimeError.notFound(
                path: path, suggestion: suggestion(for: path))
        }
        guard !old.isEmpty else {
            throw AgentRuntimeError.emptyPatch
        }
        guard old.count + new.count <= Self.maxPatchCharacters else {
            throw AgentRuntimeError.patchTooLarge(
                characters: old.count + new.count,
                limit: Self.maxPatchCharacters)
        }

        let occurrences = Self.occurrenceCount(of: old, in: content)
        guard occurrences > 0 else {
            throw AgentRuntimeError.patchNotFound(path)
        }
        guard occurrences == 1 else {
            throw AgentRuntimeError.patchAmbiguous(
                path: path, count: occurrences)
        }

        try write(
            path,
            content: content.replacingOccurrences(of: old, with: new))
    }

    func search(_ query: String, prefix: String? = nil) -> [AgentSearchHit] {
        var normalizedPrefix: String?
        if let prefix,
            !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            guard let path = Self.validatedPath(prefix) else { return [] }
            normalizedPrefix = path
        }
        return AgentTextSearch.search(
            files: files,
            query: query,
            prefix: normalizedPrefix)
    }

    func snapshot() -> [String: String] { files }

    func manifest() -> [AgentFileEntry] {
        let entryPath =
            order.first(where: { $0.lowercased() == "index.html" })
            ?? order.first(where: { $0.lowercased().hasSuffix("/index.html") })
            ?? order.first(where: {
                AgentFileEntry.kind(for: $0) == .html
            })

        let sorted = order
            .filter { files[$0] != nil }
            .sorted { lhs, rhs in
                if lhs == entryPath, rhs != entryPath { return true }
                if rhs == entryPath, lhs != entryPath { return false }
                return lhs.localizedStandardCompare(rhs) == .orderedAscending
            }

        return sorted.prefix(Self.maxManifestEntries).map { path in
            let content = files[path] ?? ""
            return AgentFileEntry(
                path: path,
                lineCount: AgentFileEntry.lineCount(in: content),
                kind: AgentFileEntry.kind(for: path),
                isEntry: path == entryPath)
        }
    }

    /// The closest existing path when a new name looks like a typo. Exact
    /// case-insensitive matches win; otherwise at most two edits are allowed.
    func suggestion(for path: String) -> String? {
        let lowered = path.lowercased()
        var best: (path: String, distance: Int)?

        for existing in files.keys {
            if existing.lowercased() == lowered { return existing }
            let distance = AgentTextSearch.levenshteinDistance(
                lowered, existing.lowercased())
            guard distance <= 2 else { continue }
            if let current = best {
                if distance < current.distance
                    || (distance == current.distance && existing < current.path)
                {
                    best = (existing, distance)
                }
            } else {
                best = (existing, distance)
            }
        }
        return best?.path
    }

    static func extensionIsAllowed(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return AgentRuntimeError.allowedExtensions.contains(ext)
    }

    /// Stricter than `MiniAppFile.normalizedPath`: absolute paths, backslashes,
    /// empty components and parent traversal are rejected instead of repaired.
    static func validatedPath(_ raw: String) -> String? {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, path.count <= maxPathLength else { return nil }

        while path.hasPrefix("./") { path.removeFirst(2) }
        guard !path.isEmpty else { return nil }
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0")
        else { return nil }
        guard !path.contains("//"), !path.hasSuffix("/") else { return nil }

        let components = path.split(
            separator: "/", omittingEmptySubsequences: false)
        guard
            components.allSatisfy({
                !$0.isEmpty && $0 != "." && $0 != ".."
            })
        else { return nil }

        guard let normalized = MiniAppFile.normalizedPath(path),
            normalized == path
        else { return nil }
        return normalized
    }

    private static func occurrenceCount(of needle: String, in text: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var searchRange = text.startIndex..<text.endIndex
        while let found = text.range(of: needle, range: searchRange) {
            count += 1
            searchRange = found.upperBound..<text.endIndex
        }
        return count
    }
}
import Foundation

/// One row of the project manifest. It deliberately carries no file content:
/// the prompt gets names and line counts, nothing else.
nonisolated struct AgentFileEntry: Identifiable, Equatable, Sendable {
    let path: String
    let lineCount: Int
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
