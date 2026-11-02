import SwiftUI

@MainActor
struct ContentView: View {
    @State private var model: ChatModel
    @State private var isPinnedToBottom = true
    @FocusState private var isInputFocused: Bool

    private let bottomID = "conversation-bottom"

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
            .navigationTitle(ChatModel.appTitle)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    if model.isReady {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                Task { await model.clearConversation() }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .disabled(model.messages.isEmpty || model.isGenerating)
                            .accessibilityLabel("Очистить чат")
                        }
                    }
                }
        }
        .task {
            #if DEBUG
                if CommandLine.arguments.contains("--smoke-test") {
                    await model.runSmokeTest()
                }
            #endif
        }
    }

    // MARK: - Welcome

    private var welcomeView: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.purple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 88, height: 88)
                    .shadow(color: Color.accentColor.opacity(0.25), radius: 18, y: 8)

                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 6) {
                Text(ChatModel.appTitle)
                    .font(.largeTitle.bold())
                Text("LiquidAI \(ChatModel.modelTitle)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text(
                "Модель работает полностью на устройстве. При первом запуске она скачается с Hugging Face (\(ChatModel.approximateSize)), дальше загружается из кэша."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440)

            Button {
                Task { await model.load() }
            } label: {
                Label("Загрузить модель", systemImage: "arrow.down.circle.fill")
                    .frame(maxWidth: 260)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            #if targetEnvironment(simulator)
                Label(
                    "Симулятор iOS не поддерживает MLX. Запустите на iPhone, iPad или Mac.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            #endif
        }
        .padding(28)
    }

    // MARK: - Loading

    private func downloadView(progress: Double) -> some View {
        VStack(spacing: 14) {
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .frame(maxWidth: 320)

            Text("Скачивание модели… \(Int(progress * 100))%")
                .font(.headline)

            Text("Первый запуск скачивает \(ChatModel.approximateSize). Это происходит только один раз.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(28)
    }

    private var loadingView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("Загрузка модели в память…")
                .font(.headline)
            Text("Обычно занимает несколько секунд.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(28)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 36))
                .foregroundStyle(.orange)

            Text("Не удалось загрузить модель")
                .font(.headline)

            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
                .textSelection(.enabled)

            Button(model.hasStartedDownload ? "Продолжить" : "Повторить") {
                model.retry()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(28)
    }

    // MARK: - Conversation

    private var conversationView: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if model.messages.isEmpty {
                            emptyConversationView
                        }

                        ForEach(model.messages) { message in
                            MessageRow(
                                message: message,
                                assistantName: ChatModel.shortName,
                                onRetry: { model.retry(message.id) }
                            )
                            .id(message.id)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id(bottomID)
                    }
                    .frame(maxWidth: 780)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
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
                            Image(systemName: "chevron.down")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 36, height: 36)
                                .background(.regularMaterial, in: Circle())
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(0.08))
                                )
                                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 18)
                        .padding(.bottom, 12)
                        .accessibilityLabel("Прокрутить вниз")
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                }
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
            }

            inputBar
        }
    }

    private var emptyConversationView: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.tint)
            Text("Чем помочь?")
                .font(.title3.bold())
            Text("Напишите сообщение — модель ответит прямо на устройстве.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 100)
    }

    private var inputBar: some View {
        VStack(spacing: 0) {
            Divider()
                .opacity(0.5)

            HStack(alignment: .bottom, spacing: 10) {
                TextField("Сообщение…", text: $model.draft, axis: .vertical)
                    .lineLimit(1 ... 6)
                    .focused($isInputFocused)
                    .submitLabel(.send)
                    .onSubmit {
                        model.send()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(
                                isInputFocused
                                    ? Color.accentColor.opacity(0.6)
                                    : Color.primary.opacity(0.08),
                                lineWidth: 1
                            )
                    )
                    .animation(.easeOut(duration: 0.15), value: isInputFocused)

                if model.isGenerating {
                    Button {
                        model.stop()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color.red)

                            if model.isStopping {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(.white)
                            } else {
                                Image(systemName: "stop.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 32, height: 32)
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
                            .frame(width: 32, height: 32)
                            .background(
                                canSend ? Color.accentColor : Color.primary.opacity(0.1),
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .accessibilityLabel("Отправить")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    private var canSend: Bool {
        !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
