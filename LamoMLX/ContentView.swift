import SwiftUI

struct ContentView: View {
    @State private var model = ChatModel()
    @FocusState private var isInputFocused: Bool

    private let bottomID = "conversation-bottom"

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
            .navigationTitle("LFM3 Chat")
            .toolbar {
                if model.isReady {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            model.clearConversation()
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
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 52, weight: .semibold))
                .foregroundStyle(.tint)

            VStack(spacing: 6) {
                Text("LFM3 Chat")
                    .font(.largeTitle.bold())
                Text("LiquidAI LFM3 1.7B · 4-bit MLX")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text(
                "Модель работает полностью на устройстве. При первом запуске она скачается с Hugging Face (≈ 1 ГБ), дальше загружается из кэша."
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

            Text("Первый запуск скачивает ≈ 1 ГБ. Это происходит только один раз.")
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

            Button("Повторить") {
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
                    LazyVStack(spacing: 14) {
                        if model.messages.isEmpty {
                            emptyConversationView
                        }

                        ForEach(model.messages) { message in
                            MessageBubble(message: message)
                                .id(message.id)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id(bottomID)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.messages.count) {
                    scrollToBottom(proxy, animated: true)
                }
                .onChange(of: model.messages.last?.text) {
                    scrollToBottom(proxy)
                }
                .onChange(of: isInputFocused) { _, focused in
                    if focused {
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
                .font(.system(size: 30))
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
                    Color.gray.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )

            if model.isGenerating {
                Button {
                    model.stop()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Остановить")
            } else {
                Button {
                    model.send()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 30))
                }
                .buttonStyle(.plain)
                .disabled(
                    model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
                .accessibilityLabel("Отправить")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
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

struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if message.role == .user {
                Spacer(minLength: 44)
            }

            VStack(alignment: .leading, spacing: 6) {
                if message.text.isEmpty, message.isStreaming {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Печатает…")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(message.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .foregroundStyle(message.role == .user ? Color.white : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        message.role == .user
                            ? Color.accentColor
                            : Color.gray.opacity(0.15)
                    )
            )

            if message.role == .assistant {
                Spacer(minLength: 44)
            }
        }
        .frame(
            maxWidth: .infinity,
            alignment: message.role == .user ? .trailing : .leading
        )
    }
}

#Preview {
    ContentView()
}
