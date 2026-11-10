import SwiftUI

/// Title, status and the actions that operate on the agent's project. The
/// header reads the workspace directly; navigation and dismissal stay with
/// the screen through the two callbacks.
struct AgentWorkspaceHeader: View {
    let workspace: AgentWorkspaceModel
    let onOpenChanges: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            headerMark

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(String(localized: "Мини-приложение"))
                        .font(LAMFont.label(12.5))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)

                    LAMTag(text: String(localized: "Агент"))
                }

                LAMStatusCaption(
                    text: statusText,
                    isActive: workspace.isGenerating)
            }

            Spacer(minLength: 8)

            if workspace.canUndoAgentChanges {
                undoButton
            }

            if workspace.hasChangesToShow {
                changesButton
            }

            previewControl
            doneButton
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(LAMColor.surface)
    }

    private var headerMark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                .fill(LAMColor.signal.opacity(0.16))

            RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                .strokeBorder(LAMColor.accent.opacity(0.28), lineWidth: 0.75)

            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LAMColor.accent)
        }
        .frame(width: 30, height: 30)
    }

    private var statusText: String {
        if workspace.isGenerating {
            return String(localized: "выполняется")
        }
        if let summary = workspace.project?.summary, !summary.isEmpty {
            return summary
        }
        return String(localized: "Проект пуст")
    }

    private var showsConflicts: Bool {
        if let notice = workspace.notice, case .conflicts(let paths) = notice {
            return !paths.isEmpty
        }
        return false
    }

    private var undoButton: some View {
        Button {
            workspace.undoAgentChanges()
            onOpenChanges()
        } label: {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 30, height: 30)
                .background(Capsule().fill(LAMColor.surfaceMuted.opacity(0.7)))
                .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
                .contentShape(Capsule())
                .iconHitTarget()
        }
        .buttonStyle(.plain)
        .disabled(workspace.isDirty)
        .opacity(workspace.isDirty ? 0.4 : 1)
        .help(String(localized: "Отменить правки агента"))
        .accessibilityLabel(String(localized: "Отменить правки агента"))
    }

    private var changesButton: some View {
        Button {
            onOpenChanges()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: showsConflicts ? "exclamationmark.triangle" : "plus.forwardslash.minus")
                    .font(.system(size: 10, weight: .medium))

                if !workspace.changes.isEmpty {
                    Text(verbatim: "\(workspace.changes.count)")
                        .font(LAMFont.micro(9))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(showsConflicts ? LAMColor.warning : LAMColor.textSecondary)
            .frame(height: 30)
            .padding(.horizontal, 8)
            .background(Capsule().fill(LAMColor.surfaceMuted.opacity(0.7)))
            .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
            .contentShape(Capsule())
            .iconHitTarget()
        }
        .buttonStyle(.plain)
        .help(String(localized: "Изменения"))
        .accessibilityLabel(String(localized: "Изменения"))
    }

    private var previewControl: some View {
        ViewThatFits(in: .horizontal) {
            Button {
                workspace.showPreview()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8, weight: .bold))

                    Text(String(localized: "Запустить"))
                        .font(LAMFont.micro(9.5))
                }
                .foregroundStyle(LAMColor.onSignal)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Capsule().fill(LAMColor.signal))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Запустить мини-приложение"))

            Button {
                workspace.showPreview()
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(LAMColor.onSignal)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(LAMColor.signal))
                    .contentShape(Circle())
                    .iconHitTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Запустить мини-приложение"))
        }
        .disabled(workspace.project?.isRunnable != true)
        .opacity(workspace.project?.isRunnable == true ? 1 : 0.4)
    }

    private var doneButton: some View {
        Button(String(localized: "Готово"), action: onDone)
            .buttonStyle(LAMSecondaryButtonStyle(compact: true))
    }
}
