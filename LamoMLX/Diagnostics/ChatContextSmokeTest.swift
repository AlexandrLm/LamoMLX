import Foundation

/// Long-chat check on a real model: a 4K window is filled with pasted texts
/// until the chat compacts, then the model is asked about facts from the very
/// first message, which it can only know from the summary. DEBUG only.
///
///     LAMOMLX_VARIANT_ID=mlx-community/Qwen3.5-2B-4bit \
///       LamoMLX.app/Contents/MacOS/LamoMLX --chat-context-smoke-test
///
/// Each turn prints its metrics and the realized KV cache. Long-context compression starts
/// past `KVCompression.startTokens`, so check it with a larger window on a
/// family that supports it, e.g. `LAMOMLX_CONTEXT_TOKENS=8192` and
/// `LAMOMLX_VARIANT_ID=mlx-community/Qwen3.5-4B-4bit`; the passages grow with
/// it. `LAMOMLX_KV_COMPRESSION=0` runs the same chat on an fp16 cache, and
/// `LAMOMLX_DRAFT_ID` adds a downloaded LFM3 drafter.
enum ChatContextSmokeTest {
    @MainActor
    static func run() async {
        #if DEBUG
            setvbuf(stdout, nil, _IONBF, 0)
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("chat-context-smoke-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }

            // The settings below must not become the settings of the user.
            let suite = directory.lastPathComponent
            let defaults = UserDefaults(suiteName: suite) ?? .standard
            let model = ChatModel(
                historyStore: ChatHistoryStore(directory: directory), defaults: defaults)
            print("CHAT CONTEXT SMOKE: \(model.variant.id)")
            guard ModelLibrary.isCached(model.variant) else {
                print("CHAT CONTEXT SMOKE FAILED: \(model.variant.id) is not downloaded")
                exit(2)
            }
            let window =
                ProcessInfo.processInfo.environment["LAMOMLX_CONTEXT_TOKENS"]
                .flatMap(Int.init) ?? 4_096
            let scale = max(1, window / 4_096)
            var settings = model.settings
            settings.contextTokens = window
            // `LAMOMLX_KV_COMPRESSION=0` gives the fp16 baseline for comparison.
            settings.compressLongContext =
                ProcessInfo.processInfo.environment["LAMOMLX_KV_COMPRESSION"] != "0"
            settings.maxTokens = 600
            settings.thinkingEnabled = false
            model.settings = settings
            // Not `selectDraft`: a test must not change the user's choice.
            model.draftSelection[model.variant.familyID] =
                ProcessInfo.processInfo.environment["LAMOMLX_DRAFT_ID"]
            model.networkToolsEnabled = false

            await model.load()
            guard model.isReady else {
                print("CHAT CONTEXT SMOKE FAILED: load \(model.phase)")
                exit(1)
            }
            print("DRAFTER: \(await model.engine.draftState())")

            let prompts =
                [
                    "Запомни: меня зовут Аркадий, я пишу на Swift приложение для учёта расходов, мой бюджет — 30 000 рублей в месяц. Ответь одним предложением."
                ]
                + Self.passages.map {
                    "Перескажи этот текст одним предложением:\n\n"
                        + String(repeating: $0, count: scale)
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
                printMetrics(of: model)
                if let engine = (model.engine as? EngineRouter)?.mlx as? InferenceEngine,
                    let report = await engine.kvCacheReport()
                {
                    print("  KV: \(report)")
                }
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

            // The engine reports nothing about a stopped answer: its numbers
            // are an estimate and have to stay close to the exact ones above.
            model.draft = "Напиши длинный рассказ о рыбаке на Ладоге."
            model.send()
            try? await Task.sleep(for: .seconds(4))
            model.stop()
            await model.generationTask?.value
            print("STOPPED")
            printMetrics(of: model)
            // Leaving while the GPU finishes the stopped step ends in a crash.
            await model.engine.unload()
            defaults.removePersistentDomain(forName: suite)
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

    #if DEBUG
        @MainActor
        private static func printMetrics(of model: ChatModel) {
            guard let metrics = model.messages.last?.metrics else {
                print("  METRICS: none")
                return
            }
            let context = model.contextUsage()
            print(
                String(
                    format:
                        "  METRICS: %@%d tokens, %.1f tok/s, %.1fs = reading %.1f + writing %.1f + other %.1f, first word %.1fs, cache %.0f%%, context %@%d (%d answers left)",
                    metrics.isEstimated ? "≈" : "", metrics.generatedTokens,
                    metrics.tokensPerSecond ?? 0, metrics.totalSeconds,
                    metrics.seconds(in: .reading), metrics.seconds(in: .writing),
                    metrics.seconds(in: .other), metrics.firstOutputSeconds ?? 0,
                    (metrics.cachedShare ?? 0) * 100, context.isMeasured ? "" : "≈", context.used,
                    context.answersLeft ?? -1))
        }
    #endif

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
