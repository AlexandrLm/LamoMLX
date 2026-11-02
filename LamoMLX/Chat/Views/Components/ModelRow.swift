import SwiftUI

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
        HStack(spacing: 12) {
            Button {
                if isSelectionEnabled {
                    onSelect()
                }
            } label: {
                HStack(spacing: 12) {
                    indicator
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(variant.title)
                            .font(.body)
                            .foregroundStyle(.primary)

                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if case .downloading(let progress) = state {
                            ProgressView(value: progress)
                                .tint(.accentColor)
                                .frame(maxWidth: 190)
                                .padding(.top, 2)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            action
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private var indicator: some View {
        if isDownloaded {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(
                    isSelected ? Color.accentColor : Color.secondary.opacity(0.55)
                )
        } else {
            Image(systemName: "circle.dashed")
                .font(.title3)
                .foregroundStyle(.quaternary)
        }
    }

    @ViewBuilder
    private var action: some View {
        if case .downloading = state {
            Text(percentLabel)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        } else if isDownloaded {
            deleteButton
        } else if case .partial = state {
            HStack(spacing: 2) {
                downloadButton
                deleteButton
            }
        } else {
            downloadButton
        }
    }

    private var downloadButton: some View {
        Button {
            onDownload()
        } label: {
            Image(systemName: "arrow.down.circle")
                .font(.title3)
                .foregroundStyle(
                    canDownload ? Color.accentColor : Color.secondary.opacity(0.35)
                )
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canDownload)
        .accessibilityLabel("Скачать \(variant.title)")
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            onDelete()
        } label: {
            Image(systemName: "trash")
                .font(.body)
                .foregroundStyle(
                    canDelete ? Color.red : Color.secondary.opacity(0.35)
                )
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canDelete)
        .accessibilityLabel("Удалить \(variant.title)")
    }

    private var isDownloaded: Bool {
        if case .downloaded = state {
            return true
        }
        return false
    }

    private var subtitle: String {
        switch state {
        case .notDownloaded:
            "\(variant.approximateSize) · не скачано"
        case .downloading(let progress):
            "\(variant.approximateSize) · \(Int(progress * 100))%"
        case .downloaded:
            "\(variant.approximateSize) · скачано"
        case .partial:
            "\(variant.approximateSize) · частично"
        }
    }

    private var percentLabel: String {
        if case .downloading(let progress) = state {
            return "\(Int(progress * 100))%"
        }
        return ""
    }
}
