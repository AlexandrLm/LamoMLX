import Foundation

/// Compares the finished app with the names in the request. A small model
/// asked for a button "−1" may write its script and forget the button itself;
/// the app starts without errors, so no other check sees it.
nonisolated enum AgentRequestCheck {
    /// - Parameter baseline: the project before the turn. A name it already had
    ///   may be the one the person wants gone.
    static func problems(
        request: String, project: MiniAppProject, baseline: MiniAppProject
    ) -> [AgentProblem] {
        guard let page = project.entryHTML?.path else { return [] }
        let now = visibleText(of: project)
        let before = visibleText(of: baseline)
        return names(in: request).compactMap { name, isButton in
            let key = normalized(name)
            guard !key.isEmpty, !now.contains(key), !before.contains(key) else { return nil }
            return AgentProblem(
                path: page,
                message: isButton
                    ? "there is no button \"\(name)\". Write \(page) again with a line like "
                        + "<button id=\"newButton\">\(name)</button>, and use its id in the script."
                    : "the request asks for \"\(name)\", but nothing on the page has this text. "
                        + "Write \(page) again and add it.", isBlocking: false)
        }
    }

    /// Quoted names of things a person can see: `кнопку «Старт»`, `button "Go"`.
    private static func names(in request: String) -> [(name: String, isButton: Bool)] {
        let pattern =
            #/(кнопк|вкладк|заголов|надпис|раздел|button|tab|title|heading|label)\p{L}*\s*[«"“]([^«»"“”\n]{1,30})[»"”]/#
            .ignoresCase()
        return request.matches(of: pattern).map {
            (String($0.output.2), ["кнопк", "button"].contains($0.output.1.lowercased()))
        }
    }

    /// Everything in the files that may end up on the screen.
    private static func visibleText(of project: MiniAppProject) -> String {
        normalized(
            project.files.map { file in
                file.kind == .script
                    ? file.content
                        .replacing(#/\/\*.*?\*\//#.dotMatchesNewlines(), with: "")
                        .replacing(#/(^|\s)\/\/[^\n]*/#, with: "")
                    : file.content.replacing(#/<!--.*?-->/#.dotMatchesNewlines(), with: "")
            }.joined(separator: "\n"))
    }

    /// The same words in another case, with other dashes or spaces.
    private static func normalized(_ text: String) -> String {
        String(
            text.lowercased()
                .replacing(#/&(minus|ndash|mdash);/#, with: "-")
                .replacing(#/&plus;/#, with: "+")
                .map { "−–—‑".contains($0) ? "-" : $0 }
                .filter { !$0.isWhitespace })
    }
}
