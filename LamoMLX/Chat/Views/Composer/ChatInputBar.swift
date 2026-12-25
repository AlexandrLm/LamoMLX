import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Floating message composer in the Liquid Glass style (iOS 26+ / iOS 27).
///
/// Two glass elements share one `GlassEffectContainer`: the input field (with
/// the attachment button and strip inside) and the action button. When they
/// come together, appear or disappear, the glass flows between them.
///
/// The draft, attachments and actions live in `ChatModel`; only the local
/// state of system pickers and animations stays here.
struct ChatInputBar: View {
    @Bindable var model: ChatModel
    @FocusState.Binding var isFocused: Bool
    let maxWidth: CGFloat
    let onOpenVoice: () -> Void

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showsAttachMenu = false
    @State private var pendingAttachAction: AttachmentSheetAction?
    /// The one system picker that is on screen right now.
    @State private var systemPicker: AttachmentSheetAction?
    @State private var sendTick = 0
    @Namespace private var glassNamespace

    private static let unreadableImageMessage = String(
        localized: "Не удалось прочитать изображение.")

    private let control = ComposerActionButton.side

    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.bubble, style: .continuous)
    }

    private var placeholder: String {
        guard isAgentOn else { return String(localized: "Сообщение, файл или изображение") }
        return model.miniAppProject == nil
            ? String(localized: "Какое приложение сделать?")
            : String(localized: "Что изменить в приложении?")
    }

    private var isAgentOn: Bool { model.agentRuntimeEnabled && model.agentMode == .code }

    /// The agent is offered next to the text once the chat has an app to work
    /// on; before that it is switched on in the "+" menu.
    private var showsAgentButton: Bool {
        model.agentRuntimeEnabled && (isAgentOn || model.miniAppProject != nil)
    }

    private var isActive: Bool { model.isGenerating || model.canSend }

    /// The voice shortcut sits in the input row only while the composer is
    /// empty; as soon as there is text or an attachment, the send button takes
    /// its place and the field narrows.
    private var showsVoiceButton: Bool { !isActive }

    private var pickerPolicy: ChatAttachmentPickerPolicy {
        ChatAttachmentPickerPolicy(
            attachmentCount: model.pendingAttachments.count,
            visionImageCount: model.visionImageCount,
            allowsVision: model.variant.supportsImages,
            isGenerating: model.isGenerating
        )
    }

    // MARK: - Body

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                field
                    .glassEffectID("field", in: glassNamespace)

                // There is no button while there is nothing to send. It separates from the
                // input like a drop when text appears and is drawn back in when the text
                // is gone.
                if isActive {
                    actionButton
                        .glassMorph("action", in: glassNamespace)
                }
            }
        }
        .lamAnimation(LAMMotion.morph, value: isActive)
        .lamAnimation(LAMMotion.move, value: model.pendingAttachments.count)
        .lamAnimation(LAMMotion.fade, value: isFocused)
        .lamAnimation(LAMMotion.fade, value: model.isGenerating)
        .lamAnimation(LAMMotion.fade, value: model.attachmentNotice)
        .lamAnimation(LAMMotion.move, value: showsAgentButton)
        .frame(maxWidth: maxWidth)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: model.pendingAttachments.count)
        .sensoryFeedback(.impact(weight: .medium), trigger: sendTick)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: model.isGenerating)
        .photosPicker(
            isPresented: pickerBinding(for: .photos),
            selection: $pickerItems,
            maxSelectionCount: pickerPolicy.photoSelectionLimit,
            matching: .images,
            photoLibrary: .shared()
        )
        #if os(iOS)
            // The system pickers open only after the sheet is fully gone:
            // presenting over a dismissing sheet is silently dropped.
            .sheet(isPresented: $showsAttachMenu, onDismiss: runPendingAttachAction) {
                attachSheet
                    .padding(.top, 16)
                    .contentSheetChrome()
            }
            .fullScreenCover(isPresented: pickerBinding(for: .camera)) {
                CameraPicker(
                    onCapture: { data in
                        systemPicker = nil
                        model.attachImage(data)
                    },
                    onCancel: { systemPicker = nil }
                )
                .ignoresSafeArea()
            }
        #endif
        .fileImporter(
            isPresented: pickerBinding(for: .files),
            allowedContentTypes: ChatAttachmentSupport.contentTypes(),
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                model.attachFiles(urls)
            case .failure(let error):
                model.reportAttachmentImportError(error.localizedDescription)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard model.canAttachMoreAttachments, !model.isProcessingAttachments else {
                return false
            }
            model.attachFiles(urls)
            return true
        }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        model.attachImage(data)
                    } else {
                        model.reportAttachmentImportError(Self.unreadableImageMessage)
                    }
                }
                pickerItems = []
            }
        }
    }

    // MARK: - Field

    private var field: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.pendingAttachments.isEmpty {
                attachmentStrip
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let notice = model.attachmentNotice {
                LAMBanner(
                    role: .warning,
                    message: notice,
                    style: .inline
                )
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            HStack(alignment: .bottom, spacing: 0) {
                attachButton

                if showsAgentButton {
                    agentButton
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }

                TextField(
                    "",
                    text: $model.draft,
                    prompt: Text(placeholder).foregroundStyle(LAMColor.textTertiary),
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(LAMFont.body)
                .foregroundStyle(LAMColor.textPrimary)
                .tint(LAMColor.accent)
                .lineLimit(1 ... 6)
                .focused($isFocused)
                .submitLabel(.send)
                .onSubmit { send() }
                .padding(.trailing, showsVoiceButton ? 0 : 16)
                .padding(.vertical, 12)

                if showsVoiceButton {
                    voiceButton
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
        }
        .floatingGlass(in: fieldShape)
        .shadow(
            color: LAMColor.accent.opacity(model.isGenerating ? 0.24 : 0),
            radius: 16
        )
        .contentShape(fieldShape)
        .onTapGesture { isFocused = true }
    }

    // MARK: - Attachments

    private var attachmentStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(model.pendingAttachments) { attachment in
                    ChatAttachmentTile(
                        attachment: attachment,
                        onRemove: { model.removePendingAttachment(attachment.id) }
                    )
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 2)
        }
        .scrollIndicators(.hidden)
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
        .disabled(model.isProcessingAttachments)
        #if os(macOS)
            .popover(isPresented: $showsAttachMenu, arrowEdge: .top) {
                attachSheet
                    .frame(width: 340)
            }
            .onChange(of: showsAttachMenu) { _, shown in
                if !shown { runPendingAttachAction() }
            }
        #endif
        .accessibilityLabel(String(localized: "Прикрепить фото или файл"))
        .accessibilityValue(
            model.isProcessingAttachments
                ? String(localized: "Обрабатываем вложения…") : "")
    }

    private var attachSheet: some View {
        let policy = pickerPolicy
        return AttachmentSheet(
            canPickPhoto: policy.canPickPhoto,
            canPickFile: policy.canPickFile,
            photoSelectionLimit: policy.photoSelectionLimit,
            notice: policy.menuNotice,
            networkToolsEnabled: model.networkToolsEnabled,
            searchService: model.searchConfiguration.active.title,
            onSetNetworkTools: { model.setNetworkToolsEnabled($0) },
            agent: model.agentRuntimeEnabled
                ? .init(
                    isOn: isAgentOn, isLocked: model.isGenerating || model.isBusy,
                    set: { model.setAgentMode($0 ? .code : .chat) })
                : nil,
            onAction: { pendingAttachAction = $0 },
            onAttachPhotos: { images, failed in
                images.forEach(model.attachImage)
                if failed > 0 {
                    model.reportAttachmentImportError(Self.unreadableImageMessage)
                }
            }
        )
    }

    private func pickerBinding(for picker: AttachmentSheetAction) -> Binding<Bool> {
        Binding(
            get: { systemPicker == picker },
            set: { isPresented in
                if isPresented {
                    systemPicker = picker
                } else if systemPicker == picker {
                    systemPicker = nil
                }
            }
        )
    }

    private func runPendingAttachAction() {
        guard let action = pendingAttachAction else { return }
        pendingAttachAction = nil
        if action == .camera {
            openCamera()
        } else {
            systemPicker = action
        }
    }

    @ViewBuilder
    private var attachIcon: some View {
        ZStack {
            if model.isProcessingAttachments {
                LAMActivityDots(dotCount: 3, diameter: 2.5, spacing: 2.5, active: true)
            } else {
                Image(systemName: "plus")
                    .font(LAMFont.icon(.large))
                    .foregroundStyle(
                        model.isGenerating ? LAMColor.textTertiary : LAMColor.textPrimary
                    )
            }
        }
        .frame(width: control, height: control)
        .contentShape(Circle())
    }

    /// Switches between talking and working on the files of the mini app.
    private var agentButton: some View {
        Button {
            model.setAgentMode(isAgentOn ? .chat : .code)
        } label: {
            DotMatrixIcon(
                name: .code, dotSize: 1.6, spacing: 0.6,
                color: isAgentOn ? LAMColor.accent : LAMColor.textTertiary)
                .frame(width: 32, height: control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.lamIcon)
        .disabled(model.isGenerating || model.isBusy)
        .padding(.trailing, 6)
        .help(String(localized: "Режим агента"))
        .accessibilityLabel(String(localized: "Режим агента"))
        .accessibilityAddTraits(isAgentOn ? [.isToggle, .isSelected] : .isToggle)
        .sensoryFeedback(.selection, trigger: isAgentOn)
    }

    private var voiceButton: some View {
        Button {
            isFocused = false
            onOpenVoice()
        } label: {
            Image(systemName: "waveform")
                .font(LAMFont.icon(.large))
                .foregroundStyle(model.isBusy ? LAMColor.textTertiary : LAMColor.textPrimary)
                .frame(width: control, height: control)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .help(String(localized: "Голосовой режим"))
        .accessibilityLabel(String(localized: "Голосовой режим"))
    }

    private var actionButton: some View {
        ComposerActionButton(
            isAnswering: model.isGenerating,
            isStopping: model.isStopping,
            canSend: model.canSend,
            onSend: send,
            onStop: { model.stop() }
        )
    }

    private func openCamera() {
        #if os(iOS)
            Task {
                guard await CameraCapture.requestAccess() else {
                    model.reportAttachmentImportError(CameraCapture.deniedMessage)
                    return
                }
                systemPicker = .camera
            }
        #endif
    }

    private func send() {
        guard model.canSend else { return }
        isFocused = false
        sendTick += 1
        model.send()
    }
}
