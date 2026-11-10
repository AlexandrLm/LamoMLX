import SwiftUI

/// One quantization inside a model family card. Two lines are enough: the
/// precision and its badges, then the note with memory cost. The action stays
/// on the trailing edge, so rows line up as a comparison table.
struct ModelRow: View {
    let variant: ModelVariant
    let state: ModelLibrary.ModelState
    let isSelected: Bool
    let isSelectionEnabled: Bool
    let canDelete: Bool
    let canDownload: Bool
    let onSelect: () -> Void
    let onDownload: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                selectionButton
                action
            }

            if case .downloading(let progress) = state {
                LAMProgressBar(value: progress)
                    .padding(.leading, 25)
                    .padding(.trailing, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? LAMColor.accent.opacity(0.06) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isSelected ? LAMColor.accent.opacity(0.34) : LAMColor.border,
                    lineWidth: 0.75
                )
        )
        .contextMenu {
            contextItems
        }
    }

    // MARK: - Selectable content

    private var selectionButton: some View {
        Button {
            if isSelectionEnabled {
                onSelect()
            }
        } label: {
            HStack(alignment: .center, spacing: 9) {
                indicator

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(variant.shortTitle)
                            .font(.system(.footnote, weight: .semibold))
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)

                        badges

                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 5) {
                        Text(variant.note)
                            .foregroundStyle(LAMColor.textSecondary)

                        Text("·")
                            .foregroundStyle(LAMColor.textTertiary)

                        Text("\(variant.approximateSize) · \(variant.bits)-bit")
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    .font(.system(.caption2, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }

                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isSelectionEnabled)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            String(
                localized:
                    "\(variant.title), \(variant.approximateSize), \(accessibilityState)"
            )
        )
        .accessibilityHint(
            isSelectionEnabled
                ? String(localized: "Выбрать эту модель")
                : String(localized: "Действие сейчас недоступно")
        )
    }

    @ViewBuilder
    private var indicator: some View {
        if isSelected {
            ZStack {
                Circle()
                    .fill(LAMColor.signal)

                Circle()
                    .fill(LAMColor.onSignal)
                    .frame(width: 5, height: 5)
            }
            .frame(width: 16, height: 16)
        } else if isDownloaded {
            Circle()
                .strokeBorder(LAMColor.borderStrong, lineWidth: 1)
                .frame(width: 16, height: 16)
        } else {
            Circle()
                .strokeBorder(
                    LAMColor.border,
                    style: StrokeStyle(lineWidth: 1, dash: [2.5, 2.5])
                )
                .frame(width: 16, height: 16)
        }
    }

    // MARK: - Badges

    @ViewBuilder
    private var badges: some View {
        if variant.isRecommended {
            HStack(spacing: 3) {
                Circle()
                    .fill(LAMColor.accent)
                    .frame(width: 3.5, height: 3.5)

                Text(String(localized: "Рекомендуем"))
                    .font(LAMFont.micro(8))
                    .tracking(0.3)
            }
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
            .fixedSize()
        }

        if variant.isHeavy {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(LAMColor.warning)
                .help(String(localized: "Много памяти"))
                .accessibilityLabel(String(localized: "Много памяти"))
        }
    }

    // MARK: - Action

    @ViewBuilder
    private var action: some View {
        if case .downloading = state {
            Text(percentLabel)
                .font(LAMFont.micro(10))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
                .frame(minWidth: 38, alignment: .trailing)
        } else if isSelected {
            HStack(spacing: 3) {
                activeBadge
                deleteButton
            }
        } else if isDownloaded {
            deleteButton
        } else if case .partial = state {
            HStack(spacing: 3) {
                downloadButton
                deleteButton
            }
        } else {
            downloadButton
        }
    }

    private var downloadButton: some View {
        Button(action: onDownload) {
            Label(downloadLabel, systemImage: "arrow.down")
        }
        .buttonStyle(LAMSecondaryButtonStyle(compact: true))
        .disabled(!canDownload)
        .accessibilityLabel(String(localized: "Скачать \(variant.title)"))
    }

    private var activeBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: "checkmark")
                .font(.system(size: 7, weight: .bold))

            Text(String(localized: "Активна"))
                .font(LAMFont.micro(8))
                .tracking(0.4)
                .textCase(.uppercase)
        }
        .foregroundStyle(LAMColor.onSignal)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(LAMColor.signal, in: Capsule())
        .fixedSize()
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            onDelete()
        } label: {
            Image(systemName: "trash")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(
                    canDelete ? LAMColor.danger : LAMColor.textTertiary.opacity(0.4)
                )
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canDelete)
        .help(String(localized: "Удалить \(variant.title)"))
        .accessibilityLabel(String(localized: "Удалить \(variant.title)"))
    }

    @ViewBuilder
    private var contextItems: some View {
        Link(destination: variant.hfURL) {
            Label(String(localized: "Открыть на Hugging Face"), systemImage: "arrow.up.right")
        }

        if isDownloaded && !isSelected {
            Button {
                onSelect()
            } label: {
                Label(String(localized: "Использовать"), systemImage: "checkmark")
            }
            .disabled(!isSelectionEnabled)
        }

        if isDownloaded {
            Button(String(localized: "Удалить"), role: .destructive) {
                onDelete()
            }
            .disabled(!canDelete)
        }
    }

    // MARK: - State

    private var isDownloaded: Bool {
        if case .downloaded = state {
            return true
        }
        return false
    }

    private var downloadLabel: String {
        if case .partial = state {
            return String(localized: "Докачать")
        }
        return String(localized: "Скачать")
    }

    private var percentLabel: String {
        if case .downloading(let progress) = state {
            return progress.formatted(.percent.precision(.fractionLength(0)))
        }
        return ""
    }

    private var accessibilityState: String {
        if isSelected {
            return String(localized: "активна")
        }

        switch state {
        case .notDownloaded:
            return String(localized: "не скачано")
        case .downloading:
            return String(localized: "скачивается")
        case .downloaded:
            return String(localized: "скачано")
        case .partial:
            return String(localized: "частично скачано")
        }
    }
}
