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
                .lineLimit(1 ... 6)
                .focused($isFocused)
                .submitLabel(.send)
                .onSubmit(onSend)
                .padding(.leading, canAttachImages ? 4 : 18)
                .padding(.trailing, 4)
                .padding(.vertical, 12)

                actionButton
                    .padding(.trailing, 7)
                    .padding(.bottom, 7)
            }
        }
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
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
                            .frame(width: 56, height: 56)
                            .clipShape(
                                RoundedRectangle(cornerRadius: 10, style: .continuous))

                        Button {
                            onRemoveImage(image.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.black.opacity(0.55))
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
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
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
                        .fill(.fill.quaternary)

                    if isStopping {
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
            .disabled(isStopping)
            .accessibilityLabel("Остановить")
        } else {
            Button {
                onSend()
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
}
