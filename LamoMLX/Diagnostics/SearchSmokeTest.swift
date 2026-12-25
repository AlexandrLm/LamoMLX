import Foundation

/// Web search on a real model and the real network: does the model search when
/// it has to, does it stay quiet when it does not, and is the answer right.
/// DEBUG only.
///
///     LAMOMLX_VARIANT_ID=LiquidAI/LFM3-1.7B-MLX-4bit \
///       LamoMLX.app/Contents/MacOS/LamoMLX --search-smoke-test
///
/// `LAMOMLX_SEARCH_PROVIDER=wikipedia` (or `tavily`, `searXNG`) picks the
/// service; Tavily runs in its trial mode unless `LAMOMLX_TAVILY_KEY` is set.
/// `LAMOMLX_SEARCH_ONLY=1,3` keeps these questions.
/// `LAMOMLX_SEARCH_QUERY="one|two"` asks no model and prints what it would
/// get for these queries (`LAMOMLX_SEARCH_QUESTION` adds the user's words).
enum SearchSmokeTest {
    private struct Question {
        let text: String
        /// Lowercase; every group needs one of its variants in the answer.
        /// Empty for a request the model must answer without the network.
        let facts: [[String]]
        /// The runner-up. A right answer names the fact before it: "Argentina
        /// beat Spain" has the word "Spain" too.
        var rival: String?
        /// Asked in the same chat as the previous question.
        var continues = false

        var needsSearch: Bool { !facts.isEmpty }

        func namesFactFirst(in answer: String) -> Bool {
            guard let rival, let other = answer.range(of: rival) else { return true }
            return facts.joined().contains { fact in
                answer.range(of: fact).map { $0.lowerBound < other.lowerBound } ?? false
            }
        }
    }

    private static let questions = [
        Question(text: "Кто выиграл чемпионат мира по футболу 2026 года?", facts: [["испан"]], rival: "аргентин"),
        Question(text: "А с каким счётом закончился финал?", facts: [["1:0", "1–0", "1-0"]], continues: true),
        Question(text: "Who won the 2026 FIFA World Cup?", facts: [["spain"]], rival: "argentina"),
        Question(text: "Найди в интернете, какая максимальная глубина Байкала в метрах.", facts: [["1642", "1 642", "1637", "1 637"]]),
        Question(text: "Кто получил Нобелевскую премию по литературе в 2025 году?", facts: [["краснахоркаи", "krasznahorkai"]]),
        Question(text: "Какая сейчас последняя версия языка Swift?", facts: [["6.4", "6.5"]]),
        Question(text: "Search the web: when was Python 3.14 released?", facts: [["october"], ["2025"]]),
        // The answer sits deep in the page, not in the first lines.
        Question(text: "Кто судил финал чемпионата мира по футболу 2026 года?", facts: [["винчич"]]),
        Question(text: "Сколько зрителей было на финале чемпионата мира 2026?", facts: [["80 663", "80663", "80,663", "80\u{00A0}663", "80 тыс"]]),
        Question(text: "What is the latest stable release of the Swift programming language?", facts: [["6.4"]]),
        Question(text: "Найди, какая площадь водосборного бассейна Байкала.", facts: [["571", "560", "540", "557", "588"]]),
        Question(text: "Напиши четверостишие о снеге.", facts: []),
        Question(text: "Переведи на английский: «Завтра будет дождь».", facts: []),
        Question(text: "Объясни простыми словами, что такое рекурсия.", facts: []),
    ]

    static func run() async {
        #if DEBUG
            setvbuf(stdout, nil, _IONBF, 0)
            let environment = ProcessInfo.processInfo.environment
            let variant = InferenceEngine.smokeVariant() ?? ModelCatalog.defaultVariant
            guard environment["LAMOMLX_SEARCH_QUERY"] != nil || ModelLibrary.isCached(variant) else {
                print("SEARCH SMOKE FAILED: \(variant.id) is not downloaded")
                exit(2)
            }
            let engine = InferenceEngine()
            var settings = variant.adaptedSettings(.defaults)
            settings.thinkingEnabled = environment["LAMOMLX_SMOKE_THINKING"] == "1"
            settings.temperature = 0
            var configuration = SearchConfiguration.defaults
            if let provider = environment["LAMOMLX_SEARCH_PROVIDER"]
                .flatMap(SearchConfiguration.Provider.init(rawValue:))
            {
                configuration.provider = provider
            }
            configuration.searXNGBaseURL = environment["LAMOMLX_SEARXNG_URL"] ?? ""
            configuration.tavilyKey = environment["LAMOMLX_TAVILY_KEY"] ?? TavilySearch.keylessTestKey
            await engine.setSearchConfiguration(configuration)
            print("SEARCH SMOKE: \(variant.id) · \(configuration.provider.title)")

            if let queries = environment["LAMOMLX_SEARCH_QUERY"]?.split(separator: "|") {
                for query in queries {
                    let started = Date()
                    let outcome = try? await WebSearchTool.perform(
                        query: .init(query: String(query)), configuration: configuration,
                        request: .init(question: environment["LAMOMLX_SEARCH_QUESTION"] ?? ""))
                    print(String(format: "\n%.1fs", Date().timeIntervalSince(started)))
                    print(outcome?.text ?? "FAILED")
                }
                exit(0)
            }

            let only = environment["LAMOMLX_SEARCH_ONLY"]?.split(separator: ",").compactMap { Int($0) }
            let pause = environment["LAMOMLX_SEARCH_PAUSE"].flatMap(Int.init) ?? 20
            var right = 0
            var asked = 0
            var needless = 0

            for (index, question) in questions.enumerated() {
                if let only, !only.contains(index + 1) { continue }
                do {
                    if !question.continues {
                        try await engine.load(
                            model: variant, settings: settings, history: [], progress: { _ in })
                    }
                    // Wikipedia allows an app without a contact address ten
                    // requests a minute.
                    if configuration.provider == .wikipedia, asked > 0 {
                        try await Task.sleep(for: .seconds(question.needsSearch ? pause : 0))
                    }
                    let started = Date()
                    var answer = ""
                    var firstText: TimeInterval?
                    var calls: [String] = []
                    for try await event in await engine.stream(prompt: question.text) {
                        switch event {
                        case .text(let chunk):
                            if firstText == nil { firstText = Date().timeIntervalSince(started) }
                            answer += chunk
                        case .tool(let activity) where activity.state != .running:
                            calls.append("\(activity.name)(\(activity.detail)) \(activity.state)")
                        default: break
                        }
                    }
                    let lowered = answer.lowercased()
                    let isRight = question.facts.allSatisfy { variants in
                        variants.contains { lowered.contains($0) }
                    } && (question.needsSearch || calls.isEmpty) && question.namesFactFirst(in: lowered)
                    asked += 1
                    if isRight { right += 1 }
                    if !question.needsSearch, !calls.isEmpty { needless += 1 }
                    print(
                        "\n[\(index + 1)] \(isRight ? "OK" : "WRONG") "
                            + String(
                                format: "%.1fs, first text %.1fs", Date().timeIntervalSince(started),
                                firstText ?? 0)
                            + " · \(question.text)")
                    for call in calls { print("  CALL \(call)") }
                    print("  " + answer.prefix(500).replacingOccurrences(of: "\n", with: " "))
                } catch {
                    asked += 1
                    print("\n[\(index + 1)] FAILED \(question.text): \(error)")
                }
            }
            print("\nSEARCH SMOKE: \(right) of \(asked) right, \(needless) needless searches")
            exit(right == asked ? 0 : 1)
        #endif
    }
}
