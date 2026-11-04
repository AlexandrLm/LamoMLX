import SwiftUI

/// One quantization inside a model family card.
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
                                .font(LAMFont.label(13))
                                .foregroundStyle(LAMColor.textPrimary)

                            if variant.isRecommended {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(LAMColor.signal)
                                        .frame(width: 4, height: 4)
                                    Text("РЕКОМЕНДУЕМ")
                                        .font(LAMFont.micro(8.5))
                                        .tracking(0.8)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .overlay(
                                    Capsule().strokeBorder(
                                        LAMColor.border, lineWidth: 0.75)
                                )
                                .foregroundStyle(LAMColor.textSecondary)
                            }

                            if variant.isHeavy {
                                Image(systemName: "exclamationmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(LAMColor.warning)
                                    .help("Может не поместиться в память телефона")
                                    .accessibilityLabel("Требует много памяти")
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(variant.note)
                                .font(LAMFont.body(11.5))
                                .foregroundStyle(LAMColor.textSecondary)
                                .lineLimit(1)

                            Text("\(variant.approximateSize) · \(stateLabel)")
                                .font(LAMFont.micro(9.5))
                                .foregroundStyle(LAMColor.textTertiary)
                                .lineLimit(1)
                        }

                        if case .downloading(let progress) = state {
                            LAMProgressBar(value: progress)
                                .frame(maxWidth: 210)
                                .padding(.top, 3)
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
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? LAMColor.signal.opacity(0.06) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isSelected ? LAMColor.signal.opacity(0.34) : Color.clear,
                    lineWidth: 0.75)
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
            Circle()
                .fill(LAMColor.signal)
                .frame(width: 9, height: 9)
        } else if isDownloaded {
            Circle()
                .strokeBorder(LAMColor.borderStrong, lineWidth: 1)
                .frame(width: 10, height: 10)
        } else {
            Circle()
                .strokeBorder(
                    LAMColor.border,
                    style: StrokeStyle(lineWidth: 1, dash: [2, 2])
                )
                .frame(width: 10, height: 10)
        }
    }

    @ViewBuilder
    private var action: some View {
        if case .downloading = state {
            Text(percentLabel)
                .font(LAMFont.micro(10))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(minWidth: 38, alignment: .trailing)
        } else if isDownloaded {
            HStack(spacing: 4) {
                if !isSelected {
                    Button("Выбрать") {
                        onSelect()
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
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
                .font(LAMFont.label(11))
        }
        .buttonStyle(LAMSecondaryButtonStyle(compact: true))
        .disabled(!canDownload)
        .accessibilityLabel("Скачать \(variant.title)")
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            onDelete()
        } label: {
            Image(systemName: "trash")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(
                    canDelete ? LAMColor.danger : LAMColor.textTertiary.opacity(0.4)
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
