import SwiftUI

/// Summary of the last completed agent turn: line counts, new files and
/// conflicts with manual edits.
struct AgentChangesView: View {
    let changes: [AgentFileChange]
    let notice: ChatModel.AgentRunNotice?
    var onOpen: ((String) -> Void)? = nil

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
    }

    private var addedLines: Int {
        changes.reduce(0) { $0 + $1.addedLines }
    }

    private var removedLines: Int {
        changes.reduce(0) { $0 + $1.removedLines }
    }

    var body: some View {
        VStack(spacing: 0) {
            AgentSectionHeader(
                title: String(localized: "Изменения"),
                count: changes.isEmpty ? nil : changes.count
            ) {
                diffTotals
                    .opacity(changes.isEmpty ? 0 : 1)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if notice == .changesDiscarded {
                        discardedBanner
                    }

                    if changes.isEmpty {
                        AgentEmptyPane(
                            icon: "checkmark.circle",
                            title: String(localized: "Изменений нет"))
                            .padding(.top, 12)
                    } else {
                        ForEach(changes) { change in
                            row(change)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(LAMColor.background)
    }

    // MARK: - Header

    private var diffTotals: some View {
        HStack(spacing: 6) {
            Text(verbatim: "+\(addedLines)")
                .foregroundStyle(LAMColor.accent)

            Text(verbatim: "−\(removedLines)")
                .foregroundStyle(LAMColor.danger)
        }
        .font(LAMFont.data(9.5))
        .monospacedDigit()
        .accessibilityHidden(true)
    }

    private var discardedBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LAMColor.warning)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                        .fill(LAMColor.warning.opacity(0.12))
                )

            Text(String(localized: "Изменения не применены"))
                .font(LAMFont.label(11.5))
                .foregroundStyle(LAMColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                .fill(LAMColor.warning.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                .strokeBorder(LAMColor.warning.opacity(0.25), lineWidth: 0.75)
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Rows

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
        HStack(spacing: 10) {
            iconTile(change)

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: change.path)
                    .font(LAMFont.mono(10.5))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if change.status == .conflict {
                    Text(String(localized: "Файл изменён вручную"))
                        .font(LAMFont.micro(8.5))
                        .foregroundStyle(LAMColor.warning)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                Text(verbatim: "+\(change.addedLines)")
                    .foregroundStyle(LAMColor.accent)

                Text(verbatim: "−\(change.removedLines)")
                    .foregroundStyle(LAMColor.danger)
            }
            .font(LAMFont.data(9.5))
            .monospacedDigit()

            statusBadge(change.status)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(shape.fill(LAMColor.surface))
        .overlay(
            shape.strokeBorder(
                change.status == .conflict
                    ? LAMColor.warning.opacity(0.35)
                    : LAMColor.border,
                lineWidth: 0.75)
        )
        .contentShape(shape)
    }

    private func iconTile(_ change: AgentFileChange) -> some View {
        RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
            .fill(tileColor(change.status).opacity(0.12))
            .frame(width: 30, height: 30)
            .overlay {
                Image(systemName: symbol(change.status))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tileColor(change.status))
            }
    }

    private func statusBadge(_ status: AgentFileChange.Status) -> some View {
        Text(label(status))
            .font(LAMFont.micro(7.5))
            .tracking(0.4)
            .foregroundStyle(badgeColor(status))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(badgeColor(status).opacity(0.10)))
            .overlay(
                Capsule().strokeBorder(
                    badgeColor(status).opacity(0.30),
                    lineWidth: 0.75)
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
