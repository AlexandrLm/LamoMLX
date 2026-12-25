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
        RoundedRectangle(cornerRadius: LAMRadius.bubble, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 10) {
            LAMIconTile(systemName: "sparkles", tint: LAMColor.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Мини-приложение"))
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                HStack(spacing: 6) {
                    modeBadge
                    // Only where there is room, as in the Mac window.
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: project.fileList)
                            .font(LAMFont.caption)
                            .foregroundStyle(LAMColor.textTertiary)
                            .lineLimit(1)
                        Color.clear.frame(width: 0, height: 0)
                    }
                }

                if let notice {
                    LAMBanner(role: .warning, message: noticeText(notice), style: .inline)
                }
            }

            Spacer(minLength: 8)

            LAMCircleButton(
                systemName: "folder", label: String(localized: "Файлы проекта"),
                action: onOpenProject
            )
            .disabled(isStaged)

            Button {
                previewPage = project.page()
                showsPreview = true
            } label: {
                Label(String(localized: "Запустить"), systemImage: "play.fill")
                    .labelStyle(.iconOnly)
            }
            .help(String(localized: "Запустить мини-приложение"))
            .buttonStyle(LAMPrimaryButtonStyle(size: .compact))
            .disabled(isStaged || !project.isRunnable)
            .accessibilityLabel(String(localized: "Запустить мини-приложение"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .floatingGlass(in: shape)
        // It floats over the conversation, so it may not take half of it.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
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
                        .font(LAMFont.icon(.tiny, .bold))
                }
                .lamCaption()
                .foregroundStyle(
                    canChangeAgentMode
                        ? LAMColor.accent : LAMColor.textTertiary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(LAMColor.wash(LAMColor.accent)))
                .contentShape(Capsule())
            }
            .menuIndicator(.hidden)
            .disabled(!canChangeAgentMode)
            .accessibilityLabel(String(localized: "Режим агента"))
        } else {
            LAMBadge.active(String(localized: "Агент"))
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
