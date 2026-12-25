import Foundation

/// Turns model-produced HTML fences into a self-contained document that can
/// run inside the app's sandboxed WKWebView.
///
/// The page may use inline CSS, JavaScript, canvas and data URLs, but not
/// remote resources: generated apps must not fetch code or send conversation
/// data over the network.
enum MiniAppDocument {
    static let contentSecurityPolicy =
        "default-src 'none'; "
        + "img-src data: blob:; "
        + "media-src data: blob:; "
        + "font-src data:; "
        + "style-src 'unsafe-inline'; "
        + "script-src 'unsafe-inline'; "
        + "connect-src 'none'; "
        + "frame-src 'none'; "
        + "object-src 'none'; "
        + "base-uri 'none'; "
        + "form-action 'none'"

    /// Runs only complete HTML fences; a streaming partial page would execute
    /// half-written JavaScript.
    static func isRunnable(language: String?, code: String) -> Bool {
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }

        let normalized = language?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        if let normalized, !normalized.isEmpty {
            return normalized == "html" || normalized == "htm"
                || normalized == "xhtml" || normalized == "html5"
        }

        // Models sometimes forget the fence language but still return a
        // complete document.
        let prefix = code.drop(while: { $0.isWhitespace }).prefix(256).lowercased()
        return prefix.hasPrefix("<!doctype html") || prefix.hasPrefix("<html")
    }

    /// Builds one document from the HTML body and any separate CSS/JS fences.
    /// An HTML block may be a full document or only markup for the body.
    static func page(
        from code: String,
        styles: [String] = [],
        scripts: [String] = [],
        scriptFiles: [MiniAppFile] = []
    ) -> String {
        let source = code.trimmingCharacters(in: .whitespacesAndNewlines)

        let styleSource = styles
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")

        let styleMarkup = styleSource.isEmpty ? "" : styleTag(styleSource)
        // One tag per file: a syntax error in one must not silence the rest.
        let scriptMarkup =
            (scripts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { scriptTag($0) } + scriptFiles.map(scriptTag(for:)))
            .joined(separator: "\n")

        guard !source.isEmpty else {
            return wrapper(
                "",
                styleMarkup: styleMarkup,
                scriptMarkup: scriptMarkup)
        }

        let hasDocumentTag =
            openingTagRange(named: "html", in: source) != nil
            || openingTagRange(named: "head", in: source) != nil

        guard hasDocumentTag else {
            return wrapper(
                source,
                styleMarkup: styleMarkup,
                scriptMarkup: scriptMarkup)
        }

        var page = injectingPolicy(into: source)
        if page.range(of: "<!doctype", options: .caseInsensitive) == nil {
            page = "<!doctype html>\n" + page
        }

        if !styleMarkup.isEmpty {
            if let updated = inserting(
                styleMarkup,
                beforeClosingTag: "head",
                in: page)
            {
                page = updated
            } else if let updated = insertingAfterOpeningTag(
                named: "head",
                styleMarkup,
                in: page)
            {
                page = updated
            }
        }

        if !scriptMarkup.isEmpty {
            if let updated = inserting(
                scriptMarkup,
                beforeClosingTag: "body",
                in: page)
            {
                page = updated
            } else if let updated = inserting(
                scriptMarkup,
                beforeClosingTag: "html",
                in: page)
            {
                page = updated
            } else {
                page += "\n\(scriptMarkup)"
            }
        }

        return page
    }

    // MARK: - Document assembly

    private static let headPolicy = """
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
        """

    private static let baseStyles = """
        :root { color-scheme: light dark; }
        html, body { margin: 0; min-height: 100%; }
        body {
            min-height: 100dvh;
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
            background: #ffffff;
            color: #111111;
        }
        button, input, textarea, select { font: inherit; }
        *, *::before, *::after { box-sizing: border-box; }
        @media (prefers-color-scheme: dark) {
            body { background: #0b0b0b; color: #f2f2f2; }
        }
        """

    private static func wrapper(
        _ source: String,
        styleMarkup: String = "",
        scriptMarkup: String = ""
    ) -> String {
        """
        <!doctype html>
        <html>
        <head>
        \(headPolicy)
        <style>
        \(baseStyles)
        </style>
        \(styleMarkup)
        </head>
        <body>
        \(source)
        \(scriptMarkup)
        </body>
        </html>
        """
    }

    private static func styleTag(_ source: String) -> String {
        let safe = source.replacingOccurrences(
            of: "</style",
            with: "<\\/style",
            options: .caseInsensitive)
        return "<style>\n\(safe)\n</style>"
    }

    /// The tag remembers its file, so an error can be traced back to it.
    static func scriptTag(for file: MiniAppFile) -> String {
        let path = file.path.replacingOccurrences(of: "\"", with: "&quot;")
        return scriptTag(file.content, attributes: " \(fileAttribute)\"\(path)\"")
    }

    private static let fileAttribute = "data-lamo-file="

    /// The file and its own line behind a line of the finished page.
    static func source(ofLine line: Int, in page: String) -> (path: String, line: Int)? {
        let lines = page.components(separatedBy: "\n")
        guard line > 0, line <= lines.count,
            let start = lines[..<line].lastIndex(where: { $0.contains("<script") }),
            let marker = lines[start].range(of: fileAttribute + "\"", options: .backwards)
        else { return nil }
        let path = lines[start][marker.upperBound...].prefix { $0 != "\"" }
        return (String(path), line - start - 1)
    }

    /// The number of a line known by its text; nil when it is not the only one.
    static func line(of text: String?, in source: String) -> Int? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else {
            return nil
        }
        let matches = source.components(separatedBy: "\n").enumerated()
            .filter { $0.element.trimmingCharacters(in: .whitespacesAndNewlines) == text }
        return matches.count == 1 ? matches[0].offset + 1 : nil
    }

    private static func scriptTag(_ source: String, attributes: String = "") -> String {
        let safe = source.replacingOccurrences(
            of: "</script",
            with: "<\\/script",
            options: .caseInsensitive)
        return "<script\(attributes)>\n\(safe)\n</script>"
    }

    private static func injectingPolicy(into source: String) -> String {
        if let head = openingTagRange(named: "head", in: source),
            let close = source.range(of: ">", range: head.upperBound..<source.endIndex)
        {
            let insertion = source.index(after: close.lowerBound)
            return source.replacingCharacters(
                in: insertion..<insertion,
                with: "\n\(headPolicy)")
        }

        if let root = openingTagRange(named: "html", in: source),
            let close = source.range(of: ">", range: root.upperBound..<source.endIndex)
        {
            let insertion = source.index(after: close.lowerBound)
            return source.replacingCharacters(
                in: insertion..<insertion,
                with: "\n<head>\n\(headPolicy)\n</head>")
        }

        return source
    }

    private static func inserting(
        _ markup: String,
        beforeClosingTag name: String,
        in html: String
    ) -> String? {
        guard let close = closingTagRange(named: name, in: html)
        else { return nil }

        return html.replacingCharacters(
            in: close.lowerBound..<close.lowerBound,
            with: "\n\(markup)\n")
    }

    private static func insertingAfterOpeningTag(
        named name: String,
        _ markup: String,
        in html: String
    ) -> String? {
        guard let tag = openingTagRange(named: name, in: html),
            let close = html.range(of: ">", range: tag.upperBound..<html.endIndex)
        else { return nil }

        let insertion = html.index(after: close.lowerBound)
        return html.replacingCharacters(
            in: insertion..<insertion,
            with: "\n\(markup)")
    }

    /// Finds `<head>` or `<html>` without matching `<header>` or `<htmlfoo>`.
    private static func openingTagRange(
        named name: String,
        in html: String
    ) -> Range<String.Index>? {
        tagRange(
            needle: "<\(name)",
            in: html,
            acceptsFollowing: { $0 == ">" || $0.isWhitespace })
    }

    /// Finds `</head>` or `</body>` without matching a longer tag name.
    private static func closingTagRange(
        named name: String,
        in html: String
    ) -> Range<String.Index>? {
        tagRange(
            needle: "</\(name)",
            in: html,
            acceptsFollowing: { $0 == ">" || $0.isWhitespace })
    }

    private static func tagRange(
        needle: String,
        in html: String,
        acceptsFollowing: (Character) -> Bool
    ) -> Range<String.Index>? {
        var searchStart = html.startIndex

        while searchStart < html.endIndex,
            let range = html.range(
                of: needle,
                options: .caseInsensitive,
                range: searchStart..<html.endIndex)
        {
            if range.upperBound == html.endIndex {
                return range
            }

            let boundary = html[range.upperBound]
            if acceptsFollowing(boundary) {
                return range
            }
            searchStart = range.upperBound
        }

        return nil
    }
}
