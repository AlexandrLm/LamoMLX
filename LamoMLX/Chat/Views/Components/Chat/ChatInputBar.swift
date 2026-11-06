import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Плавающий композер сообщений в стиле Liquid Glass (iOS 26+ / iOS 27).
///
/// Три стеклянных элемента в одном `GlassEffectContainer`: кнопка вложений,
/// поле ввода и кнопка действия. Когда они сближаются или появляются/исчезают,
/// стекло перетекает между ними (morphing). На iOS < 26 — аккуратный фолбэк
/// на материал.
///
/// Не хранит состояние чата: черновик, вложения и действия приходят от родителя.
struct ChatInputBar: View {
    @Binding var draft: String
    @FocusState.Binding var isFocused: Bool
    let attachments: [ChatAttachment]
    /// VL-модели принимают фото и PDF; текстовые — только файлы с текстом.
    let allowsVisionAttachments: Bool
    let canAttachMoreAttachments: Bool
    let canAttachMoreImages: Bool
    let isProcessingAttachments: Bool
    let attachmentNotice: String?
    let isGenerating: Bool
    let isStopping: Bool
    let agentMode: AgentMode
    let showsAgentModeSwitch: Bool
    let canChangeAgentMode: Bool
    let onSetAgentMode: (AgentMode) -> Void
    let canSend: Bool
    let maxWidth: CGFloat
    let onAddImage: (Data) -> Void
    let onAddFiles: ([URL]) -> Void
    let onRemoveAttachment: (UUID) -> Void
    let onImportFailed: (String) -> Void
    let onSend: () -> Void
    let onStop: () -> Void

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showsPhotoPicker = false
    @State private var showsFileImporter = false
    @State private var showsCamera = false
    @State private var sendTick = 0
    @Namespace private var glassNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let control: CGFloat = 44

    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.composer, style: .continuous)
    }

    private var placeholder: String {
        allowsVisionAttachments
            ? String(localized: "Сообщение, файл или изображение")
            : String(localized: "Сообщение или файл")
    }

    private var isActive: Bool { isGenerating || canSend }

    private var visionImageCount: Int {
        attachments.reduce(0) { $0 + $1.images.count }
    }

    private var photoSelectionLimit: Int {
        max(
            1,
            min(
                ChatAttachmentSupport.maxAttachments - attachments.count,
                ChatAttachmentSupport.maxVisionImages - visionImageCount))
    }

    private var allowedContentTypes: [UTType] {
        ChatAttachmentSupport.contentTypes(
            allowsVision: allowsVisionAttachments)
    }

    private var canPickPhoto: Bool {
        canAttachMoreAttachments && canAttachMoreImages && !isGenerating
    }

    private var canPickFile: Bool {
        canAttachMoreAttachments && !isGenerating
    }

    // MARK: - Body

    var body: some View {
        GlassGroup(spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                attachButton
                    .glassID("attach", in: glassNamespace)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))

                field
                    .glassID("field", in: glassNamespace)

                // Кнопки нет, пока нечего отправлять. Когда появляется текст,
                // она отделяется от строки ввода каплей, а когда текст
                // исчезает, втягивается обратно.
                if isActive {
                    actionButton
                        .glassMorph("action", in: glassNamespace)
                }
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.72), value: isActive)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: attachments.count)
        .animation(.easeOut(duration: 0.22), value: isFocused)
        .animation(.easeOut(duration: 0.3), value: isGenerating)
        .animation(.easeOut(duration: 0.2), value: attachmentNotice)
        .frame(maxWidth: maxWidth)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: attachments.count)
        .sensoryFeedback(.impact(weight: .medium), trigger: sendTick)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: isGenerating)
        .photosPicker(
            isPresented: $showsPhotoPicker,
            selection: $pickerItems,
            maxSelectionCount: photoSelectionLimit,
            matching: .images,
            photoLibrary: .shared()
        )
        #if os(iOS)
            .fullScreenCover(isPresented: $showsCamera) {
                CameraPicker(
                    onCapture: { data in
                        showsCamera = false
                        onAddImage(data)
                    },
                    onCancel: { showsCamera = false }
                )
                .ignoresSafeArea()
            }
        #endif
        .fileImporter(
            isPresented: $showsFileImporter,
            allowedContentTypes: allowedContentTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                onAddFiles(urls)
            case .failure(let error):
                onImportFailed(error.localizedDescription)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard canAttachMoreAttachments, !isProcessingAttachments else {
                return false
            }
            onAddFiles(urls)
            return true
        }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        onAddImage(data)
                    } else {
                        onImportFailed(
                            String(localized: "Не удалось прочитать изображение."))
                    }
                }
                pickerItems = []
            }
        }
    }

    // MARK: - Field

    private var field: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsAgentModeSwitch {
                agentModeSwitch
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
            }

            if !attachments.isEmpty {
                attachmentStrip
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let attachmentNotice {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                    Text(attachmentNotice)
                        .font(LAMFont.micro(10))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(LAMColor.warning)
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            TextField(
                "",
                text: $draft,
                prompt: Text(placeholder).foregroundStyle(LAMColor.textTertiary),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(LAMFont.body(16))
            .foregroundStyle(LAMColor.textPrimary)
            .tint(LAMColor.accent)
            .lineLimit(1 ... 6)
            .focused($isFocused)
            .submitLabel(.send)
            .onSubmit { if canSend { send() } }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .floatingGlass(in: fieldShape)

        .shadow(
            color: LAMColor.accent.opacity(isGenerating ? 0.24 : 0),
            radius: 16
        )
        .contentShape(fieldShape)
        .onTapGesture { isFocused = true }
    }

    // MARK: - Agent mode

    /// Compact chat/code switch. The mode is sticky per conversation and is
    /// only changeable while the model is idle.
    private var agentModeSwitch: some View {
        HStack(spacing: 2) {
            ForEach(AgentMode.allCases, id: \.self) { mode in
                Button {
                    onSetAgentMode(mode)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: symbol(for: mode))
                            .font(.system(size: 8, weight: .semibold))

                        Text(title(for: mode))
                            .font(LAMFont.micro(9.5))
                    }
                    .foregroundStyle(
                        agentMode == mode
                            ? LAMColor.onSignal : LAMColor.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(
                            agentMode == mode ? LAMColor.signal : Color.clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!canChangeAgentMode)
            }
        }
        .padding(2)
        .background(Capsule().fill(LAMColor.surfaceMuted.opacity(0.8)))
        .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
        .opacity(canChangeAgentMode ? 1 : 0.55)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Режим агента"))
    }

    private func title(for mode: AgentMode) -> String {
        switch mode {
        case .chat: return String(localized: "Чат")
        case .code: return String(localized: "Агент")
        }
    }

    private func symbol(for mode: AgentMode) -> String {
        switch mode {
        case .chat: return "bubble.left"
        case .code: return "chevron.left.forwardslash.chevron.right"
        }
    }

    // MARK: - Attachments

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    ChatAttachmentTile(
                        attachment: attachment,
                        size: .compact,
                        onRemove: { onRemoveAttachment(attachment.id) }
                    )
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 2)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - Buttons

    private var attachButton: some View {
        Group {
            if allowsVisionAttachments {
                Menu {
                    #if os(iOS)
                        if CameraCapture.isAvailable {
                            Button {
                                openCamera()
                            } label: {
                                Label(
                                    String(localized: "Камера"),
                                    systemImage: "camera")
                            }
                            .disabled(!canPickPhoto)
                        }
                    #endif

                    Button {
                        showsPhotoPicker = true
                    } label: {
                        Label(String(localized: "Фото"), systemImage: "photo")
                    }
                    .disabled(!canPickPhoto)

                    Button {
                        showsFileImporter = true
                    } label: {
                        Label(String(localized: "Файл"), systemImage: "doc")
                    }
                    .disabled(!canPickFile)
                } label: {
                    attachIcon
                }
                .menuIndicator(.hidden)
            } else {
                Button {
                    showsFileImporter = true
                } label: {
                    attachIcon
                }
                .disabled(!canPickFile)
            }
        }
        .buttonStyle(.plain)
        .floatingGlass(in: Circle(), interactive: true)
        .disabled(
            isGenerating || isProcessingAttachments || !canAttachMoreAttachments)
        .accessibilityLabel(
            allowsVisionAttachments
                ? String(localized: "Прикрепить фото или файл")
                : String(localized: "Прикрепить файл"))
    }

    @ViewBuilder
    private var attachIcon: some View {
        ZStack {
            if isProcessingAttachments {
                ProgressView()
                    .controlSize(.small)
                    .tint(LAMColor.textPrimary)
            } else {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(
                        isGenerating ? LAMColor.textTertiary : LAMColor.textPrimary
                    )
            }
        }
        .frame(width: control, height: control)
        .contentShape(Circle())
    }

    private var actionButton: some View {
        Button {
            isGenerating ? onStop() : send()
        } label: {
            ZStack {
                if isStopping {
                    LAMActivityDots(
                        dotCount: 3,
                        diameter: 2.5,
                        spacing: 2.5,
                        active: true
                    )
                    .transition(.opacity)
                } else {
                    Image(systemName: isGenerating ? "stop.fill" : "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(LAMColor.onSignal)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: control, height: control)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .floatingGlass(
            in: Circle(),
            tint: LAMColor.signal,
            interactive: true
        )
        .disabled(isGenerating ? isStopping : !canSend)
        .animation(.snappy(duration: 0.2), value: isStopping)
        .accessibilityLabel(isGenerating ? String(localized: "Остановить") : String(localized: "Отправить"))
    }

    private func openCamera() {
        #if os(iOS)
            Task {
                guard await CameraCapture.requestAccess() else {
                    onImportFailed(CameraCapture.deniedMessage)
                    return
                }
                showsCamera = true
            }
        #endif
    }

    private func send() {
        sendTick += 1
        onSend()
    }
}
