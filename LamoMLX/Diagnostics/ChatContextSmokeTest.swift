import Foundation

/// Long-chat check on a real model: a 4K window is filled with pasted texts
/// until the chat compacts, then the model is asked about facts from the very
/// first message, which it can only know from the summary. DEBUG only.
///
///     LAMOMLX_VARIANT_ID=mlx-community/Qwen3.5-2B-4bit \
///       LamoMLX.app/Contents/MacOS/LamoMLX --chat-context-smoke-test
enum ChatContextSmokeTest {
    @MainActor
    static func run() async {
        #if DEBUG
            setvbuf(stdout, nil, _IONBF, 0)
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("chat-context-smoke-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }

            let model = ChatModel(historyStore: ChatHistoryStore(directory: directory))
            print("CHAT CONTEXT SMOKE: \(model.variant.id)")
            guard ModelLibrary.isCached(model.variant) else {
                print("CHAT CONTEXT SMOKE FAILED: \(model.variant.id) is not downloaded")
                exit(2)
            }
            var settings = model.settings
            settings.contextTokens = 4_096
            settings.maxTokens = 600
            settings.thinkingEnabled = false
            model.settings = settings
            model.networkToolsEnabled = false

            await model.load()
            guard model.isReady else {
                print("CHAT CONTEXT SMOKE FAILED: load \(model.phase)")
                exit(1)
            }

            let prompts =
                [
                    "Запомни: меня зовут Аркадий, я пишу на Swift приложение для учёта расходов, мой бюджет — 30 000 рублей в месяц. Ответь одним предложением."
                ]
                + Self.passages.map {
                    "Перескажи этот текст одним предложением:\n\n" + $0
                }
                + ["Как меня зовут, на чём я пишу приложение и какой у меня бюджет? Ответь коротко."]

            for (index, prompt) in prompts.enumerated() {
                let started = Date()
                model.draft = prompt
                model.send()
                await model.generationTask?.value
                let answer = model.messages.last?.text ?? ""
                print(
                    String(
                        format: "TURN %d · %.1fs · fill %.0f%% · boundary %d · %@",
                        index + 1, Date().timeIntervalSince(started), model.contextFill * 100,
                        model.summarizedMessageCount,
                        String(answer.prefix(160)).replacingOccurrences(of: "\n", with: " ")))
            }

            await model.titleTask?.value
            print("SUMMARY: \(model.contextSummary ?? "—")")
            print("TITLE: \(model.conversations.first?.title ?? "—")")
            if let question = model.messages.first, let answer = model.messages.dropFirst().first {
                let raw = try? await model.engine.complete(
                    UtilityRequest(
                        prompt: ChatContextPlanner.titlePrompt(
                            question: question.text, answer: answer.text),
                        maxTokens: ChatContextPlanner.titleMaxTokens, contextTokens: 2_048))
                print("TITLE RAW: \(raw.map { $0.debugDescription } ?? "nil")")
            }
            let final = (model.messages.last?.text ?? "").lowercased()
            let remembersName = final.contains("аркад")
            let remembersBudget = final.contains("30") || final.contains("тридцат")
            guard model.summarizedMessageCount > 0 else {
                print("CHAT CONTEXT SMOKE FAILED: the chat never compacted")
                exit(1)
            }
            guard remembersName, remembersBudget else {
                print("CHAT CONTEXT SMOKE FAILED: name \(remembersName), budget \(remembersBudget)")
                exit(1)
            }
            print("CHAT CONTEXT SMOKE OK")
            exit(0)
        #endif
    }

    private static let passages: [String] = [
        String(
            repeating:
                "Ладожское озеро — крупнейшее пресноводное озеро Европы. Его площадь без островов около 17,9 тысячи квадратных километров, средняя глубина 51 метр, наибольшая — 230 метров. В озеро впадает около 35 рек, а вытекает одна — Нева. ",
            count: 14),
        String(
            repeating:
                "Акторы в Swift изолируют изменяемое состояние: к их свойствам обращаются через await, а компилятор проверяет, что данные, пересекающие границу изоляции, безопасны для передачи между задачами. Глобальный актор MainActor привязывает код к главному потоку. ",
            count: 14),
        String(
            repeating:
                "Квашеная капуста готовится из нашинкованной капусты, моркови и соли: овощи перетирают, плотно укладывают в банку и оставляют при комнатной температуре на три-пять дней, ежедневно прокалывая, чтобы выходил газ. ",
            count: 14),
        String(
            repeating:
                "Марафонская дистанция составляет 42 километра 195 метров. Её длину закрепили после Олимпийских игр 1908 года в Лондоне, где старт перенесли к окнам королевского дворца. ",
            count: 16),
    ]
}
