import SwiftUI

@MainActor
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase

    @State private var model: ChatModel
    @State private var library = ModelLibrary()
    @State private var isPinnedToBottom = true
    @State private var showsMetrics = false
    @State private var showsSettings = false
    @FocusState private var isInputFocused: Bool

    private let bottomID = "conversation-bottom"
    private let columnWidth: CGFloat = 720

    init(model: ChatModel) {
        _model = State(initialValue: model)
    }

    init() {
        _model = State(initialValue: ChatModel())
    }

    var body: some View {
        NavigationStack {
            Group {
                switch model.phase {
                case .idle:
                    welcomeView
                case .downloading(let progress):
                    downloadView(progress: progress)
                case .loading:
                    loadingView
                case .failed(let message):
                    errorView(message)
                case .ready:
                    conversationView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(ChatModel.appTitle)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            showsSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Настройки")

                        Button {
                            showsMetrics = true
                        } label: {
                            Image(systemName: "gauge.with.dots.needle.67percent")
                        }
                        .accessibilityLabel("Показатели")

                        if model.isReady {
                            Button {
                                Task { await model.clearConversation() }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .disabled(
                                model.messages.isEmpty || model.isGenerating || model.isBusy)
                            .accessibilityLabel("Очистить чат")
                        }
                    }
                }
        }
        .sheet(isPresented: $showsMetrics) {
            MetricsView(model: model)
        }
        .sheet(isPresented: $showsSettings) {
            SettingsView(model: model, library: library)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                model.handleSceneBecameActive()
            }
        }
        .onChange(of: showsSettings) { _, isShowing in
            if !isShowing {
                model.applySettingsIfNeeded()
            }
        }
        .alert("Загрузка не завершена", isPresented: downloadResumeBinding) {
            Button("Продолжить") {
                model.dismissDownloadResumeOffer()
                model.retry()
            }
            Button("Позже", role: .cancel) {
                model.dismissDownloadResumeOffer()
            }
        } message: {
            Text("Можно продолжить с того же места: уже скачанные файлы останутся в кэше.")
        }
        .task {
            #if DEBUG
                if CommandLine.arguments.contains("--smoke-test") {
                    await model.runSmokeTest()
                }
                if CommandLine.arguments.contains("--tools-smoke-test") {
                    await AgentTools.runSmokeTest()
                }
            #endif
        }
    }

    // MARK: - Welcome

    private var welcomeView: some View {
        VStack(spacing: 26) {
            Image(systemName: "sparkles")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 92, height: 92)
                .glassEffect(
                    .regular.tint(Color.accentColor.opacity(0.16)),
                    in: Circle()
                )

            VStack(spacing: 7) {
                Text("Приватный чат")
                    .font(.title2.weight(.semibold))
                Text(model.variant.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text(
                library.isDownloaded(model.variant)
                    ? "Модель уже скачана — загрузка в память займёт несколько секунд."
                    : "Ответы генерируются на устройстве. Модель скачается один раз — \(model.variant.approximateSize) с Hugging Face."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 380)

            Button {
                Task { await model.load() }
            } label: {
                Text("Загрузить модель")
                    .font(.body.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(!canLoadModel)

            if !canLoadModel {
                Text("Дождитесь окончания скачивания в настройках.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            #if targetEnvironment(simulator)
                Label(
                    "Симулятор iOS не поддерживает MLX. Запустите на iPhone, iPad или Mac.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            #endif
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Setup states

    private func downloadView(progress: Double) -> some View {
        VStack(spacing: 22) {
            Text("\(Int(progress * 100))%")
                .font(.system(size: 52, weight: .semibold, design: .rounded))
                .monospacedDigit()

            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(.accentColor)
                .frame(maxWidth: 240)

            VStack(spacing: 4) {
                Text("Скачивание модели")
                    .font(.headline)
                Text("Один раз · \(model.variant.approximateSize)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var loadingView: some View {
        VStack(spacing: 18) {
            ProgressView()
                .controlSize(.large)

            VStack(spacing: 4) {
                Text("Загрузка в память")
                    .font(.headline)
                Text("Обычно несколько секунд.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 34))
                .foregroundStyle(.orange)

            VStack(spacing: 7) {
                Text("Не удалось загрузить модель")
                    .font(.headline)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .frame(maxWidth: 420)
            }

            Button(model.hasStartedDownload ? "Продолжить" : "Повторить") {
                model.retry()
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Conversation

    private var conversationView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if model.messages.isEmpty {
                        emptyConversationView
                    }

                    ForEach(model.messages) { message in
                        MessageRow(
                            message: message,
                            isReasoningExpanded: model.isReasoningExpanded(message.id),
                            onToggleReasoning: { model.toggleReasoning(message.id) },
                            onRetry: retryAction(for: message)
                        )
                        .id(message.id)
                    }

                    Color.clear
                        .frame(height: 1)
                        .id(bottomID)
                }
                .frame(maxWidth: columnWidth)
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height
                    >= geometry.contentSize.height - 44
            } action: { _, pinned in
                isPinnedToBottom = pinned
            }
            .overlay(alignment: .bottomTrailing) {
                if !isPinnedToBottom {
                    Button {
                        isPinnedToBottom = true
                        scrollToBottom(proxy, animated: true)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 38, height: 38)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 20)
                    .padding(.bottom, 10)
                    .accessibilityLabel("Прокрутить вниз")
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .animation(.snappy(duration: 0.2), value: isPinnedToBottom)
            .onChange(of: model.messages.count) {
                // A new message is the user's own turn or a fresh answer;
                // always take them to it.
                isPinnedToBottom = true
                scrollToBottom(proxy, animated: true)
            }
            .onChange(of: model.scrollTick) {
                guard isPinnedToBottom else { return }
                scrollToBottom(proxy)
            }
            .onChange(of: isInputFocused) { _, focused in
                if focused {
                    isPinnedToBottom = true
                    scrollToBottom(proxy, animated: true)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                inputBar
            }
        }
    }

    private var emptyConversationView: some View {
        VStack(spacing: 9) {
            Image(systemName: "sparkles")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.tertiary)
            Text("Чем помочь?")
                .font(.title3.weight(.semibold))
            Text("Напишите сообщение — отвечу на этом устройстве.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 130)
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField("Сообщение", text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1 ... 6)
                .focused($isInputFocused)
                .submitLabel(.send)
                .onSubmit {
                    model.send()
                }
                .padding(.leading, 18)
                .padding(.trailing, 4)
                .padding(.vertical, 12)

            inputActionButton
                .padding(.trailing, 7)
                .padding(.bottom, 7)
        }
        .glassEffect(.regular, in: Capsule())
        .frame(maxWidth: columnWidth)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var inputActionButton: some View {
        if model.isGenerating {
            Button {
                model.stop()
            } label: {
                ZStack {
                    Circle()
                        .fill(.fill.quaternary)

                    if model.isStopping {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.primary)
                    }
                }
                .frame(width: 34, height: 34)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.isStopping)
            .accessibilityLabel("Остановить")
        } else {
            Button {
                model.send()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(canSend ? Color.white : Color.secondary)
                    .frame(width: 34, height: 34)
                    .background(
                        canSend ? Color.accentColor : Color.primary.opacity(0.08),
                        in: Circle()
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .animation(.snappy(duration: 0.15), value: canSend)
            .accessibilityLabel("Отправить")
        }
    }

    private func retryAction(for message: ChatMessage) -> (() -> Void)? {
        guard message.role == .assistant,
            message.id == model.messages.last?.id,
            !message.isStreaming
        else { return nil }

        return { model.retry(message.id) }
    }

    private var downloadResumeBinding: Binding<Bool> {
        Binding(
            get: { model.offersDownloadResume },
            set: { isPresented in
                if !isPresented {
                    model.dismissDownloadResumeOffer()
                }
            }
        )
    }

    private var canLoadModel: Bool {
        library.activeDownloadID == nil || library.isDownloaded(model.variant)
    }

    private var canSend: Bool {
        !model.isBusy
            && !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = false) {
        if animated {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(bottomID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomID, anchor: .bottom)
        }
    }
}

#Preview("Разговор") {
    ContentView(model: .previewWithConversation())
}

#Preview("Пустой чат") {
    ContentView(model: .preview())
}
