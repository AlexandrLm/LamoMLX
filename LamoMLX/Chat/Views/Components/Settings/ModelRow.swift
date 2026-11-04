import SwiftUI

/// One quantization inside a model family card.
struct ModelRow: View {
    let variant: ModelVariant
    let state: ModelLibrary.ModelState
    let isSelected: Bool
    let isSelectionEnabled: Bool
    let canDelete: Bool
    let canDownload: Bool
    let accent: Color
    let onSelect: () -> Void
    let onDownload: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button {
                if isSelectionEnabled {
                    onSelect()
                }
            } label: {
                HStack(spacing: 10) {
                    indicator
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(variant.shortTitle)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(variant.isOptiQ ? accent : Color.primary)

                            if variant.isRecommended {
                                Text("Рекомендуем")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        accent.opacity(0.12), in: Capsule()
                                    )
                                    .foregroundStyle(accent)
                            }

                            if variant.isHeavy {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                    .help("Может не поместиться в память телефона")
                                    .accessibilityLabel("Требует много памяти")
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(variant.note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            Text("\(variant.approximateSize) · \(stateLabel)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }

                        if case .downloading(let progress) = state {
                            ProgressView(value: progress)
                                .tint(accent)
                                .frame(maxWidth: 210)
                                .padding(.top, 2)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isSelectionEnabled)
            .accessibilityLabel(
                "\(variant.title), \(variant.approximateSize)\(isSelected ? ", выбрана" : "")"
            )

            action
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? accent.opacity(0.08) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isSelected ? accent.opacity(0.22) : Color.clear,
                    lineWidth: 0.5)
        )
        .contextMenu {
            Link(destination: variant.hfURL) {
                Label("Открыть на Hugging Face", systemImage: "arrow.up.right")
            }

            if isDownloaded {
                if !isSelected {
                    Button("Выбрать") {
                        onSelect()
                    }
                    .disabled(!isSelectionEnabled)
                }

                Button("Удалить", role: .destructive) {
                    onDelete()
                }
                .disabled(!canDelete)
            }
        }
    }

    @ViewBuilder
    private var indicator: some View {
        if isSelected {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(accent)
        } else if isDownloaded {
            Image(systemName: "circle")
                .font(.title3)
                .foregroundStyle(Color.secondary.opacity(0.55))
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
                .frame(minWidth: 38, alignment: .trailing)
        } else if isDownloaded {
            HStack(spacing: 4) {
                if !isSelected {
                    Button("Выбрать") {
                        onSelect()
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!isSelectionEnabled)
                }

                deleteButton
            }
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
            Label("Скачать", systemImage: "arrow.down")
                .font(.caption.weight(.medium))
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(accent)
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
        .help("Удалить \(variant.title)")
        .accessibilityLabel("Удалить \(variant.title)")
    }

    private var isDownloaded: Bool {
        if case .downloaded = state {
            return true
        }
        return false
    }

    private var stateLabel: String {
        switch state {
        case .notDownloaded:
            "не скачано"
        case .downloading:
            "скачивается"
        case .downloaded:
            isSelected ? "выбрана" : "скачано"
        case .partial:
            "частично"
        }
    }

    private var percentLabel: String {
        if case .downloading(let progress) = state {
            return "\(Int(progress * 100))%"
        }
        return ""
    }
}
