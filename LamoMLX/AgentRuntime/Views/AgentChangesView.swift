import SwiftUI

/// The last agent turn file by file. A row opens the lines that changed; while
/// the edits wait for a decision, the decision is made here as well.
struct AgentChangesView: View {
    let workspace: AgentWorkspaceModel
    var onOpen: (String) -> Void

    private let shape = RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)

    private var changes: [AgentFileChange] { workspace.changes }

    var body: some View {
        VStack(spacing: 0) {
            AgentSectionHeader(
                title: String(localized: "Изменения"),
                count: changes.isEmpty ? nil : changes.count
            ) {
                AgentLineCounts(
                    added: changes.reduce(0) { $0 + $1.addedLines },
                    removed: changes.reduce(0) { $0 + $1.removedLines })
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if workspace.hasPendingEdits {
                        pendingBanner
                    }
                    if let notice = workspace.notice {
                        LAMBanner(role: .warning, message: notice.text)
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

    private var pendingBanner: some View {
        LAMBannerShell(role: .warning) {
            VStack(alignment: .leading, spacing: 10) {
                Text(String(localized: "Агент не закончил, и правки ещё не в проекте."))
                    .font(LAMFont.note)
                    .foregroundStyle(LAMColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button(String(localized: "Применить")) { workspace.applyPending() }
                        .buttonStyle(LAMPrimaryButtonStyle(size: .compact))
                    Button(String(localized: "Отбросить")) { workspace.discardPending() }
                        .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
                }
                .disabled(!workspace.canDecide)
            }
        }
    }

    // MARK: - Rows

    private func row(_ change: AgentFileChange) -> some View {
        let isExpanded = workspace.expandedChange == change.path
        let lines = isExpanded ? workspace.diff(of: change.path) : []

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withLAMAnimation(LAMMotion.move) { workspace.toggleChange(change.path) }
            } label: {
                HStack(spacing: 10) {
                    AgentFileChangeRow(change: change)
                    LAMDisclosureIndicator(isExpanded: isExpanded)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                LAMDivider()
                if lines.isEmpty {
                    Text(String(localized: "Строки этих правок уже не хранятся."))
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textTertiary)
                        .padding(12)
                } else {
                    AgentDiffLines(lines: lines)
                }
                if workspace.project?.file(named: change.path) != nil {
                    LAMDivider()
                    Button(String(localized: "Открыть файл")) { onOpen(change.path) }
                        .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
                        .padding(12)
                }
            }
        }
        .lamSurface(
            shape, fill: LAMColor.surface,
            border: change.status == .conflict
                ? LAMColor.wash(LAMColor.warning, 0.3) : LAMColor.border)
        .clipShape(shape)
    }
}

/// Added and removed lines with a little of what surrounds them.
struct AgentDiffLines: View {
    let lines: [AgentLineDiff.Line]

    private static let limit = 400
    @ScaledMetric(relativeTo: .footnote) private var digitWidth: CGFloat = 8.5
    @State private var visibleWidth: CGFloat = 0

    private var numberWidth: CGFloat {
        CGFloat(String(lines.compactMap(\.number).max() ?? 0).count) * digitWidth + 4
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines.prefix(Self.limit)) { line in
                    row(line)
                }
            }
            .padding(.vertical, 6)
            // The color of a line goes on to the edge of the card.
            .frame(minWidth: visibleWidth, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { visibleWidth = $0 }
        .scrollBounceBehavior(.basedOnSize)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func row(_ line: AgentLineDiff.Line) -> some View {
        if case .gap(let count) = line.kind {
            Text("··· строк без изменений: \(count)")
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textTertiary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
        } else {
            HStack(alignment: .top, spacing: 8) {
                Text(verbatim: line.number.map(String.init) ?? "")
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(width: numberWidth, alignment: .trailing)
                    .accessibilityHidden(true)
                Text(verbatim: sign(line.kind))
                    .foregroundStyle(tint(line.kind))
                    .fixedSize()
                Text(verbatim: line.text.isEmpty ? " " : line.text)
                    .foregroundStyle(
                        line.kind == .same ? LAMColor.textSecondary : LAMColor.textPrimary)
                    .fixedSize()
            }
            .font(LAMFont.code)
            .padding(.horizontal, 12)
            .padding(.vertical, 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(line.kind == .same ? .clear : LAMColor.wash(tint(line.kind), 0.12))
        }
    }

    private func sign(_ kind: AgentLineDiff.Line.Kind) -> String {
        switch kind {
        case .added: "+"
        case .removed: "−"
        case .same, .gap: " "
        }
    }

    private func tint(_ kind: AgentLineDiff.Line.Kind) -> Color {
        switch kind {
        case .added: LAMColor.accent
        case .removed: LAMColor.danger
        case .same, .gap: LAMColor.textTertiary
        }
    }
}

extension ChatModel.AgentRunNotice {
    var text: String {
        switch self {
        case .conflicts(let paths):
            String(
                localized:
                    "Вы правили эти файлы, пока работал агент, поэтому осталась ваша версия: \(paths.joined(separator: ", "))"
            )
        case .editsKept(let paths):
            String(
                localized:
                    "Эти файлы вы меняли после агента, они остались как есть: \(paths.joined(separator: ", "))"
            )
        case .sampleLeft:
            String(
                localized:
                    "Получилась только заготовка: под вашу просьбу модель её не переделала. Напишите, какие поля и кнопки нужны, или выберите модель побольше."
            )
        }
    }
}
