import Foundation
import JavaScriptCore

/// Something that will keep the mini app from working.
nonisolated struct AgentProblem: Hashable, Sendable {
    let path: String
    let line: Int?
    let message: String
    /// The app does not work because of it. Otherwise only a part of it does not.
    let isBlocking: Bool

    init(path: String, line: Int? = nil, message: String, isBlocking: Bool = true) {
        self.path = path
        self.line = line
        self.message = message
        self.isBlocking = isBlocking
    }

    /// Model-facing, one line.
    var text: String {
        line.map { "\(path), line \($0): \(message)" } ?? "\(path): \(message)"
    }

    /// The same problem after the code around it moved.
    var identity: String { path + "|" + message }
}

/// Static checks of a mini app. Nothing is executed: JavaScriptCore only
/// parses the scripts, the rest is text matching. A check that is not sure
/// stays silent, because every report costs the model another round.
nonisolated enum AgentCodeCheck {
    /// Everything wrong with the project as a whole.
    static func problems(in files: [String: String]) -> [AgentProblem] {
        guard !files.isEmpty else { return [] }
        var result = files.keys.sorted().flatMap { path in
            syntaxProblems(path: path, content: files[path] ?? "")
        }

        let project = MiniAppProject(
            files: files.compactMap { MiniAppFile(path: $0.key, content: $0.value) })
        if !project.isRunnable {
            result.append(
                AgentProblem(
                    path: project.entryHTML?.path ?? "index.html",
                    message: project.entryHTML == nil
                        ? "does not exist, so the app cannot start. Create it."
                        : "is empty, so the app cannot start."))
        }
        result += referenceProblems(in: files)
        result += fetchProblems(in: files)
        result += missingElementProblems(in: files)
        result += emptyPlaceProblems(in: files)
        return result
    }

    /// What can be told from one file alone; shown right after it is written.
    static func syntaxProblems(path: String, content: String) -> [AgentProblem] {
        switch (path as NSString).pathExtension.lowercased() {
        case "js", "mjs":
            if let line = moduleLine(in: content) {
                return [
                    AgentProblem(
                        path: path, line: line,
                        message: "import/export does not work here: files run as plain scripts. "
                            + "Remove it and link every file with its own <script src> in order.")
                ]
            }
            return scriptProblem(content, path: path, firstLine: 1).map { [$0] } ?? []
        case "html", "htm":
            return markupProblems(content, path: path)
        case "css":
            return styleProblem(content, path: path, firstLine: 1).map { [$0] } ?? []
        case "json":
            guard !content.allSatisfy(\.isWhitespace) else { return [] }
            do {
                _ = try JSONSerialization.jsonObject(
                    with: Data(content.utf8), options: .fragmentsAllowed)
                return []
            } catch {
                return [AgentProblem(path: path, message: "is not valid JSON.")]
            }
        default:
            return []
        }
    }

    // MARK: - JavaScript

    private static func scriptProblem(
        _ source: String, path: String, firstLine: Int
    ) -> AgentProblem? {
        guard !source.allSatisfy(\.isWhitespace),
            let context = JSContext(), let reference = context.jsGlobalContextRef,
            let script = JSStringCreateWithCFString(source as CFString)
        else { return nil }
        defer { JSStringRelease(script) }

        var exception: JSValueRef?
        guard !JSCheckScriptSyntax(reference, script, nil, Int32(firstLine), &exception),
            let exception, let error = JSValue(jsValueRef: exception, in: context)
        else { return nil }
        let line = error.forProperty("line").flatMap { $0.isNumber ? Int($0.toInt32()) : nil }
        return AgentProblem(
            path: path, line: line, message: error.toString() ?? "SyntaxError")
    }

    private static func moduleLine(in source: String) -> Int? {
        modulePattern.firstMatch(in: source, range: source.fullRange)
            .map { line(at: $0.range.location, in: source) }
    }

    // MARK: - HTML and CSS

    private static func markupProblems(_ content: String, path: String) -> [AgentProblem] {
        let markup = withoutComments(content, pattern: markupCommentPattern)
        var result: [AgentProblem] = []

        for tag in ["script", "style"] {
            let opened = count(of: "<\(tag)\\b", in: markup)
            let closed = count(of: "</\(tag)\\s*>", in: markup)
            if opened > closed {
                result.append(
                    AgentProblem(path: path, message: "a <\(tag)> tag is not closed."))
            }
        }
        for script in scripts(in: markup) where script.isInline {
            scriptProblem(script.body, path: path, firstLine: script.line)
                .map { result.append($0) }
        }
        for match in stylePattern.matches(in: markup, range: markup.fullRange) {
            styleProblem(
                markup.group(1, of: match), path: path,
                firstLine: line(at: match.range(at: 1).location, in: markup)
            ).map { result.append($0) }
        }
        return result
    }

    private static func styleProblem(
        _ content: String, path: String, firstLine: Int
    ) -> AgentProblem? {
        let source = withoutComments(content, pattern: styleCommentPattern)
        var depth = 0
        var line = firstLine
        var quote: Character?
        for character in source {
            if character.isNewline {
                line += 1
                quote = nil
            } else if let open = quote {
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth < 0 {
                    return AgentProblem(
                        path: path, line: line, message: "an extra } in the styles.")
                }
            }
        }
        return depth > 0
            ? AgentProblem(path: path, message: "a { in the styles is not closed.") : nil
    }

    // MARK: - Across files

    private static func referenceProblems(in files: [String: String]) -> [AgentProblem] {
        let known = Set(files.keys.map { $0.lowercased() })
        return files.keys.sorted().flatMap { path -> [AgentProblem] in
            guard AgentFileEntry.kind(for: path) == .html else { return [] }
            let markup = withoutComments(files[path] ?? "", pattern: markupCommentPattern)
            var scripts = Set<String>()
            return references(in: markup).compactMap { reference in
                switch MiniAppReference(reference.target, from: path) {
                case .embedded:
                    return nil
                case .remote:
                    return AgentProblem(
                        path: path, line: reference.line,
                        message: "loads \(ToolSupport.shortened(reference.target, limit: 80)), "
                            + "but the app runs without a network. Write the code in a project file.")
                case .local(let target):
                    guard !known.contains(target.lowercased()) else {
                        guard AgentFileEntry.kind(for: target) == .script,
                            !scripts.insert(target.lowercased()).inserted
                        else { return nil }
                        return AgentProblem(
                            path: path, line: reference.line,
                            message: "loads \(target) a second time, which breaks it. "
                                + "Remove this tag.")
                    }
                    return AgentProblem(
                        path: path, line: reference.line,
                        message: "uses \(target), which does not exist. Create it or remove the tag.")
                }
            }
        }
    }

    private static func fetchProblems(in files: [String: String]) -> [AgentProblem] {
        files.keys.sorted().compactMap { path in
            let kind = AgentFileEntry.kind(for: path)
            guard kind == .html || kind == .script else { return nil }
            let text = files[path] ?? ""
            return fetchPattern.firstMatch(in: text, range: text.fullRange).map {
                AgentProblem(
                    path: path, line: line(at: $0.range.location, in: text),
                    message: "fetch cannot load anything here: there is no network and no server. "
                        + "Keep the data in a JS file.")
            }
        }
    }

    /// Elements a script looks up by id and no file defines. Silent as soon as
    /// ids are computed at run time.
    private static func missingElementProblems(in files: [String: String]) -> [AgentProblem] {
        let sources = files.filter {
            let kind = AgentFileEntry.kind(for: $0.key)
            return kind == .html || kind == .script
        }
        guard
            let page = MiniAppProject(
                files: sources.compactMap { MiniAppFile(path: $0.key, content: $0.value) }
            ).entryHTML?.path
        else { return [] }
        var defined = Set<String>()
        for text in sources.values {
            guard dynamicIDPattern.firstMatch(in: text, range: text.fullRange) == nil else {
                return []
            }
            for match in definedIDPattern.matches(in: text, range: text.fullRange) {
                defined.insert(text.group(1, of: match))
            }
        }

        var reported = Set<String>()
        return sources.keys.sorted().flatMap { path -> [AgentProblem] in
            let text = sources[path] ?? ""
            return lookupPattern.matches(in: text, range: text.fullRange).compactMap { match in
                let id = text.group(1, of: match) + text.group(2, of: match)
                guard !id.isEmpty, !defined.contains(id), reported.insert(id).inserted else {
                    return nil
                }
                return AgentProblem(
                    path: path, line: line(at: match.range.location, in: text),
                    message: "looks up the id \"\(id)\", but no element has it. "
                        + "Add the element with id=\"\(id)\" to \(page), or correct the id.")
            }
        }
    }

    /// A place made for a value (`<span id="count">0</span>`) that no script
    /// ever names, or only looks up. A small model adds it to the page and
    /// forgets the rest.
    private static func emptyPlaceProblems(in files: [String: String]) -> [AgentProblem] {
        let project = MiniAppProject(
            files: files.compactMap { MiniAppFile(path: $0.key, content: $0.value) })
        guard let page = project.entryHTML else { return [] }
        let markup = withoutComments(page.content, pattern: markupCommentPattern)
        let code = (files.filter { AgentFileEntry.kind(for: $0.key) == .script }.map(\.value)
            + scripts(in: markup).map(\.body)).joined(separator: "\n")
        // Elements found by their tag or place have no need of an id.
        guard !code.isEmpty,
            !code.contains(#/querySelector(?:All)?\(\s*["'`][a-z]|getElementsBy|\.children|Sibling|ElementChild/#)
        else { return [] }
        let styles = files.filter { AgentFileEntry.kind(for: $0.key) == .css }
            .map(\.value).joined(separator: "\n") + markup.matches(
                of: #/(?is)<style.*?</style>/#).map { String($0.output) }.joined()

        return emptyPlacePattern.matches(in: markup, range: markup.fullRange).compactMap { match in
            let id = markup.group(2, of: match)
            // `cell-3` is found as 'cell-' + index.
            let stem = id.replacing(#/[-_]?\d+$/#, with: "")
            guard stem.count > 1, !code.contains(stem) || isOnlyLookedUp(id, in: code),
                !styles.contains("#" + id) || code.contains(stem)
            else { return nil }
            return AgentProblem(
                path: page.path, line: line(at: match.range.location, in: markup),
                message: "the element with id=\"\(id)\" never gets its value: no script sets it. "
                    + "Add this line to render(): document.getElementById('\(id)').textContent = "
                    + "the value;", isBlocking: false)
        }
    }

    /// `const badge = document.getElementById('badge');` and no `badge` after it.
    private static func isOnlyLookedUp(_ id: String, in code: String) -> Bool {
        let id = NSRegularExpression.escapedPattern(for: id)
        let lookup =
            #"(?:const|let|var)\s+(\w+)\s*=\s*document\.(?:getElementById|querySelector)\(\s*["'`]#?"#
            + id + #"["'`]\s*\)"#
        guard count(of: #"["'`#]"# + id + #"["'`]"#, in: code) == 1,
            let match = (try? NSRegularExpression(pattern: lookup))?
                .firstMatch(in: code, range: code.fullRange)
        else { return false }
        return count(of: #"\b"# + code.group(1, of: match) + #"\b"#, in: code) == 1
    }

    // MARK: - Parsing helpers

    private struct Script {
        let body: String
        let line: Int
        let isInline: Bool
    }

    private static func scripts(in markup: String) -> [Script] {
        scriptPattern.matches(in: markup, range: markup.fullRange).map { match in
            let attributes = markup.group(1, of: match).lowercased()
            let type = attributes.firstMatch(of: /type\s*=\s*["']?([^"'\s>]+)/).map { String($0.1) }
            let isPlain = type == nil || type?.hasSuffix("javascript") == true
            return Script(
                body: markup.group(2, of: match),
                line: line(at: match.range(at: 2).location, in: markup),
                isInline: isPlain && attributes.firstMatch(of: /\bsrc\s*=/) == nil)
        }
    }

    /// Targets of the tags that load something, in the order of the page.
    static func references(in markup: String) -> [(target: String, line: Int)] {
        referencePattern.matches(in: markup, range: markup.fullRange).compactMap { match in
            let tag = markup.group(0, of: match).lowercased()
            // <link rel="icon"> and the like do not matter to the app.
            guard !tag.hasPrefix("<link") || tag.contains("stylesheet") else { return nil }
            let target = markup.group(1, of: match) + markup.group(2, of: match)
            guard !target.contains("${"), !target.isEmpty else { return nil }
            return (target, line(at: match.range.location, in: markup))
        }
    }

    /// Blanks comments out but keeps the line breaks, so line numbers hold.
    private static func withoutComments(
        _ text: String, pattern: NSRegularExpression
    ) -> String {
        var result = text
        for match in pattern.matches(in: text, range: text.fullRange).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            result.replaceSubrange(range, with: String(result[range].filter(\.isNewline)))
        }
        return result
    }

    private static func count(of pattern: String, in text: String) -> Int {
        (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive))?
            .numberOfMatches(in: text, range: text.fullRange) ?? 0
    }

    private static func line(at offset: Int, in text: String) -> Int {
        guard offset != NSNotFound else { return 1 }
        return (text as NSString).substring(to: min(offset, (text as NSString).length))
            .reduce(into: 1) { if $1.isNewline { $0 += 1 } }
    }

    private static func pattern(_ source: String) -> NSRegularExpression {
        // The patterns are literals in this file; a typo must fail in tests.
        try! NSRegularExpression(
            pattern: source,
            options: [.caseInsensitive, .dotMatchesLineSeparators, .anchorsMatchLines])
    }

    private static let scriptPattern = pattern(#"<script\b([^>]*)>(.*?)</script\s*>"#)
    private static let stylePattern = pattern(#"<style\b[^>]*>(.*?)</style\s*>"#)
    private static let markupCommentPattern = pattern(#"<!--.*?-->"#)
    private static let styleCommentPattern = pattern(#"/\*.*?\*/"#)
    private static let referencePattern = pattern(
        #"<(?:script|img|audio|video|source)\b[^>]*?\bsrc\s*=\s*["']([^"'>]*)["'][^>]*>"#
            + #"|<link\b[^>]*?\bhref\s*=\s*["']([^"'>]*)["'][^>]*>"#)
    private static let modulePattern = pattern(
        #"^[ \t]*(?:import\s*(?:[\w$]+\s*(?:,|from)|[{*"'])|export\s+(?:default|const|let|var|function|class|async|\{))"#)
    private static let fetchPattern = pattern(
        #"(?:^|[^\w.])fetch\(\s*["'`]|new\s+XMLHttpRequest\b"#)
    /// An element that shows nothing yet, or only a zero or a dash.
    private static let emptyPlacePattern = pattern(
        #"<(span|p|div|b|strong|output|ul|ol|h[1-6]|td|tbody)\b[^>]*\bid\s*=\s*["']([\w-]+)["'][^>]*>\s*[0.,:%—–-]*\s*</\1>"#)
    private static let lookupPattern = pattern(
        #"getElementById\(\s*["']([\w-]+)["']\s*\)|querySelector(?:All)?\(\s*["']#([\w-]+)["']\s*\)"#)
    private static let definedIDPattern = pattern(
        #"\bid(?:\s*=\s*|["']\s*,\s*|\s*:\s*)["'`]?([\w-]+)"#)
    private static let dynamicIDPattern = pattern(
        #"\bid\s*=\s*["'`]?[^"'`>\s;]*\$\{|\.id\s*=\s*[^"'\s=]|["']id["']\s*,\s*[^"'\s]"#
            + #"|(?:\.id\s*=|["']id["']\s*,)\s*["'][^"'\n]*["']\s*\+|\bid\s*=\s*\\?["']+\s*\+"#)
}

/// Where a `src` or `href` of the page leads.
nonisolated enum MiniAppReference: Equatable, Sendable {
    /// `data:`, `blob:` and in-page anchors.
    case embedded
    case remote
    /// Path from the root of the project folder.
    case local(String)

    init(_ target: String, from page: String) {
        let raw = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = raw.lowercased()
        if raw.hasPrefix("#") || lowered.hasPrefix("data:") || lowered.hasPrefix("blob:") {
            self = .embedded
            return
        }
        if raw.hasPrefix("//") || lowered.contains("://") {
            self = .remote
            return
        }

        let path = String(raw.prefix(while: { $0 != "?" && $0 != "#" }))
        var components =
            path.hasPrefix("/")
            ? [] : page.split(separator: "/").dropLast().map(String.init)
        for component in path.split(separator: "/") {
            switch component {
            case ".": continue
            case "..": _ = components.popLast()
            default: components.append(String(component))
            }
        }
        self = .local(components.joined(separator: "/"))
    }
}

nonisolated extension String {
    var fullRange: NSRange { NSRange(startIndex..., in: self) }

    /// A capture group, empty when it did not take part in the match.
    fileprivate func group(_ index: Int, of match: NSTextCheckingResult) -> String {
        guard index < match.numberOfRanges, let range = Range(match.range(at: index), in: self)
        else { return "" }
        return String(self[range])
    }
}
