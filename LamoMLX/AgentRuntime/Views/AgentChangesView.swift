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
                        EmptyStateCard(
                            icon: "checkmark.circle",
                            title: String(localized: "Изменений нет"),
                            message: String(localized: "Агент ещё не менял файлы проекта."),
                            size: .compact)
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
        .font(LAMFont.micro)
        .monospacedDigit()
        .accessibilityHidden(true)
    }

    private var discardedBanner: some View {
        LAMBanner(
            role: .warning,
            message: String(localized: "Изменения не применены")
        )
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
            LAMIconTile(systemName: symbol(change.status), side: 28, tint: tileColor(change.status))

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: change.path)
                    .font(LAMFont.data)
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(label(change.status))
                    .font(LAMFont.note)
                    .foregroundStyle(tileColor(change.status))
                    .lineLimit(2)
            }

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                Text(verbatim: "+\(change.addedLines)")
                    .foregroundStyle(LAMColor.accent)

                Text(verbatim: "−\(change.removedLines)")
                    .foregroundStyle(LAMColor.danger)
            }
            .font(LAMFont.micro)
            .monospacedDigit()
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .lamSurface(
            shape, fill: LAMColor.surface,
            border: change.status == .conflict
                ? LAMColor.wash(LAMColor.warning, 0.3) : LAMColor.border)
        .contentShape(shape)
    }

    private func label(_ status: AgentFileChange.Status) -> String {
        switch status {
        case .added: return String(localized: "Новый файл")
        case .modified: return String(localized: "Изменён")
        case .conflict: return String(localized: "Файл изменён вручную")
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
}
