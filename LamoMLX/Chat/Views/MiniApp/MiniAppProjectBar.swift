import SwiftUI

/// A compact folder strip for the open chat's virtual mini app. It stays above
/// the composer, so the app can be launched or its files opened without
/// scrolling back through a long answer. The badge is also the chat/code mode
/// switch once a project exists.
struct MiniAppProjectBar: View {
    let project: MiniAppProject
    let notice: ChatModel.AgentRunNotice?
    let agentMode: AgentMode
    let showsAgentModeSwitch: Bool
    let canChangeAgentMode: Bool
    /// True while `project` is a staging snapshot that has not been committed.
    let isStaged: Bool
    let onSetAgentMode: (AgentMode) -> Void
    let onOpenProject: () -> Void

    @State private var showsPreview = false
    @State private var previewPage = ""

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LAMColor.signal.opacity(0.14))

                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LAMColor.signal)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(String(localized: "Мини-приложение"))
                        .font(LAMFont.label(11.5))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)

                    modeBadge
                }

                Text(verbatim: project.fileList)
                    .font(LAMFont.mono(8.5))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let notice {
                    HStack(spacing: 3) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 7))

                        Text(noticeText(notice))
                            .font(LAMFont.micro(8))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(LAMColor.warning)
                }
            }

            Spacer(minLength: 8)

            Button(action: onOpenProject) {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 30, height: 28)
                    .background(Capsule().fill(LAMColor.surfaceMuted.opacity(0.7)))
                    .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
                    .contentShape(Capsule())
                    .iconHitTarget()
            }
            .buttonStyle(.plain)
            .disabled(isStaged)
            .opacity(isStaged ? 0.4 : 1)
            .help(String(localized: "Файлы проекта"))
            .accessibilityLabel(String(localized: "Файлы проекта"))

            Button {
                previewPage = project.page()
                showsPreview = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8, weight: .bold))

                    Text(String(localized: "Запустить"))
                        .font(LAMFont.micro(9.5))
                }
                .foregroundStyle(LAMColor.onSignal)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Capsule().fill(LAMColor.signal))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isStaged || !project.isRunnable)
            .opacity(isStaged || !project.isRunnable ? 0.4 : 1)
            .accessibilityLabel(String(localized: "Запустить мини-приложение"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(shape.fill(LAMColor.surface))
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.75))
        .accessibilityElement(children: .contain)
        .miniAppPreview(isPresented: $showsPreview, page: previewPage)
    }

    // MARK: - Mode

    @ViewBuilder
    private var modeBadge: some View {
        if showsAgentModeSwitch {
            Menu {
                Button {
                    onSetAgentMode(.chat)
                } label: {
                    modeMenuLabel(.chat)
                }

                Button {
                    onSetAgentMode(.code)
                } label: {
                    modeMenuLabel(.code)
                }
            } label: {
                HStack(spacing: 2) {
                    Text(modeTitle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 6, weight: .bold))
                }
                .font(LAMFont.micro(8))
                .tracking(0.35)
                .foregroundStyle(
                    canChangeAgentMode
                        ? LAMColor.accent : LAMColor.textTertiary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(LAMColor.accent.opacity(0.12)))
                .contentShape(Capsule())
            }
            .menuIndicator(.hidden)
            .disabled(!canChangeAgentMode)
            .accessibilityLabel(String(localized: "Режим агента"))
        } else {
            Text(String(localized: "Агент"))
                .font(LAMFont.micro(8))
                .tracking(0.35)
                .foregroundStyle(LAMColor.accent)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(LAMColor.accent.opacity(0.12)))
        }
    }

    private var modeTitle: String {
        agentMode == .chat ? String(localized: "Чат") : String(localized: "Агент")
    }

    private func modeMenuLabel(_ mode: AgentMode) -> some View {
        HStack {
            Label(
                mode == .chat
                    ? String(localized: "Чат") : String(localized: "Агент"),
                systemImage: mode == .chat
                    ? "bubble.left"
                    : "chevron.left.forwardslash.chevron.right")
            Spacer()
            if agentMode == mode {
                Image(systemName: "checkmark")
            }
        }
    }

    private func noticeText(_ notice: ChatModel.AgentRunNotice) -> String {
        switch notice {
        case .changesDiscarded:
            return String(localized: "Изменения не применены")
        case .conflicts(let paths):
            guard !paths.isEmpty else {
                return String(localized: "Конфликт")
            }
            return String(localized: "Файл изменён вручную")
                + ": " + paths.joined(separator: ", ")
        }
    }
}
