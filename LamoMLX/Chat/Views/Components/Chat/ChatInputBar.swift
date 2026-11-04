import PhotosUI
import SwiftUI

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

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var sendTick = 0
    @Namespace private var glassNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let control: CGFloat = 44
    private let maxAttachments = 4

    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.composer, style: .continuous)
    }

    private var placeholder: String {
        canAttachImages ? String(localized: "Сообщение или изображение") : String(localized: "Сообщение")
    }

    private var isActive: Bool { isGenerating || canSend }

    // MARK: - Body

    var body: some View {
        GlassGroup(spacing: 12) {
            HStack(alignment: .bottom, spacing: 8) {
                if canAttachImages {
                    attachButton
                        .glassID("attach", in: glassNamespace)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }

                field
                    .glassID("field", in: glassNamespace)

                actionButton
                    .glassID("action", in: glassNamespace)
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: canAttachImages)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: images.count)
        .animation(.easeOut(duration: 0.22), value: isFocused)
        .animation(.easeOut(duration: 0.3), value: isGenerating)
        .frame(maxWidth: maxWidth)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: images.count)
        .sensoryFeedback(.impact(weight: .medium), trigger: sendTick)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: isGenerating)
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        onAddImage(data)
                    }
                }
                pickerItems = []
            }
        }
    }

    // MARK: - Field

    private var field: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !images.isEmpty {
                attachments
                    .transition(.move(edge: .bottom).combined(with: .opacity))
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

    private var attachments: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(images) { image in
                    thumbnail(image)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 2)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func thumbnail(_ image: ChatImage) -> some View {
        ChatImageView(image: image)
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
            )
            .overlay(alignment: .topTrailing) {
                Button {
                    onRemoveImage(image.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 19, height: 19)
                        .background(.black.opacity(0.55), in: Circle())
                        .background(.ultraThinMaterial, in: Circle())
                        .frame(width: 32, height: 32) // зона нажатия
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(String(localized: "Удалить изображение"))
            }
    }

    // MARK: - Buttons

    private var attachButton: some View {
        PhotosPicker(
            selection: $pickerItems,
            maxSelectionCount: maxAttachments,
            matching: .images,
            photoLibrary: .shared()
        ) {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(
                    isGenerating ? LAMColor.textTertiary : LAMColor.textPrimary
                )
                .frame(width: control, height: control)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassSurface(in: Circle(), interactive: true)
        .disabled(isGenerating || images.count >= maxAttachments)
        .accessibilityLabel(String(localized: "Прикрепить изображение"))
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
                        .foregroundStyle(isActive ? LAMColor.onSignal : LAMColor.textTertiary)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: control, height: control)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassSurface(
            in: Circle(),
            tint: isActive ? LAMColor.signal : nil,
            interactive: true
        )
        .scaleEffect(isActive ? 1 : 0.92)
        .disabled(isGenerating ? isStopping : !canSend)
        .animation(.spring(response: 0.3, dampingFraction: 0.72), value: isActive)
        .animation(.snappy(duration: 0.2), value: isStopping)
        .accessibilityLabel(isGenerating ? String(localized: "Остановить") : String(localized: "Отправить"))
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

// MARK: - Нажатие

private struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}