import Foundation

/// The agent on a real model: apps from nothing, edits, a question that needs
/// no edits, and a bug in a project of three files. Every step is printed; the
/// finished pages are opened and clicked. DEBUG only.
///
///     LAMOMLX_VARIANT_ID=mlx-community/Qwen3.5-4B-4bit \
///       LamoMLX.app/Contents/MacOS/LamoMLX --agent-smoke-test
///
/// `LAMOMLX_AGENT_ONLY=5,6` runs only these tasks, `LAMOMLX_CONTEXT_TOKENS=4096` makes
/// the window small enough to be replaced in the middle of the work,
/// `LAMOMLX_SMOKE_THINKING=0` turns reasoning off, `LAMOMLX_AGENT_FILES=1`
/// prints the finished files.
enum AgentSmokeTest {
    #if DEBUG
        private struct Job {
            let prompt: String
            var project: MiniAppProject?
            /// Goes on from the project of the job before.
            var continues = false
            /// Nil when the result is right, otherwise what is wrong.
            let check: @MainActor (ChatModel, MiniAppPageProbe) async -> String?
        }
    #endif

    @MainActor
    static func run() async {
        #if DEBUG
            setvbuf(stdout, nil, _IONBF, 0)
            let environment = ProcessInfo.processInfo.environment
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("agent-smoke-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }

            let model = ChatModel(
                historyStore: ChatHistoryStore(directory: directory), agentRuntimeEnabled: true)
            print("AGENT SMOKE: \(model.variant.id)")
            guard ModelLibrary.isCached(model.variant) else {
                let cached = ModelCatalog.variants.filter { ModelLibrary.isCached($0) }.map(\.id)
                print("AGENT SMOKE FAILED: not downloaded. Downloaded: \(cached)")
                exit(2)
            }
            if let window = environment["LAMOMLX_CONTEXT_TOKENS"].flatMap(Int.init) {
                model.settings.contextTokens = window
            }
            model.settings.thinkingEnabled = environment["LAMOMLX_SMOKE_THINKING"] != "0"
            await model.load()
            guard model.isReady else {
                print("AGENT SMOKE FAILED: load \(model.phase)")
                exit(1)
            }

            let only = environment["LAMOMLX_AGENT_ONLY"].map { $0.split(separator: ",").compactMap { Int($0) } }
            var failures = 0
            for (index, job) in jobs.enumerated() where only?.contains(index + 1) ?? true {
                if !job.continues { await model.startNewChat() }
                model.setAgentMode(.code)
                if let project = job.project { model.miniAppProject = project }

                print("\nTASK \(index + 1): \(job.prompt)")
                let started = Date()
                model.draft = job.prompt
                model.send()
                await model.generationTask?.value
                await model.titleTask?.value

                let answer = model.messages.last
                for step in answer?.toolActivities ?? [] {
                    print("  \(step.state.rawValue) \(step.name) \(step.detail) \(step.note ?? "")")
                }
                print(
                    String(
                        format: "  %.0f s · %d tokens · %.0f tok/s", Date().timeIntervalSince(started),
                        answer?.generatedTokens ?? 0, answer?.tokensPerSecond ?? 0))
                print("  ANSWER: \((answer?.text ?? "—").prefix(300))")
                for change in answer?.fileChanges ?? [] {
                    print("  \(change.status) \(change.path) +\(change.addedLines) -\(change.removedLines)")
                }
                if environment["LAMOMLX_AGENT_FILES"] == "1" {
                    for file in model.miniAppProject?.files ?? [] {
                        print("----- \(file.path)\n\(file.content)")
                    }
                }

                let probe = MiniAppPageProbe()
                await probe.open(model.miniAppProject?.page() ?? "")
                var problem = answer?.errorMessage
                if problem == nil, let pending = model.agentPending {
                    problem = "the edits were not applied: \(pending.reason)"
                }
                if problem == nil { problem = await job.check(model, probe) }
                if problem == nil, !probe.errors.isEmpty {
                    problem = "the page failed: \(probe.errors.map(\.description))"
                }
                probe.close()
                if let problem { failures += 1; print("  FAILED: \(problem)") } else { print("  OK") }
            }

            print(failures == 0 ? "\nAGENT SMOKE OK" : "\nAGENT SMOKE FAILED: \(failures)")
            exit(failures == 0 ? 0 : 1)
        #endif
    }

    #if DEBUG
        private static var jobs: [Job] {
            [
                Job(prompt: "Сделай счётчик: крупное число, кнопка «+1» и кнопка «Сбросить».") {
                    _, page in
                    await click("+1", on: page)
                    await click("+1", on: page)
                    guard await visibleText(of: page).contains(#/(^|\s)2(\s|$)/#) else {
                        return "two clicks on +1 do not show 2"
                    }
                    return nil
                },
                Job(prompt: "Добавь кнопку «−1», которая уменьшает число.", continues: true) {
                    model, page in
                    guard model.messages.last?.fileChanges.isEmpty == false else {
                        return "nothing was changed"
                    }
                    await click("+1", on: page)
                    await click("+1", on: page)
                    await click("+1", on: page)
                    await click("1", on: page, startsWithMinus: true)
                    guard await visibleText(of: page).contains(#/(^|\s)2(\s|$)/#) else {
                        return "3 − 1 does not show 2"
                    }
                    return nil
                },
                Job(prompt: "Какие файлы есть в проекте? Ничего не меняй.", continues: true) {
                    model, _ in
                    guard model.messages.last?.fileChanges.isEmpty == true else {
                        return "files were changed"
                    }
                    return model.messages.last?.text.contains("index.html") == true
                        ? nil : "the answer does not name index.html"
                },
                Job(
                    prompt: "Дела не добавляются в список, когда я нажимаю «Добавить». Исправь.",
                    project: brokenList
                ) { model, page in
                    if let problem = await addsItem(to: page) { return problem }
                    return model.miniAppProject?.files.count == 3 ? nil : "files were added or lost"
                },
                Job(prompt: "Сделай тёмную тему: чёрный фон и белый текст.", project: workingList) {
                    _, page in
                    let color = await page.run("getComputedStyle(document.body).color") ?? ""
                    let background =
                        await page.run("getComputedStyle(document.body).backgroundColor") ?? ""
                    guard brightness(of: color) > 180, brightness(of: background) < 60 else {
                        return "text \(color) on \(background)"
                    }
                    return await addsItem(to: page)
                },
                Job(
                    prompt: "Переименуй кнопку «Добавить» в «Записать» и покажи под списком, сколько в нём дел.",
                    project: workingList
                ) { _, page in
                    _ = await page.run("document.querySelector('input').value = 'молоко'")
                    await click("Записать", on: page)
                    let text = await visibleText(of: page)
                    guard text.contains("молоко") else { return "the item does not appear" }
                    return text.contains("1") ? nil : "the count is not shown"
                },
                Job(
                    prompt: "Make a tip calculator: a field for the bill, a button \"15%\" and a button \"20%\". Show the tip."
                ) { _, page in
                    _ = await page.run("document.querySelector('input').value = '200'")
                    await click("15%", on: page)
                    guard await visibleText(of: page).contains("30") else {
                        return "15% of 200 is not shown"
                    }
                    _ = await page.run("document.querySelector('input').value = '200'")
                    await click("20%", on: page)
                    return await visibleText(of: page).contains("40") ? nil : "20% of 200 is not shown"
                },
            ]
        }

        private static func addsItem(to page: MiniAppPageProbe) async -> String? {
            _ = await page.run("document.querySelector('input').value = 'молоко'")
            await click("Добавить", on: page)
            return await visibleText(of: page).contains("молоко") ? nil : "the item does not appear"
        }

        /// Of a computed color such as `rgb(255, 255, 255)`; transparent is white.
        private static func brightness(of color: String) -> Double {
            let parts = color.matches(of: #/[\d.]+/#).compactMap { Double($0.output) }
            guard parts.count >= 3, parts.count < 4 || parts[3] > 0 else { return 255 }
            return (parts[0] + parts[1] + parts[2]) / 3
        }

        private static func visibleText(of page: MiniAppPageProbe) async -> String {
            await page.run("document.body.innerText") ?? ""
        }

        private static func click(
            _ title: String, on page: MiniAppPageProbe, startsWithMinus: Bool = false
        ) async {
            let test =
                startsWithMinus
                ? "/^[-−–]\\s*\(title)$/.test(b.textContent.trim())"
                : "b.textContent.replace(/\\s/g, '').includes('\(title)')"
            _ = await page.run(
                "([...document.querySelectorAll('button')].find(b => \(test)) || {click() {}}).click()")
        }

        private static let workingList = MiniAppProject(
            files: brokenList.files.compactMap {
                MiniAppFile(
                    path: $0.path,
                    content: $0.content.replacingOccurrences(of: "if (text) return", with: "if (!text) return"))
            })

        private static let brokenList = MiniAppProject(
            files: [
                (
                    "index.html",
                    """
                    <!doctype html>
                    <html lang="ru">
                    <head>
                      <title>Список дел</title>
                      <link rel="stylesheet" href="styles.css">
                    </head>
                    <body>
                      <h1>Список дел</h1>
                      <input id="new-item" placeholder="Новое дело">
                      <button id="add">Добавить</button>
                      <ul id="list"></ul>
                      <script src="app.js"></script>
                    </body>
                    </html>
                    """
                ),
                ("styles.css", "body {\n  font-family: system-ui;\n  padding: 24px;\n}\n"),
                (
                    "app.js",
                    """
                    const input = document.getElementById('new-item');
                    const list = document.getElementById('list');
                    const items = [];

                    function render() {
                      list.innerHTML = '';
                      for (const item of items) {
                        const row = document.createElement('li');
                        row.textContent = item;
                        list.append(row);
                      }
                    }

                    document.getElementById('add').addEventListener('click', () => {
                      const text = input.value.trim();
                      if (text) return;
                      items.push(text);
                      input.value = '';
                      render();
                    });
                    """
                ),
            ].compactMap { MiniAppFile(path: $0.0, content: $0.1) })
    #endif
}
