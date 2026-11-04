import PhotosUI
import SwiftUI

/// The floating message composer. It owns no chat state; the parent supplies
/// the draft binding, the attachments and the actions.
struct ChatInputBar: View {
    @Binding var draft: String
    @FocusState.Binding var isFocused: Bool
    let images: [ChatImage]
    let canAttachImages: Bool
    let isGenerating: Bool
    let isStopping: Bool
    let canSend: Bool
    let maxWidth: CGFloat
    let onAddImage: (Data) -> Void
    let onRemoveImage: (UUID) -> Void
    let onSend: () -> Void
    let onStop: () -> Void

    @State private var selectedPhoto: PhotosPickerItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !images.isEmpty {
                attachmentStrip
            }

            HStack(alignment: .bottom, spacing: 6) {
                if canAttachImages {
                    attachButton
                        .padding(.leading, 7)
                        .padding(.bottom, 7)
                }

                TextField(
                    canAttachImages ? "Сообщение или изображение" : "Сообщение",
                    text: $draft,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(LAMFont.body(16))
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(1 ... 6)
                .focused($isFocused)
                .submitLabel(.send)
                .onSubmit(onSend)
                .padding(.leading, canAttachImages ? 4 : 17)
                .padding(.trailing, 4)
                .padding(.vertical, 11)

                actionButton
                    .padding(.trailing, 6)
                    .padding(.bottom, 6)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: LAMRadius.composer, style: .continuous)
                .fill(LAMColor.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LAMRadius.composer, style: .continuous)
                .strokeBorder(
                    isFocused ? LAMColor.signal.opacity(0.62) : LAMColor.border,
                    lineWidth: isFocused ? 1 : 0.75
                )
        )
        .animation(.easeOut(duration: 0.18), value: isFocused)
        .frame(maxWidth: maxWidth)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    onAddImage(data)
                }
                selectedPhoto = nil
            }
        }
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(images) { image in
                    ZStack(alignment: .topTrailing) {
                        ChatImageView(image: image)
                            .frame(width: 52, height: 52)
                            .clipShape(
                                RoundedRectangle(cornerRadius: 9, style: .continuous))

                        Button {
                            onRemoveImage(image.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(
                                    LAMColor.textPrimary,
                                    LAMColor.background.opacity(0.85)
                                )
                        }
                        .buttonStyle(.plain)
                        .offset(x: 5, y: -5)
                        .accessibilityLabel("Удалить изображение")
                    }
                    .padding(.top, 5)
                    .padding(.trailing, 5)
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var attachButton: some View {
        PhotosPicker(
            selection: $selectedPhoto,
            matching: .images,
            photoLibrary: .shared()
        ) {
            Image(systemName: "photo")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(
                    isGenerating ? LAMColor.textTertiary : LAMColor.textSecondary
                )
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isGenerating)
        .accessibilityLabel("Прикрепить изображение")
    }

    @ViewBuilder
    private var actionButton: some View {
        if isGenerating {
            Button {
                onStop()
            } label: {
                ZStack {
                    Circle()
                        .fill(LAMColor.signal)

                    if isStopping {
                        LAMActivityDots(
                            dotCount: 3,
                            diameter: 2.5,
                            spacing: 2.5,
                            active: true
                        )
                    } else {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(LAMColor.onSignal)
                            .frame(width: 10, height: 10)
                    }
                }
                .frame(width: 34, height: 34)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(isStopping)
            .accessibilityLabel("Остановить")
        } else {
            Button {
                onSend()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(
                        canSend ? LAMColor.onSignal : LAMColor.textTertiary
                    )
                    .frame(width: 34, height: 34)
                    .background(
                        Circle().fill(
                            canSend ? LAMColor.signal : LAMColor.surfaceMuted
                        )
                    )
                    .overlay(
                        Circle().strokeBorder(
                            canSend ? Color.clear : LAMColor.border,
                            lineWidth: 0.75
                        )
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .animation(.snappy(duration: 0.15), value: canSend)
            .accessibilityLabel("Отправить")
        }
    }
}
