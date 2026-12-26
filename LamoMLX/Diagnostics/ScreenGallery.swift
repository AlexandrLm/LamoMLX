#if DEBUG
    import AVFoundation
    import SwiftUI

    /// One screen filled with sample data: `--screen <name>`. The quickest way
    /// to compare screens with each other after a change in the design system,
    /// also in the simulator, where no model can be loaded.
    struct ScreenGallery: View {
        let screen: Screen
        @State private var services = SampleData.services()
        @State private var draft = ModelVariant.fourBit.recommendedSettings(physicalMemory: 8 << 30)
        @State private var systemDraft = ModelVariant.system.recommendedSettings()
        @State private var voice = VoicePreferences()

        enum Screen: String, CaseIterable {
            case chat, answer, empty, error, download, sidebar, picker, attachments
            case onboarding, firstModel, metrics, voice
            case notebook, guide, emptyNotebook, sources, citation, source, document, notes, note, text
            case audio, recording
            case notebookOptions
            case settings, models, family, generation, prompt, tools, notebooks, voices, storage
            case systemModel, systemGeneration
            case about
            case agent, agentPending, agentRunning, workspace
            case miniApp, miniAppGame, miniAppEditor
            case components
        }

        static var requested: Screen? {
            let arguments = CommandLine.arguments
            guard let index = arguments.firstIndex(of: "--screen"), index + 1 < arguments.count
            else { return nil }
            return Screen(rawValue: arguments[index + 1])
        }

        private var model: ChatModel { services.model }
        private var library: ModelLibrary { services.library }
        private var notebooks: NotebookController { services.notebooks }

        var body: some View {
            content.background(LAMColor.background)
        }

        @ViewBuilder
        private var content: some View {
            switch screen {
            case .chat:
                root { model.messages = SampleData.shortChat }
            case .answer:
                root {
                    model.messages = SampleData.longChat
                    model.miniAppProject = SampleData.project
                }
            case .empty:
                root {}
            case .error:
                root { model.phase = .failed("Не хватило памяти") }
            case .download:
                root { model.phase = .downloading(0.42) }
            case .sidebar:
                ChatSidebarView(
                    model: model, notebooks: notebooks, miniApps: services.miniApps, onNewChat: {},
                    onOpenConversation: { _ in }, onOpenNotebook: { _ in }, onNewNotebook: {},
                    onOpenApp: { _ in }, onEditApp: { _ in }, onNewApp: {}, onOpenSettings: {},
                    onClose: {})
            case .picker:
                ModelPickerView(
                    model: model, library: library, onOpenSettings: {}, onOpenMetrics: {})
            case .attachments:
                attachments
            case .onboarding:
                OnboardingView(model: model, library: library) {}
            case .firstModel:
                OnboardingView(model: model, library: library, step: .model) {}
            case .metrics:
                ZStack {
                    if !model.messages.isEmpty { MetricsView(model: model) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { model.messages = SampleData.longChat }
            case .voice:
                VoiceCallView(controller: services.voice)
            case .notebook:
                root { openNotebook() }
            case .guide:
                root {
                    openNotebook()
                    notebooks.messages = []
                }
            case .emptyNotebook:
                root { notebooks.createNotebook() }
            case .sources:
                NavigationStack {
                    NotebookSourcesPanel(notebooks: notebooks, isSidePanel: false) { _ in }
                        .navigationTitle("Источники")
                        #if os(iOS)
                            .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .sheetCloseToolbar()
                }
                    .onAppear { openNotebook() }
            case .citation:
                NotebookCitationSheet(notebooks: notebooks, citation: SampleData.citation)
                    .onAppear { openNotebook() }
            case .source:
                opened {
                    NavigationStack {
                        NotebookSourceDetailView(
                            notebooks: notebooks, sourceID: SampleData.sourceID)
                    }
                }
            case .document:
                opened {
                    NavigationStack {
                        if let source = notebooks.source(SampleData.tableID) {
                            NotebookDocumentView(
                                notebooks: notebooks, source: source,
                                focus: .init(citation: SampleData.tableCitation))
                        }
                    }
                }
            case .notes:
                NotebookNotesView(notebooks: notebooks).onAppear { openNotebook() }
            case .note:
                NotebookNoteEditor(
                    notebooks: notebooks, note: SampleData.notes(in: SampleData.notebookID)[0], onSave: { _ in },
                    onAddAsSource: { _ in })
            case .text:
                NotebookTextSourceEditor { _, _ in }
            case .audio:
                NotebookAudioView(notebooks: notebooks).onAppear {
                    openNotebook()
                    if notebooks.audio.overview != nil { notebooks.audio.delete() }
                }
            case .recording:
                NotebookAudioView(notebooks: notebooks).onAppear { openNotebook() }
            case .notebookOptions:
                opened { NotebookSettingsView(notebooks: notebooks) }
            case .settings:
                SettingsView(model: model, library: library, notebooks: notebooks)
            case .models:
                NavigationStack { SettingsModelsView(model: model, library: library) }
            case .family:
                NavigationStack {
                    ModelFamilyDetailView(
                        family: ModelCatalog.families.first { $0.id == model.variant.familyID }
                            ?? ModelCatalog.families[0],
                        model: model, library: library)
                }
            case .generation:
                NavigationStack {
                    SettingsGenerationView(
                        draft: $draft, variant: .fourBit, physicalMemory: 8 << 30)
                }
            case .systemModel:
                NavigationStack { SystemModelDetailView(model: model) }
            case .systemGeneration:
                NavigationStack {
                    SettingsGenerationView(draft: $systemDraft, variant: .system)
                }
            case .prompt:
                NavigationStack { SettingsSystemPromptView(draft: $draft, variant: .fourBit) }
            case .tools:
                NavigationStack { SettingsToolsView(model: model) }
            case .notebooks:
                NavigationStack {
                    SettingsNotebooksView(notebooks: notebooks)
                }
            case .voices:
                NavigationStack { SettingsVoiceView(preferences: $voice, library: library) }
            case .storage:
                NavigationStack { SettingsStorageView(model: model, library: library) }
            case .about:
                NavigationStack { SettingsAboutView() }
            case .workspace:
                AgentWorkspaceView(model: model, change: "styles.css").onAppear {
                    model.miniAppProject = SampleData.project
                    model.agentLastChanges = SampleData.agentResult.changes()
                    model.agentUndo = SampleData.agentUndo
                    model.messages = SampleData.agentChat
                }
            case .miniApp, .miniAppGame:
                if let app = services.miniApps.apps.first(where: {
                    $0.icon == (screen == .miniApp ? .drop : .snake)
                }) {
                    MiniAppScreen(
                        app: app, library: services.miniApps, actions: services.actions(for: app))
                }
            case .miniAppEditor:
                if let app = services.miniApps.apps.first {
                    MiniAppEditor(app: app, library: services.miniApps)
                }
            case .agent:
                root {
                    model.messages = SampleData.agentChat
                    model.miniAppProject = SampleData.project
                    model.agentMode = .code
                    model.agentUndo = SampleData.agentUndo
                }
            case .agentPending:
                root {
                    model.messages = SampleData.agentChat
                    model.miniAppProject = SampleData.project
                    model.agentMode = .code
                    model.agentPending = SampleData.agentPending
                    model.agentLastChanges = SampleData.agentResult.changes()
                }
            case .agentRunning:
                root {
                    model.messages = SampleData.runningAgentChat
                    model.miniAppProject = SampleData.project
                    model.agentMode = .code
                    model.isGenerating = true
                }
            case .components:
                NavigationStack { ComponentGallery() }
            }
        }

        private func root(_ prepare: @escaping () -> Void) -> some View {
            ContentView(services: services).onAppear(perform: prepare)
        }

        /// The "+" menu the way the composer opens it.
        @ViewBuilder
        private var attachments: some View {
            let menu = AttachmentSheet(
                canPickPhoto: true, canPickFile: true, photoSelectionLimit: 4, notice: nil,
                networkToolsEnabled: true, searchService: SearchConfiguration.Provider.wikipedia.title, onSetNetworkTools: { _ in },
                agent: .init(isOn: false, isLocked: false, set: { _ in }),
                onAction: { _ in }, onAttachPhotos: { _, _ in })
            #if os(iOS)
                root {}
                    .sheet(isPresented: .constant(true)) {
                        menu.padding(.top, 16).contentSheetChrome()
                    }
            #else
                menu.frame(width: 340)
            #endif
        }

        /// For screens that read the notebook once, when they appear.
        private func opened(@ViewBuilder _ content: () -> some View) -> some View {
            ZStack {
                if notebooks.currentID != nil { content() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { openNotebook() }
        }

        private func openNotebook() { notebooks.open(SampleData.notebookID) }
    }

    #Preview("Screens", arguments: ScreenGallery.Screen.allCases) { screen in
        ScreenGallery(screen: screen)
            #if os(macOS)
                // The preview opens a window too narrow for two columns.
                .frame(minWidth: 1180, minHeight: 760)
            #endif
    }

    /// Every shared part of the interface on one screen.
    private struct ComponentGallery: View {
        @State private var isOn = true
        @State private var choice = 4
        @State private var text = ""

        var body: some View {
            SettingsScreen(title: "Components") {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsHeaderRow(
                        title: "SettingsHeaderRow", subtitle: "SettingsScreen", status: "On")
                    SettingsGroup {
                        SettingsToggleRow(
                            title: "SettingsToggleRow", isOn: $isOn,
                            help: SettingsHelp(title: "Help", text: "Text"), detail: "detail")
                        SettingsMenuRow(title: "SettingsMenuRow", value: "\(choice)", selection: $choice) {
                            ForEach([4, 8], id: \.self) { Text(verbatim: "\($0)").tag($0) }
                        }
                        SettingsRow {
                            HStack {
                                SettingsRowLabel(title: "SettingsValue")
                                Spacer()
                                SettingsValue(text: "0,80", isDefault: false) {}
                            }
                        }
                    }

                    SettingsSectionLabel(title: "Type")
                    type

                    SettingsSectionLabel(title: "Buttons")
                    buttons

                    SettingsSectionLabel(title: "States")
                    states

                    SettingsSectionLabel(title: "Conversation")
                    conversation
                }
            }
        }

        private var type: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: "largeTitle 28").font(LAMFont.largeTitle)
                Text(verbatim: "title 20").font(LAMFont.title)
                Text(verbatim: "heading 17").font(LAMFont.heading)
                Text(verbatim: "body 16").font(LAMFont.body)
                Text(verbatim: "rowTitle 15").font(LAMFont.rowTitle)
                Text(verbatim: "row 15").font(LAMFont.row)
                Text(verbatim: "label 13").font(LAMFont.label)
                Text(verbatim: "note 13").font(LAMFont.note)
                Text(verbatim: "figure 16").font(LAMFont.figure)
                Text(verbatim: "data 13").font(LAMFont.data)
                Text(verbatim: "section 13").font(LAMFont.section)
                Text(verbatim: "caption 12").font(LAMFont.caption)
                Text(verbatim: "lamCaption 12").lamCaption()
                Text(verbatim: "badge 11").font(LAMFont.badge)
                Text(verbatim: "code 13").font(LAMFont.code)
            }
            .foregroundStyle(LAMColor.textPrimary)
        }

        private var buttons: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Button(String("Primary")) {}.buttonStyle(LAMPrimaryButtonStyle())
                    Button(String("Secondary")) {}.buttonStyle(LAMSecondaryButtonStyle())
                    Button(String("Primary")) {}.buttonStyle(LAMPrimaryButtonStyle()).disabled(true)
                }
                HStack(spacing: 8) {
                    Button(String("Compact")) {}.buttonStyle(LAMPrimaryButtonStyle(size: .compact))
                    Button(String("Compact")) {}.buttonStyle(LAMSecondaryButtonStyle(size: .compact))
                    LAMCircleButton(systemName: "trash", label: "Delete") {}
                    LAMDisclosureIndicator()
                    LAMDisclosureIndicator(isExpanded: isOn)
                    LAMRadioMark(isSelected: true)
                    LAMRadioMark(isSelected: false)
                }
                LAMSegments(
                    items: [4, 6, 8].map { .init(value: $0, title: "\($0)-bit") }, selection: choice
                ) { choice = $0 }
                LAMTextEditor(text: $text, prompt: "LAMTextEditor", minHeight: 60).lamField()
            }
        }

        private var states: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    LAMBadge.active("Active")
                    LAMBadge.count("3/4")
                    LAMBadge(text: "Plain")
                    LAMTag(text: "Tag")
                    LAMChoiceChip(title: "Chip", isSelected: true)
                    LAMChoiceChip(title: "Chip", isSelected: false)
                }
                LAMInUseLabel(text: "LAMInUseLabel")
                LAMStateCapsule(progress: 0.4, label: "Progress")
                LAMStateCapsule(progress: nil, label: "")
                LAMBanner(role: .info, message: "LAMBanner info")
                LAMBanner(role: .warning, message: "With a title", title: "LAMBanner warning")
                LAMBanner(role: .danger, message: "LAMBanner danger")
                LAMBanner(role: .warning, message: "LAMBanner inline", style: .inline)
                EmptyStateCard(
                    icon: "tray", title: "EmptyStateCard", message: "compact", size: .compact)
                    .lamCard(padding: 0)
            }
        }

        private var conversation: some View {
            VStack(alignment: .leading, spacing: 12) {
                UserBubble(text: "UserBubble").frame(maxWidth: .infinity, alignment: .trailing)
                AnswerStatusLine(text: "AnswerStatusLine")
                ReasoningBlock(
                    text: "ReasoningBlock\nThe line it is writing now", isStreaming: true,
                    isWaitingForAnswer: true, isExpanded: false)
                ReasoningBlock(
                    text: "ReasoningBlock", isStreaming: false, isWaitingForAnswer: false,
                    isExpanded: false)
                AnswerSteps(activities: SampleData.agentSteps, isExpanded: true)
                AnswerErrorNotice(detail: "AnswerErrorNotice") {}
                AnswerFooter(caption: "AnswerFooter") { CopyAction(text: "") }
            }
        }
    }

    /// Invented chats, documents and files. Nothing here is translated.
    @MainActor
    private enum SampleData {
        static let notebookID = UUID()
        static let sourceID = UUID()

        static func services() -> AppServices {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("LamoMLX-screens-\(UUID().uuidString)", isDirectory: true)
            let defaults = UserDefaults(suiteName: directory.lastPathComponent) ?? .standard
            let model = ChatModel(
                engine: PreviewInferenceEngine(),
                historyStore: ChatHistoryStore(directory: directory), defaults: defaults)
            model.phase = .ready
            model.conversations = conversations
            let database = try? NotebookDatabase(
                directory: directory.appendingPathComponent("Notebooks", isDirectory: true))
            if let database { try? fill(database) }
            let services = AppServices(
                model: model, library: .preview(downloaded: downloaded(besides: model.variant)),
                notebookDatabase: database,
                miniApps: miniApps(.temporary()))
            var answering = VoiceTurn(
                user: "А вкрутую?",
                lines: [
                    "Восемь–десять минут.", "Потом сразу остудите в холодной воде: так легче чистить.",
                ])
            answering.heardCount = 1
            // `-voicePhase speaking` and others show the rest of the screen.
            let phases: [String: VoiceCallController.Phase] = [
                "preparing": .preparing, "thinking": .thinking, "speaking": .speaking,
                "onHold": .onHold,
                "failed": .failed(VoiceCallError.microphoneDenied.localizedDescription),
            ]
            services.voice.showPreview(
                phase: phases[UserDefaults.standard.string(forKey: "voicePhase") ?? ""]
                    ?? .listening,
                turns: [
                    VoiceTurn(
                        user: "Сколько варить яйцо всмятку?",
                        lines: ["Три–четыре минуты после закипания воды."]),
                    answering,
                ])
            return services
        }

        /// The examples of the agent are finished apps.
        private static func miniApps(_ library: MiniAppLibrary) -> MiniAppLibrary {
            let recipes: [AgentRecipe] = [
                .quiz, .converter, .stopwatch, .form, .diary, .money, .board, .timer, .arcade,
                .counter, .list,
            ]
            for recipe in recipes {
                guard let page = recipe.page(inRussian: true),
                    let file = MiniAppFile(path: "index.html", content: page)
                else { continue }
                library.update(MiniAppProject(files: [file]), chat: UUID())
            }
            return library
        }

        /// The model in use, two more precisions of it and two other families.
        private static func downloaded(besides active: ModelVariant) -> Set<String> {
            let titles: Set<String> = [
                "LFM3-1.7B · OptiQ 4-bit", "LFM3-1.7B · 8-bit", "Qwen3.5-4B · 4-bit",
                "Spark-X2.6-4B · OptiQ 4-bit", "Spark-X2.6-4B · 4-bit",
            ]
            var ids: Set<String> = [active.id]
            for variant in ModelCatalog.variants where titles.contains(variant.title) {
                ids.insert(variant.id)
            }
            return ids
        }

        static var conversations: [StoredConversation] {
            let titles: [(String, Double, Bool)] = [
                ("Маршрут по Байкалу", 0.0, true), ("Почему SwiftUI перерисовывает список", 0, false),
                ("Письмо арендодателю", 1, false), ("Рецепт буузов", 3, false),
                ("Разбор договора аренды квартиры на улице Ленина", 40, false),
            ]
            // The metrics screen compares the models by these answers.
            let speeds = [41.6, 27.3, 34.9]
            return titles.enumerated().map { index, chat in
                let variants = ModelCatalog.families.prefix(speeds.count).compactMap(\.variants.first)
                let variant = index % variants.count
                return StoredConversation(
                    title: chat.0, updatedAt: Date().addingTimeInterval(-chat.1 * 86_400),
                    messages: [
                        StoredChatMessage(role: "user", text: chat.0, reasoning: ""),
                        StoredChatMessage(
                            role: "assistant", text: chat.0, reasoning: "",
                            metrics: .sample(
                                speed: speeds[variant], modelID: variants[variant].id,
                                reading: 0.3 + Double(variant) * 0.2)),
                    ],
                    isPinned: chat.2)
            }
        }

        static let shortChat = [
            ChatMessage(role: .user, text: "Чем отличается actor от класса с блокировкой?"),
            ChatMessage(
                role: .assistant,
                text:
                    "Actor сам следит, чтобы к его данным обращалась одна задача за раз. С блокировкой это делаете вы.\n\n- **Actor**: компилятор не даст прочитать данные снаружи без `await`.\n- **Блокировка**: про неё легко забыть, и ошибка проявится редко.\n\nПока actor ждёт `await`, к нему может войти другая задача, поэтому проверяйте состояние после каждого ожидания.",
                reasoning: "Нужно коротко сравнить два подхода.",
                metrics: .sample(speed: 42, tokens: 180, reasoning: 1.1)),
        ]

        static let longChat = [
            ChatMessage(role: .user, text: "Какая погода в Улан-Удэ и что надеть?"),
            ChatMessage(
                role: .assistant,
                text:
                    "Сейчас −18 °C, ветер 3 м/с. Наденьте пуховик, шапку и тёплую обувь.\n\n| Время | Температура |\n| :-- | --: |\n| Утро | −22 °C |\n| День | −15 °C |\n\n```swift\nlet feelsLike = temperature - wind * 0.7\n```",
                reasoning: "Сначала узнаю погоду, потом посоветую одежду.",
                metrics: .sample(speed: 38, tokens: 240, reasoning: 1.6, other: 1.3),
                toolActivities: [
                    ToolActivity(
                        id: UUID(), name: "get_weather", detail: "Улан-Удэ", state: .finished,
                        sources: [
                            ToolSource(title: "Open-Meteo", url: "https://open-meteo.com"),
                            ToolSource(title: "Прогноз", url: "https://example.com/forecast"),
                        ]),
                    ToolActivity(
                        id: UUID(), name: "read_url", detail: "example.com", state: .failed),
                ]),
            ChatMessage(role: .user, text: "Сделай из этого маленькое приложение"),
            ChatMessage(
                role: .assistant, text: "Готово: страница показывает погоду и совет.",
                errorMessage: "Ответ остановлен: не хватило памяти",
                metrics: .sample(speed: 35, tokens: 90)),
        ]

        static let project = MiniAppProject(
            files: [
                ("index.html", "<h1>Погода</h1>\n<p id=\"now\">−18 °C</p>"),
                ("styles.css", "body {\n  font-family: system-ui;\n}"),
                ("app.js", "document.title = 'Погода';"),
            ].compactMap { MiniAppFile(path: $0.0, content: $0.1) })

        static let agentMessageID = UUID()

        static let agentResult = AgentRunResult(
            baseline: [
                "index.html": "<h1>Погода</h1>\n<p id=\"now\">−18 °C</p>",
                "styles.css": "body {\n  font-family: serif;\n}",
            ],
            current: [
                "index.html":
                    "<title>Погода</title>\n<h1>Погода</h1>\n<p id=\"now\">−18 °C</p>\n<script src=\"app.js\"></script>",
                "styles.css": "body {\n  font-family: system-ui;\n}",
                "app.js": "document.title = 'Погода';",
            ])

        static let agentUndo = AgentProjectUndo(
            messageID: agentMessageID, result: agentResult, previousMode: .code)
        static let agentPending = AgentPendingEdits(
            messageID: agentMessageID, reason: .stopped, result: agentResult)

        static let agentSteps = [
            ToolActivity(id: UUID(), name: "list_files", detail: "", state: .finished),
            ToolActivity(id: UUID(), name: "read_file", detail: "index.html", state: .finished),
            ToolActivity(id: UUID(), name: "write_file", detail: "app.js", state: .finished),
            ToolActivity(
                id: UUID(), name: "patch_file", detail: "styles.css", state: .failed,
                note: "Фрагмент не найден"),
            ToolActivity(id: UUID(), name: "patch_file", detail: "styles.css", state: .finished),
            ToolActivity(id: UUID(), name: "check_project", detail: "", state: .finished),
        ]

        static let agentChat = [
            ChatMessage(role: .user, text: "Поменяй шрифт и вынеси код в отдельный файл"),
            ChatMessage(
                id: agentMessageID, role: .assistant,
                text: "Готово: шрифт теперь системный, а код лежит в `app.js`.",
                metrics: .sample(speed: 38, tokens: 640, other: 2.4), toolActivities: agentSteps,
                fileChanges: agentResult.changes()),
        ]

        static let runningAgentChat = [
            ChatMessage(role: .user, text: "Поменяй шрифт и вынеси код в отдельный файл"),
            ChatMessage(
                id: agentMessageID, role: .assistant, text: "", isStreaming: true,
                toolActivities: agentSteps.prefix(3) + [
                    ToolActivity(
                        id: UUID(), name: "patch_file", detail: "styles.css", state: .running)
                ]),
        ]

        static let citation = NotebookCitation(
            number: 1, chunkID: 1, sourceID: sourceID, sourceTitle: "Договор аренды.pdf", page: 2,
            headingPath: "Договор аренды.pdf › 3. Оплата",
            passage:
                "3.1. Арендатор платит 45 000 рублей в месяц не позднее пятого числа. 3.2. Обеспечительный платёж равен плате за один месяц и возвращается в течение 14 дней после выезда.",
            quote: "Арендатор платит 45 000 рублей в месяц не позднее пятого числа.", boxes: [],
            support: 0.9)

        private static let depositCitation = NotebookCitation(
            number: 2, chunkID: 2, sourceID: sourceID, sourceTitle: "Договор аренды.pdf", page: 4,
            headingPath: "Договор аренды.pdf › 5. Окончание договора и возврат залога",
            passage: citation.passage, quote: "", boxes: [], support: 0.8)

        static let tableID = UUID()
        private static let tableBlocks = [
            SourceBlock(kind: .heading, level: 1, text: "Платежи"),
            SourceBlock(
                kind: .paragraph,
                text: "Оплата считается с третьего числа. Квитанции лежат в общей папке."),
            SourceBlock(
                kind: .table,
                text: (["| Месяц | Плата | Коммунальные |", "| --- | --- | --- |"]
                    + ["Январь", "Февраль", "Март", "Апрель"].enumerated().map {
                        "| \($1) | 45 000 | \(5_200 + $0 * 310) |"
                    }).joined(separator: "\n")),
            SourceBlock(kind: .paragraph, text: "Летом коммунальные ниже: отопления нет."),
        ]
        static let tableCitation = NotebookCitation(
            number: 3, chunkID: 999, sourceID: tableID, sourceTitle: "Платежи.xlsx", page: nil,
            headingPath: "Платежи", passage: tableBlocks[2].text,
            quote: "| Март | 45 000 | 5820 |", boxes: [], support: 0.9)

        static func notes(in notebookID: UUID) -> [NotebookNote] {
            [
                NotebookNote(
                    notebookID: notebookID, title: "Сроки оплаты",
                    body: "Платить до пятого числа, 45 000 рублей. Залог возвращают за 14 дней.",
                    citations: [citation]),
                NotebookNote(notebookID: notebookID, title: "Спросить", body: "Кто чинит бойлер?"),
            ]
        }

        private static func fill(_ database: NotebookDatabase) throws {
            let notebook = Notebook(id: notebookID, title: "Аренда квартиры")
            try database.insert(notebook)
            try database.insert(Notebook(title: "Диплом", updatedAt: .now.addingTimeInterval(-9e4)))

            let text = citation.passage
            try database.insert(
                NotebookSource(
                    id: sourceID, notebookID: notebookID, kind: .pdf, title: "Договор аренды.pdf",
                    sha256: "1", status: .ready, progress: 1, language: "ru", pageCount: 6,
                    tokenCount: 5_400,
                    summary:
                        "Договор на 11 месяцев: плата 45 000 рублей, залог за один месяц, мелкий ремонт делает арендатор.",
                    topics: ["Оплата", "Залог", "Ремонт"],
                    questions: ["Когда платить за квартиру?", "Как вернуть залог?"]))
            try database.insert(
                NotebookSource(
                    id: tableID, notebookID: notebookID, kind: .text, title: "Платежи.xlsx",
                    fileName: "payments.xlsx", sha256: "4", status: .ready, progress: 1,
                    language: "ru", tokenCount: 900))
            try database.replaceDocument(
                sourceID: tableID, sourceTitle: "Платежи.xlsx", pages: [], blocks: tableBlocks,
                sections: [], chunks: [])
            try database.insert(
                NotebookSource(
                    notebookID: notebookID, kind: .web, title: "Права арендатора",
                    url: "https://example.com", sha256: "2", status: .failed,
                    error: "Сайт не ответил"))
            try database.insert(
                NotebookSource(
                    notebookID: notebookID, kind: .image, title: "Скан акта.jpg", sha256: "3",
                    status: .ready, progress: 1, pageCount: 1, tokenCount: 300))
            for question in [
                NotebookMessage(notebookID: notebookID, role: .user, text: "Когда платить?"),
                NotebookMessage(
                    notebookID: notebookID, role: .assistant,
                    text:
                        "Плату вносят не позднее пятого числа каждого месяца, 45 000 рублей [1]. Залог вернут в течение 14 дней после выезда [2]. Коммунальные платят отдельно, в марте — 5 820 рублей [3].",
                    reasoning: "Ответ есть в пункте 3.1.",
                    citations: [citation, depositCitation, tableCitation], mode: .full,
                    tokensPerSecond: 40, createdAt: .now.addingTimeInterval(1)),
                NotebookMessage(
                    notebookID: notebookID, role: .user, text: "Можно ли завести собаку?",
                    createdAt: .now.addingTimeInterval(2)),
                NotebookMessage(
                    notebookID: notebookID, role: .assistant, text: "В источниках этого нет.",
                    mode: .notFound, fallbackPassages: [citation],
                    createdAt: .now.addingTimeInterval(3)),
            ] { try database.upsert(question) }
            for note in notes(in: notebookID) { try database.upsert(note) }

            let store = AudioOverviewStore(database: database, notebookID: notebookID)
            try store.save(
                AudioOverview(
                    language: "ru", modelID: "sample", sourceIDs: [sourceID],
                    lines: [
                        .init(id: 0, speaker: .host, text: "О чём этот договор?", start: 0, end: 2),
                        .init(id: 1, speaker: .narrator, text: text, start: 2, end: 9),
                    ], duration: 10, levels: LAMDotWaveform.sample),
                recording: silence(seconds: 10))
        }

        private static func silence(seconds: Double) throws -> URL {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(UUID().uuidString).m4a")
            let file = try AVAudioFile(
                forWriting: url,
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 1,
                ])
            if let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(seconds * 44_100))
            {
                buffer.frameLength = buffer.frameCapacity
                try file.write(from: buffer)
            }
            return url
        }
    }
#endif
