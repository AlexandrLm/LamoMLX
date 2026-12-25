import SwiftUI

/// Title, status and the actions that operate on the agent's project. The
/// header reads the workspace directly; navigation and dismissal stay with
/// the screen through the two callbacks.
struct AgentWorkspaceHeader: View {
    let workspace: AgentWorkspaceModel
    /// Off where the changes have a tab right below the header.
    var showsChangesButton = true
    let onOpenChanges: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            LAMIconTile(systemName: "sparkles", tint: LAMColor.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Мини-приложение"))
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)

                LAMStatusCaption(
                    text: statusText,
                    dot: workspace.isGenerating ? LAMColor.accent : LAMColor.textTertiary)
            }

            Spacer(minLength: 8)

            if workspace.canUndoAgentChanges {
                undoButton
            }

            if showsChangesButton, workspace.hasChangesToShow {
                changesButton
            }

            previewControl
            LAMCircleButton(
                systemName: "xmark", label: String(localized: "Закрыть"), action: onDone)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        // A bar: the largest text would leave no room for the title.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(LAMColor.background)
    }

    private var statusText: String {
        if workspace.isGenerating {
            return String(localized: "Выполняется")
        }
        if let summary = workspace.project?.summary, !summary.isEmpty {
            return summary
        }
        return String(localized: "Проект пуст")
    }

    private var showsConflicts: Bool {
        workspace.notice != nil || workspace.hasPendingEdits
    }

    private var undoButton: some View {
        LAMCircleButton(
            systemName: "arrow.uturn.backward",
            label: String(localized: "Отменить правки агента")
        ) {
            workspace.undoAgentChanges()
            onOpenChanges()
        }
        .disabled(workspace.isDirty)
    }

    private var changesButton: some View {
        Button {
            onOpenChanges()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: showsConflicts ? "exclamationmark.triangle" : "plus.forwardslash.minus")
                    .font(LAMFont.icon(.small))

                if !workspace.changes.isEmpty {
                    Text(verbatim: "\(workspace.changes.count)")
                        .font(LAMFont.badge)
                        .monospacedDigit()
                }
            }
            .foregroundStyle(showsConflicts ? LAMColor.warning : LAMColor.textSecondary)
            .frame(minWidth: 16)
            .frame(height: 36)
            .padding(.horizontal, 10)
            .lamSurface(Capsule(), fill: LAMColor.surfaceMuted)
            .contentShape(Capsule())
        }
        .buttonStyle(.lamIcon)
        .help(String(localized: "Изменения"))
        .accessibilityLabel(String(localized: "Изменения"))
    }

    private var previewControl: some View {
        ViewThatFits(in: .horizontal) {
            Button { workspace.showPreview() } label: {
                Label(String(localized: "Запустить"), systemImage: "play.fill")
                    .fixedSize()
            }

            Button { workspace.showPreview() } label: {
                Image(systemName: "play.fill")
            }
        }
        .buttonStyle(LAMPrimaryButtonStyle(size: .compact))
        .disabled(workspace.project?.isRunnable != true)
        .help(String(localized: "Запустить мини-приложение"))
        .accessibilityLabel(String(localized: "Запустить мини-приложение"))
    }
}
