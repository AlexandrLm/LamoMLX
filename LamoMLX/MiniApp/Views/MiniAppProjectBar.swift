import SwiftUI

/// The mini app of the open chat, above the composer: what it is called, what
/// is happening to it, and the way to start it or look at its files without
/// scrolling back through the answers.
struct MiniAppProjectBar: View {
    let model: ChatModel
    let project: MiniAppProject
    let onOpenProject: () -> Void

    @State private var showsPreview = false
    @State private var previewPage = ""

    private let shape = RoundedRectangle(cornerRadius: LAMRadius.bubble, style: .continuous)

    /// A first answer is still streaming; there is nothing to open yet.
    private var isStaged: Bool { model.miniAppProject == nil }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpenProject) {
                HStack(spacing: 12) {
                    DotMatrixIcon(name: .app, dotSize: 1.9, spacing: 0.7, color: LAMColor.accent)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: project.title ?? String(localized: "Мини-приложение"))
                            .font(LAMFont.rowTitle)
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)
                        MiniAppStatusCaption(model: model, project: project)
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isStaged)
            .accessibilityHint(String(localized: "Файлы проекта"))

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
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .floatingGlass(in: shape)
        // It floats over the conversation, so it may not take half of it.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .miniAppPreview(
            isPresented: $showsPreview, page: previewPage,
            onFix: model.canAskToFix ? { model.askToFix($0) } : nil)
    }
}

/// The second line of the bar. A view of its own: while the agent works it
/// reads the streaming message, and the bar must not redraw with every token.
private struct MiniAppStatusCaption: View {
    let model: ChatModel
    let project: MiniAppProject

    private var step: ToolActivity? {
        guard model.isGenerating, model.agentMode == .code else { return nil }
        return model.messages.last?.toolActivities.last
    }

    var body: some View {
        Group {
            if let step {
                Text(verbatim: step.detail.isEmpty ? step.title : "\(step.title) · \(step.detail)")
                    .foregroundStyle(LAMColor.accent)
                    .shimmering(active: true)
            } else if model.agentPending != nil, !model.isGenerating {
                Text(String(localized: "Правки ждут решения"))
                    .foregroundStyle(LAMColor.warning)
            } else if model.agentRunNotice != nil {
                Text(String(localized: "Осталась ваша версия файлов"))
                    .foregroundStyle(LAMColor.warning)
            } else {
                Text(verbatim: project.fileList)
                    .foregroundStyle(LAMColor.textSecondary)
            }
        }
        .font(LAMFont.caption)
        .lineLimit(1)
        .truncationMode(.tail)
    }
}
