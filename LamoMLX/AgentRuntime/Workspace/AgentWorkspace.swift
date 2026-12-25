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

    /// Puts back edits of a turn that never reached the project. A file the
    /// person has changed since keeps their version.
    mutating func restore(_ staged: AgentRunResult) {
        for path in staged.changed.keys.sorted() where files[path] == staged.baseline[path] {
            if files[path] == nil { order.append(path) }
            files[path] = staged.changed[path]
        }
        for path in staged.deleted where files[path] == staged.baseline[path] {
            files[path] = nil
            order.removeAll { $0 == path }
        }
    }

    var totalBytes: Int {
        files.values.reduce(0) { $0 + $1.utf8.count }
    }

    func fileExists(_ path: String) -> Bool {
        resolvedPath(path).map { files[$0] != nil } ?? false
    }

    /// The path as the folder knows it: `App.js` means the `app.js` that is
    /// already there, not a second file next to it.
    func resolvedPath(_ raw: String) -> String? {
        guard let path = Self.validatedPath(raw) else { return nil }
        if files[path] != nil { return path }
        let lowered = path.lowercased()
        return files.keys.first { $0.lowercased() == lowered } ?? path
    }

    func read(_ path: String) throws -> String {
        guard let path = resolvedPath(path) else {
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
        guard let path = resolvedPath(path) else {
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
        guard let path = resolvedPath(path) else {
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

        switch AgentPatchMatcher.replacing(old, with: new, in: content) {
        case .success(let updated):
            try write(path, content: updated)
        case .failure(.notFound(let nearLine)):
            throw AgentRuntimeError.patchNotFound(path, nearLine: nearLine)
        case .failure(.ambiguous(let lines)):
            throw AgentRuntimeError.patchAmbiguous(path: path, lines: lines)
        }
    }

    /// The file a fragment comes from, when there is exactly one.
    func onlyFile(containing fragment: String) -> String? {
        guard !fragment.allSatisfy(\.isWhitespace) else { return nil }
        let matches = files.filter {
            if case .success = AgentPatchMatcher.replacing(fragment, with: "", in: $0.value) {
                return true
            }
            return false
        }
        return matches.count == 1 ? matches.first?.key : nil
    }

    /// The last page stays: a project without one cannot be opened.
    mutating func delete(_ path: String) throws {
        guard let path = resolvedPath(path) else {
            throw AgentRuntimeError.invalidPath
        }
        guard files[path] != nil else {
            throw AgentRuntimeError.notFound(
                path: path, suggestion: suggestion(for: path))
        }
        let isPage = AgentFileEntry.kind(for: path) == .html
        let pages = files.keys.filter { AgentFileEntry.kind(for: $0) == .html }
        guard !isPage || pages.count > 1 else {
            throw AgentRuntimeError.lastPage(path)
        }
        files[path] = nil
        order.removeAll { $0 == path }
    }

    func search(_ query: String, prefix: String? = nil) -> [AgentSearchHit] {
        var normalizedPrefix: String?
        if let prefix {
            // "js/", "./" and "." all name folders.
            let folder = prefix.trimmingCharacters(
                in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "/")))
            if !folder.isEmpty, folder != "." {
                guard let path = resolvedPath(folder) else { return [] }
                normalizedPrefix = path
            }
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

    /// The file a wrong path most likely meant: the same name in another
    /// folder, or a name at most two edits away.
    func suggestion(for path: String) -> String? {
        let lowered = path.lowercased()
        let name = (lowered as NSString).lastPathComponent
        var best: (path: String, distance: Int)?

        for existing in files.keys.sorted() {
            let candidate = existing.lowercased()
            if candidate == lowered { return existing }
            let distance =
                (candidate as NSString).lastPathComponent == name
                ? 0 : AgentTextSearch.levenshteinDistance(lowered, candidate)
            guard distance <= 2, distance < best?.distance ?? .max else { continue }
            best = (existing, distance)
        }
        return best?.path
    }

    /// An existing file that a new name probably misspells, such as
    /// `style.css` next to `styles.css`. Deliberately narrow: `app.css` beside
    /// `app.js`, `ui.js` beside `db.js` and `app2.js` beside `app.js` are
    /// ordinary new files.
    func lookalike(of path: String) -> String? {
        let lowered = path.lowercased() as NSString
        let name = (lowered.lastPathComponent as NSString).deletingPathExtension
        guard name.count >= 5 else { return nil }

        return files.keys.sorted().first { existing in
            let other = existing.lowercased() as NSString
            guard other.deletingLastPathComponent == lowered.deletingLastPathComponent,
                other.pathExtension == lowered.pathExtension
            else { return false }
            let otherName = (other.lastPathComponent as NSString).deletingPathExtension
            guard name.filter(\.isNumber) == otherName.filter(\.isNumber) else { return false }
            return AgentTextSearch.levenshteinDistance(name, otherName) == 1
        }
    }

    static func extensionIsAllowed(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return AgentRuntimeError.allowedExtensions.contains(ext)
    }

    /// Stricter than `MiniAppFile.normalizedPath`: backslashes, empty
    /// components and parent traversal are rejected instead of repaired. One
    /// leading slash is the root of this virtual folder.
    static func validatedPath(_ raw: String) -> String? {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, path.count <= maxPathLength else { return nil }

        while path.hasPrefix("./") { path.removeFirst(2) }
        if path.hasPrefix("/") { path.removeFirst() }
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
}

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
