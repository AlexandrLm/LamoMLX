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
    /// VL-модели отправляют фото в энкодер; текстовые читают их через OCR.
    let allowsVisionAttachments: Bool
    let canAttachMoreAttachments: Bool
    let canAttachMoreImages: Bool
    let isProcessingAttachments: Bool
    let attachmentNotice: String?
    let isGenerating: Bool
    let isStopping: Bool
    let canSend: Bool
    let networkToolsEnabled: Bool
    let maxWidth: CGFloat
    let onAddImage: (Data) -> Void
    let onAddFiles: ([URL]) -> Void
    let onRemoveAttachment: (UUID) -> Void
    let onImportFailed: (String) -> Void
    let onSetNetworkTools: (Bool) -> Void
    let onSend: () -> Void
    let onStop: () -> Void

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showsPhotoPicker = false
    @State private var showsFileImporter = false
    @State private var showsCamera = false
    @State private var showsAttachMenu = false
    @State private var pendingAttachAction: AttachmentSheetAction?
    @State private var sendTick = 0
    @Namespace private var glassNamespace

    private let control: CGFloat = 44

    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.composer, style: .continuous)
    }

    private var placeholder: String {
        String(localized: "Сообщение, файл или изображение")
    }

    private var isActive: Bool { isGenerating || canSend }

    private var visionImageCount: Int {
        attachments.reduce(0) { $0 + $1.images.count }
    }

    private var photoSelectionLimit: Int {
        let attachmentRoom =
            ChatAttachmentSupport.maxAttachments - attachments.count
        // OCR processes one photo at a time, so a text-only model picks one.
        let imageRoom =
            allowsVisionAttachments
            ? ChatAttachmentSupport.maxVisionImages - visionImageCount
            : 1
        return max(1, min(attachmentRoom, imageRoom))
    }

    private var allowedContentTypes: [UTType] {
        ChatAttachmentSupport.contentTypes()
    }

    private var canPickPhoto: Bool {
        guard canAttachMoreAttachments, !isGenerating else { return false }
        return !allowsVisionAttachments || canAttachMoreImages
    }

    private var canPickFile: Bool {
        canAttachMoreAttachments && !isGenerating
    }

    /// Why the sheet greys out some sources, most important reason first.
    private var attachMenuNotice: String? {
        if isGenerating {
            return String(localized: "Вложения можно добавить после ответа.")
        }
        if !canAttachMoreAttachments { return ChatModel.attachmentCountMessage }
        if !canPickPhoto { return ChatModel.visionImageCountMessage }
        return nil
    }

    // MARK: - Body

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                attachButton
                    .glassEffectID("attach", in: glassNamespace)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))

                field
                    .glassEffectID("field", in: glassNamespace)

                // Кнопки нет, пока нечего отправлять. Когда появляется текст,
                // она отделяется от строки ввода каплей, а когда текст
                // исчезает, втягивается обратно.
                if isActive {
                    actionButton
                        .glassMorph("action", in: glassNamespace)
                }
            }
        }
        .lamAnimation(.spring(response: 0.45, dampingFraction: 0.72), value: isActive)
        .lamAnimation(.spring(response: 0.38, dampingFraction: 0.82), value: attachments.count)
        .lamAnimation(.easeOut(duration: 0.22), value: isFocused)
        .lamAnimation(.easeOut(duration: 0.3), value: isGenerating)
        .lamAnimation(.easeOut(duration: 0.2), value: attachmentNotice)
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
            // The system pickers open only after the sheet is fully gone:
            // presenting over a dismissing sheet is silently dropped.
            .sheet(isPresented: $showsAttachMenu, onDismiss: runPendingAttachAction) {
                attachSheet
                    .attachSheetChrome()
            }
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
            if !attachments.isEmpty {
                attachmentStrip
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let attachmentNotice {
                LAMBanner(
                    role: .warning,
                    message: attachmentNotice,
                    style: .inline
                )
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
        Button {
            #if os(iOS)
                isFocused = false
            #endif
            showsAttachMenu = true
        } label: {
            attachIcon
        }
        .buttonStyle(.plain)
        .floatingGlass(in: Circle(), interactive: true)
        .disabled(isProcessingAttachments)
        #if os(macOS)
            .popover(isPresented: $showsAttachMenu, arrowEdge: .top) {
                attachSheet
                    .frame(width: 320)
            }
            .onChange(of: showsAttachMenu) { _, shown in
                if !shown { runPendingAttachAction() }
            }
        #endif
        .accessibilityLabel(String(localized: "Прикрепить фото или файл"))
        .accessibilityValue(
            isProcessingAttachments
                ? String(localized: "Обрабатываем вложения…") : "")
    }

    private var attachSheet: some View {
        AttachmentSheet(
            canPickPhoto: canPickPhoto,
            canPickFile: canPickFile,
            photoSelectionLimit: photoSelectionLimit,
            notice: attachMenuNotice,
            networkToolsEnabled: networkToolsEnabled,
            onSetNetworkTools: onSetNetworkTools,
            onAction: { pendingAttachAction = $0 },
            onAttachPhotos: { images, failed in
                images.forEach(onAddImage)
                if failed > 0 {
                    onImportFailed(
                        String(localized: "Не удалось прочитать изображение."))
                }
            }
        )
    }

    private func runPendingAttachAction() {
        guard let action = pendingAttachAction else { return }
        pendingAttachAction = nil
        switch action {
        case .camera: openCamera()
        case .photos: showsPhotoPicker = true
        case .files: showsFileImporter = true
        }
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
        .lamAnimation(.snappy(duration: 0.2), value: isStopping)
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

// MARK: - Sheet chrome

extension View {
    /// The sheet is as tall as its content: a short menu, not a half screen.
    fileprivate func attachSheetChrome() -> some View {
        modifier(AttachSheetChrome())
    }
}

private struct AttachSheetChrome: ViewModifier {
    @State private var height: CGFloat = 360

    func body(content: Content) -> some View {
        content
            // Room for the drag indicator above the first row.
            .padding(.top, 8)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                height = $0
            }
            .frame(maxHeight: .infinity, alignment: .top)
            #if os(iOS)
                .presentationDetents([.height(height)])
                .presentationDragIndicator(.visible)
            #endif
    }
}
