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
        GlassGroup(spacing: 12) {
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
            .tint(LAMColor.signal)
            .lineLimit(1 ... 6)
            .focused($isFocused)
            .submitLabel(.send)
            .onSubmit { if canSend { send() } }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .glassSurface(in: fieldShape)

        .shadow(
            color: LAMColor.signal.opacity(isGenerating ? 0.24 : 0),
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
        .glassSurface(in: Circle(), interactive: true)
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
        .glassSurface(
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


// MARK: - Liquid Glass helpers

@available(iOS 26.0, *)
private func makeGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass = Glass.regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}

private extension View {
    /// Liquid Glass на iOS 26+, материал на старых системах.
    @ViewBuilder
    func glassSurface<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(makeGlass(tint: tint, interactive: interactive), in: shape)
        } else {
            background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(tint ?? LAMColor.surface.opacity(0.88))
                    shape.stroke(LAMColor.border, lineWidth: 0.75)
                }
            }
            .shadow(color: .black.opacity(0.14), radius: 12, x: 0, y: 4)
        }
    }

    /// Стекло, которое появляется и исчезает, перетекая из соседнего стекла
    /// внутри `GlassEffectContainer` (эффект капли). На старых системах это
    /// обычное масштабирование с проявлением.
    @ViewBuilder
    func glassMorph(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, *) {
            glassEffectID(id, in: namespace)
                .glassEffectTransition(.matchedGeometry)
        } else {
            transition(.scale(scale: 0.4, anchor: .trailing).combined(with: .opacity))
        }
    }

    /// Идентификатор для морфинга стекла внутри `GlassEffectContainer`.
    @ViewBuilder
    func glassID(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, *) {
            glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
}

/// `GlassEffectContainer` на iOS 26+, обычный контейнер на старых системах.
private struct GlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
    }
}