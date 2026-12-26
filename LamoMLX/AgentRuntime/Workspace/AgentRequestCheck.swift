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
        let missing: [AgentProblem] = names(in: request).compactMap { name, isButton in
            let key = normalized(name)
            guard !key.isEmpty, !now.contains(key), !before.contains(key) else { return nil }
            return AgentProblem(
                path: page,
                message: isButton
                    ? "there is no button \"\(name)\". Write \(page) again with a line like "
                        + "<button onclick=\"newAction()\">\(name)</button> next to the other buttons "
                        + "in the HTML, and add this function to the script: it changes the data "
                        + "and calls render()."
                    : "the request asks for \"\(name)\", but nothing on the page has this text. "
                        + "Write \(page) again and add it.", isBlocking: false)
        }
        return leftovers(
            request: request, project: project, page: page, isNew: baseline.files.isEmpty)
            + plainSample(request: request, project: project, page: page, isNew: baseline.files.isEmpty)
            + missingFields(request: request, text: now, page: page, isNew: baseline.files.isEmpty)
            + forgottenData(request: request, project: project, page: page) + missing
    }

    /// The model gave the sample back: under the name of the sample, or as a
    /// plain list where the request wants more.
    static func isSample(_ project: MiniAppProject, for request: String) -> Bool {
        !leftovers(request: request, project: project, page: "", isNew: true).isEmpty
            || !plainSample(request: request, project: project, page: "", isNew: true).isEmpty
    }

    /// A list and entries come with the right name (`AgentRecipe.page(for:)`),
    /// so an untouched one looks finished: «Расписание уроков» with a name and
    /// details instead of a day and a lesson.
    private static func plainSample(
        request: String, project: MiniAppProject, page: String, isNew: Bool
    ) -> [AgentProblem] {
        let recipe = AgentRecipe.matching(request)
        guard isNew, recipe == .records || (recipe == .list && AgentRecipe.wantsFields(request)),
            project.files.count == 1, let content = project.entryHTML?.content,
            let sample = recipe.page(for: request), script(of: content) == script(of: sample)
        else { return [] }
        return [
            AgentProblem(
                path: page,
                message: recipe == .records
                    ? "the line \"const fields\" still has the general names of the sample. "
                        + "Put there what one entry of this app has, the main thing first."
                    : "this is still a plain list. The request says more: give every entry the "
                        + "fields it needs, with an input for each, its value in what add() saves, "
                        + "and its text in every row.",
                isBlocking: false)
        ]
    }

    /// What decides which fields an entry has, without spaces.
    private static func script(of page: String) -> String {
        page.matches(of: #/<script[^>]*>(.*?)<\/script>/#.dotMatchesNewlines())
            .map { $0.output.1.filter { !$0.isWhitespace } }.joined()
    }

    /// A new app starts as a finished one (`AgentRecipe`). A small model may add
    /// a button to it and leave the rest: a plain counter counts water then.
    private static func leftovers(
        request: String, project: MiniAppProject, page: String, isNew: Bool
    ) -> [AgentProblem] {
        let recipe = AgentRecipe.matching(request)
        // Games are asked for without a name: «сделай игру».
        guard isNew, ![.board, .pairs, .arcade].contains(recipe), !recipe.isAbout(request),
            let content = project.entryHTML?.content, let sample = recipe.page(for: request),
            // The name in the head is changed and the heading is not, or the
            // other way round.
            let title = [#/<title>([^<]*)<\/title>/#, #/<h1[^>]*>([^<]*)<\/h1>/#].lazy
                .compactMap({ pattern in
                    content.firstMatch(of: pattern).map(\.output)
                        .flatMap { sample.contains($0.0) ? String($0.1) : nil }
                }).first(where: { !AgentRecipe.shareWords($0, request) })
        else { return [] }
        return [
            AgentProblem(
                path: page,
                message: "the app is still \"\(title)\", and the request asks for something else. "
                    + "Change the title, the heading and every text to what was asked.",
                isBlocking: false)
        ]
    }

    /// «Калькулятор бензина: расстояние, расход, цена»: in a calculation the
    /// words after the colon are its fields, and a small model loses one.
    private static func missingFields(
        request: String, text: String, page: String, isNew: Bool
    ) -> [AgentProblem] {
        guard isNew, AgentRecipe.named(in: request) == .form,
            let colon = request.firstIndex(of: ":")
        else { return [] }
        return request[request.index(after: colon)...]
            .prefix { !".!?\n".contains($0) }
            .split(separator: #/,|;|\s(?:и|and)\s/#)
            .compactMap { item in
                let words = item.lowercased().split { !$0.isLetter }.filter { $0.count > 3 }
                guard (1...4).contains(words.count),
                    !words.contains(where: { text.contains($0.prefix(4)) })
                else { return nil }
                let name = item.trimmingCharacters(in: .whitespaces)
                return AgentProblem(
                    path: page,
                    message: "the request names \"\(name)\", but the page has no field for it. "
                        + "Add the field and use its value in the result.", isBlocking: false)
            }
    }

    /// The person asked to keep the data, and nothing in the app does.
    private static func forgottenData(
        request: String, project: MiniAppProject, page: String
    ) -> [AgentProblem] {
        let asks = request.lowercased().contains(
            #/сохраня|сохрани(?:лс|лось|ли|ть)|запомина|запомни|не проп(?:а|адал)|remember|\bkeep|\bsaved?\b|persist/#)
        guard asks, !project.files.contains(where: { $0.content.contains("localStorage") }) else {
            return []
        }
        return [
            AgentProblem(
                path: page,
                message: "the data is lost when the app is closed. Keep it in localStorage as JSON "
                    + "after every change, and read it at the start.", isBlocking: false)
        ]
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
