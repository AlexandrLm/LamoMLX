import SwiftUI

/// What the card under an answer needs to know about the agent's files.
struct AgentCardState: Equatable {
    enum Status: Equatable {
        /// In the project already.
        case applied(canUndo: Bool)
        /// The turn did not finish: the person decides.
        case pending(AgentPendingEdits.Reason, canContinue: Bool)
    }

    let status: Status
    let changes: [AgentFileChange]
    var isLocked = false
}

enum AgentCardAction {
    case open(path: String)
    case undo
    case apply
    case discard
    case resume
}

/// The files an answer changed: names, line counts and what can be done next.
struct AgentChangesCard: View {
    let state: AgentCardState
    let onAction: (AgentCardAction) -> Void

    private static let visibleFiles = 5
    private let shape = RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)

    private var isPending: Bool {
        if case .pending = state.status { true } else { false }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            VStack(spacing: 0) {
                ForEach(state.changes.prefix(Self.visibleFiles)) { change in
                    Button {
                        onAction(.open(path: change.path))
                    } label: {
                        AgentFileChangeRow(change: change)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if state.changes.count > Self.visibleFiles {
                    Text("Ещё файлов: \(state.changes.count - Self.visibleFiles)")
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
            }

            if case .pending(_, let canContinue) = state.status {
                pendingActions(canContinue: canContinue)
            }
        }
        .padding(14)
        .lamSurface(
            shape, fill: LAMColor.surface,
            border: isPending ? LAMColor.wash(LAMColor.warning, 0.35) : LAMColor.border)
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        LAMAdaptiveStack {
            DotMatrixIcon(
                name: .code, dotSize: 1.8, spacing: 0.7,
                color: isPending ? LAMColor.warning : LAMColor.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)

            if case .applied(canUndo: true) = state.status {
                Button(String(localized: "Отменить")) { onAction(.undo) }
                    .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
                    .disabled(state.isLocked)
                    .accessibilityLabel(String(localized: "Отменить правки агента"))
            }
        }
    }

    private var title: String {
        if isPending { return String(localized: "Правки не применены") }
        return state.changes.allSatisfy { $0.status == .added }
            ? String(localized: "Создано файлов: \(state.changes.count)")
            : String(localized: "Изменено файлов: \(state.changes.count)")
    }

    private var subtitle: String? {
        guard case .pending(let reason, _) = state.status else { return nil }
        return switch reason {
        case .stopped: String(localized: "Агент остановлен, не закончив работу")
        case .failed: String(localized: "Агент прервался из-за ошибки")
        case .broken: String(localized: "Приложение с ними пока не заработает")
        }
    }

    // MARK: - Actions

    private func pendingActions(canContinue: Bool) -> some View {
        LAMAdaptiveStack(spacing: 8) {
            if canContinue {
                Button(String(localized: "Продолжить")) { onAction(.resume) }
                    .buttonStyle(LAMPrimaryButtonStyle(size: .compact))
            }
            Button(String(localized: "Применить")) { onAction(.apply) }
                .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
            Button(String(localized: "Отбросить")) { onAction(.discard) }
                .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
        }
        .disabled(state.isLocked)
    }
}

/// One changed file: what happened to it and how many lines moved.
struct AgentFileChangeRow: View {
    let change: AgentFileChange

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: change.status.symbol)
                .font(LAMFont.icon(.small, .bold))
                .foregroundStyle(change.status.tint)
                .frame(width: 16)

            Text(verbatim: change.path)
                .font(LAMFont.data)
                .foregroundStyle(LAMColor.textPrimary)
                .strikethrough(change.status == .deleted, color: LAMColor.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 6)

            AgentLineCounts(added: change.addedLines, removed: change.removedLines)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(change.status.title)
    }
}

/// `+12 −3`; a zero says nothing and is left out.
struct AgentLineCounts: View {
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: 6) {
            if added > 0 {
                Text(verbatim: "+\(added)").foregroundStyle(LAMColor.accent)
            }
            if removed > 0 {
                Text(verbatim: "−\(removed)").foregroundStyle(LAMColor.danger)
            }
        }
        .font(LAMFont.badge)
        .monospacedDigit()
        .fixedSize()
    }
}

extension AgentFileChange.Status {
    var title: String {
        switch self {
        case .added: String(localized: "Новый файл")
        case .modified: String(localized: "Изменён")
        case .deleted: String(localized: "Удалён")
        case .conflict: String(localized: "Файл изменён вручную")
        }
    }

    var symbol: String {
        switch self {
        case .added: "plus"
        case .modified: "pencil"
        case .deleted: "minus"
        case .conflict: "exclamationmark"
        }
    }

    var tint: Color {
        switch self {
        case .added: LAMColor.accent
        case .modified: LAMColor.textSecondary
        case .deleted: LAMColor.danger
        case .conflict: LAMColor.warning
        }
    }
}
