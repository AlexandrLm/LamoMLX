import SwiftUI

/// The mark, the state of the model and the way out. A view of its own: the
/// state changes with every percent of a download, the list below does not
/// care.
struct SidebarHeader: View {
    let model: ChatModel
    let onClose: () -> Void

    var body: some View {
        let phase = ModelPhaseStyle(phase: model.phase, isGenerating: model.isGenerating)

        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 10) {
                LAMWordmark(dotSize: 3.1, spacing: 2.6, isLive: model.isGenerating)
                LAMStatusCaption(text: phase.label, dot: phase.statusDot)
            }

            Spacer(minLength: 8)

            Button(action: onClose) {
                Image(systemName: closeIcon)
                    .font(LAMFont.icon(.regular, .semibold))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .floatingGlass(in: Circle(), interactive: true)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(String(localized: "Закрыть меню"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }

    private var closeIcon: String {
        #if os(iOS)
            "xmark"
        #else
            "sidebar.left"
        #endif
    }
}

/// Settings on the left, the green new-chat button on the right.
struct SidebarActions: View {
    let model: ChatModel
    let onOpenSettings: () -> Void
    let onNewChat: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                settingsButton
                newChatButton
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var settingsButton: some View {
        Button(action: onOpenSettings) {
            Image(systemName: "gearshape")
                .font(LAMFont.icon(.large, .regular))
                .foregroundStyle(LAMColor.textPrimary)
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .floatingGlass(in: Circle(), interactive: true)
        .accessibilityLabel(String(localized: "Настройки"))
    }

    private var newChatButton: some View {
        Button(action: onNewChat) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil")
                    .font(LAMFont.icon(.medium, .semibold))

                Text("Новый чат")
                    .font(LAMFont.rowTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .foregroundStyle(LAMColor.onSignal)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .floatingGlass(in: Capsule(), tint: LAMColor.signal, interactive: true)
        .disabled(model.isBusy)
        .opacity(model.isBusy ? 0.4 : 1)
        .lamAnimation(LAMMotion.fade, value: model.isBusy)
        .accessibilityLabel(String(localized: "Новый чат"))
    }
}
