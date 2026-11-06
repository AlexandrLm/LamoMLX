import SwiftUI

/// Summary of the last completed agent turn: line counts, new files and
/// conflicts with manual edits.
struct AgentChangesView: View {
    let changes: [AgentFileChange]
    let notice: ChatModel.AgentRunNotice?
    var onOpen: ((String) -> Void)? = nil

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 9) {
                if notice == .changesDiscarded {
                    discardedBanner
                }

                if changes.isEmpty {
                    emptyState
                } else {
                    ForEach(changes) { change in
                        row(change)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(LAMColor.background)
    }

    private var discardedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LAMColor.warning)

            Text(String(localized: "Изменения не применены"))
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LAMColor.warning.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(LAMColor.warning.opacity(0.25), lineWidth: 0.75)
        )
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(LAMColor.textTertiary)

            Text(String(localized: "Изменений нет"))
                .font(LAMFont.label(12))
                .foregroundStyle(LAMColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
    }

    @ViewBuilder
    private func row(_ change: AgentFileChange) -> some View {
        if let onOpen {
            Button {
                onOpen(change.path)
            } label: {
                rowContent(change)
            }
            .buttonStyle(.plain)
        } else {
            rowContent(change)
        }
    }

    private func rowContent(_ change: AgentFileChange) -> some View {
        HStack(spacing: 9) {
            iconTile(change)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: change.path)
                    .font(LAMFont.mono(10.5))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if change.status == .conflict {
                    Text(String(localized: "Файл изменён вручную"))
                        .font(LAMFont.micro(8.5))
                        .foregroundStyle(LAMColor.warning)
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                Text(verbatim: "+\(change.addedLines)")
                    .foregroundStyle(LAMColor.accent)

                Text(verbatim: "−\(change.removedLines)")
                    .foregroundStyle(LAMColor.danger)
            }
            .font(LAMFont.micro(9))
            .monospacedDigit()

            statusBadge(change.status)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LAMColor.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    change.status == .conflict
                        ? LAMColor.warning.opacity(0.35)
                        : LAMColor.border,
                    lineWidth: 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func iconTile(_ change: AgentFileChange) -> some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(tileColor(change.status).opacity(0.12))
            .frame(width: 28, height: 28)
            .overlay {
                Image(systemName: symbol(change.status))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tileColor(change.status))
            }
    }

    private func statusBadge(_ status: AgentFileChange.Status) -> some View {
        Text(label(status))
            .font(LAMFont.micro(7.5))
            .foregroundStyle(badgeColor(status))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(badgeColor(status).opacity(0.12))
            )
    }

    private func label(_ status: AgentFileChange.Status) -> String {
        switch status {
        case .added: return String(localized: "Новый файл")
        case .modified: return String(localized: "Изменён")
        case .conflict: return String(localized: "Конфликт")
        }
    }

    private func symbol(_ status: AgentFileChange.Status) -> String {
        switch status {
        case .added: return "plus"
        case .modified: return "pencil"
        case .conflict: return "exclamationmark"
        }
    }

    private func tileColor(_ status: AgentFileChange.Status) -> Color {
        switch status {
        case .added: return LAMColor.accent
        case .modified: return LAMColor.textSecondary
        case .conflict: return LAMColor.warning
        }
    }

    private func badgeColor(_ status: AgentFileChange.Status) -> Color {
        switch status {
        case .added: return LAMColor.accent
        case .modified: return LAMColor.textSecondary
        case .conflict: return LAMColor.warning
        }
    }
}
