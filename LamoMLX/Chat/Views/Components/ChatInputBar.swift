import SwiftUI

/// The floating message composer. It owns no chat state; the parent supplies
/// the draft binding and the actions.
struct ChatInputBar: View {
    @Binding var draft: String
    @FocusState.Binding var isFocused: Bool
    let isGenerating: Bool
    let isStopping: Bool
    let canSend: Bool
    let maxWidth: CGFloat
    let onSend: () -> Void
    let onStop: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField("Сообщение", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1 ... 6)
                .focused($isFocused)
                .submitLabel(.send)
                .onSubmit(onSend)
                .padding(.leading, 18)
                .padding(.trailing, 4)
                .padding(.vertical, 12)

            actionButton
                .padding(.trailing, 7)
                .padding(.bottom, 7)
        }
        .glassEffect(.regular, in: Capsule())
        .frame(maxWidth: maxWidth)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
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
