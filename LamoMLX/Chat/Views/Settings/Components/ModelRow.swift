import SwiftUI

/// Compact single-line quantization row inside a model family card.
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
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                selectionButton
                action
            }

            if case .downloading(let progress) = state {
                LAMProgressBar(value: progress)
                    .padding(.leading, 22)
                    .padding(.trailing, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? LAMColor.accent.opacity(0.07) : Color.clear)
        )
        .contentShape(Rectangle())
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
            HStack(alignment: .center, spacing: 8) {
                indicator

                Text(variant.shortTitle)
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)

                badges

                // The note is the only place iOS shows what a quantization is
                // for (`.help` is hover-only), so it stays visible but yields
                // width first on a narrow sheet.
                Text(variant.note)
                    .font(LAMFont.body(11.5))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)

                Spacer(minLength: 4)

                Text(variant.approximateSize)
                    .font(LAMFont.mono(10.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(
            LAMPressableStyle(
                highlight: isSelectionEnabled ? LAMColor.surfaceMuted.opacity(0.5) : nil
            )
        )
        .disabled(!isSelectionEnabled)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            String(
                localized:
                    "\(variant.title), \(variant.note), \(variant.approximateSize), \(accessibilityState)"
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
                    .fill(LAMColor.accent)

                Circle()
                    .fill(LAMColor.onSignal)
                    .frame(width: 4.5, height: 4.5)
            }
            .frame(width: 14, height: 14)
        } else if isDownloaded {
            Circle()
                .strokeBorder(LAMColor.borderStrong, lineWidth: 1.25)
                .frame(width: 14, height: 14)
        } else {
            Circle()
                .strokeBorder(LAMColor.border, lineWidth: 1)
                .frame(width: 14, height: 14)
        }
    }

    // MARK: - Badges

    @ViewBuilder
    private var badges: some View {
        if variant.isRecommended {
            // A star, not a dot: an accent dot reads as the selection marker.
            Image(systemName: "star.fill")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(LAMColor.accent)
                .help(String(localized: "Рекомендуем"))
                .accessibilityLabel(String(localized: "Рекомендуем"))
        }

        if variant.isHeavy {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9, weight: .semibold))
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
                .frame(minWidth: 34, alignment: .trailing)
        } else if isSelected {
            HStack(spacing: 4) {
                activeBadge
                deleteButton
            }
        } else if isDownloaded {
            deleteButton
        } else if case .partial = state {
            HStack(spacing: 4) {
                downloadButton
                deleteButton
            }
        } else {
            downloadButton
        }
    }

    private var downloadButton: some View {
        Button(action: onDownload) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(downloadLabel)
                    .font(LAMFont.label(11.5))
            }
            .foregroundStyle(LAMColor.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(LAMColor.surfaceMuted))
            .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
        }
        .buttonStyle(LAMPressableStyle(shape: .capsule, scale: 0.97))
        .disabled(!canDownload)
        .accessibilityLabel(String(localized: "Скачать \(variant.title)"))
    }

    private var activeBadge: some View {
        LAMBadge(
            text: String(localized: "Активна"),
            tint: LAMColor.textPrimary,
            fill: .tinted(LAMColor.accent),
            borderTint: LAMColor.accent.opacity(0.35),
            leading: .dot(LAMColor.accent),
            size: .compact,
            tracking: 0.4
        )
    }

    private var deleteButton: some View {
        LAMIconButton(
            label: String(localized: "Удалить \(variant.title)"),
            role: .destructive,
            isEnabled: canDelete,
            action: onDelete
        ) {
            Image(systemName: "trash")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(
                    canDelete ? LAMColor.textTertiary : LAMColor.textTertiary.opacity(0.35)
                )
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
    }

    /// The only context menu for a variant: the detail screen does not add a
    /// second one, so actions are not listed twice or in a different order.
    @ViewBuilder
    private var contextItems: some View {
        if isDownloaded && !isSelected {
            Button {
                onSelect()
            } label: {
                Label(String(localized: "Использовать"), systemImage: "checkmark.circle")
            }
            .disabled(!isSelectionEnabled)
        }

        if isDownloadable {
            Button {
                onDownload()
            } label: {
                Label(downloadLabel, systemImage: "arrow.down.circle")
            }
            .disabled(!canDownload)
        }

        Link(destination: variant.hfURL) {
            Label(String(localized: "Открыть на Hugging Face"), systemImage: "arrow.up.right")
        }

        if hasCachedFiles {
            Divider()

            Button(role: .destructive) {
                onDelete()
            } label: {
                Label(String(localized: "Удалить"), systemImage: "trash")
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

    private var isDownloadable: Bool {
        switch state {
        case .notDownloaded, .partial:
            return true
        case .downloading, .downloaded:
            return false
        }
    }

    private var hasCachedFiles: Bool {
        switch state {
        case .downloaded, .partial:
            return true
        case .notDownloaded, .downloading:
            return false
        }
    }

    private var downloadLabel: String {
        if case .partial = state {
            return String(localized: "Докачать")
        }
        return String(localized: "Скачать")
    }

    private var percentLabel: String {
        if case .downloading(let progress) = state {
            return LAMFormat.percent(progress)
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
