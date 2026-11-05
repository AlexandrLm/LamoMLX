import Foundation

/// Turns a model-produced HTML fence into a self-contained document that can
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

    static func page(from code: String) -> String {
        let source = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return wrapper("") }

        let hasDocumentTag =
            openingTagRange(named: "html", in: source) != nil
            || openingTagRange(named: "head", in: source) != nil

        guard hasDocumentTag else { return wrapper(source) }

        var page = injectingPolicy(into: source)
        if page.range(of: "<!doctype", options: .caseInsensitive) == nil {
            page = "<!doctype html>\n" + page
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

    private static func wrapper(_ source: String) -> String {
        """
        <!doctype html>
        <html>
        <head>
        \(headPolicy)
        <style>
        \(baseStyles)
        </style>
        </head>
        <body>
        \(source)
        </body>
        </html>
        """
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

    /// Finds `<head>` or `<html>` without matching `<header>` or `<htmlfoo>`.
    private static func openingTagRange(
        named name: String,
        in html: String
    ) -> Range<String.Index>? {
        let needle = "<\(name)"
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
            if boundary == ">" || boundary.isWhitespace {
                return range
            }
            searchStart = range.upperBound
        }

        return nil
    }
}
