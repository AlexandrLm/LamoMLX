import SwiftUI

/// Compact card for an optional helper model. The shared `ModelCard` shell
/// keeps it identical to voice models; download, cancel and delete match
/// `CompanionModelRow`, so the state stays consistent everywhere.
struct CompanionModelCard: View {
    let companion: CompanionModel
    let library: ModelLibrary

    @State private var isDeleting = false

    var body: some View {
        ModelCard(
            author: hfAuthor,
            title: companion.title,
            sizeLabel: sizeLabel,
            isDownloaded: isDownloaded,
            info: SettingsHelp(title: companion.title, text: companion.explanation),
            hfURL: companion.hfURL,
            isOnDisk: isOnDisk,
            deletionMessage: deletionMessage,
            onDelete: delete,
            subtitle: { subtitleOrProgress },
            trailing: { confirmsDeletion in trailingButton(confirmsDeletion) }
        )
    }

    // MARK: - Subviews

    @ViewBuilder
    private var subtitleOrProgress: some View {
        switch state {
        case .downloading(let progress):
            HStack(spacing: 6) {
                LAMProgressBar(value: progress)

                Text(
                    progress,
                    format: .percent.precision(.fractionLength(0))
                )
                .font(LAMFont.data(9.5))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
                .frame(minWidth: 26, alignment: .trailing)
            }
            .frame(height: 15)
        case .queued:
            Text(String(localized: "В очереди на скачивание…"))
                .font(LAMFont.body(11.5))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
        default:
            Text(companion.purpose)
                .font(LAMFont.body(11.5))
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
        }
    }

    // MARK: - Trailing Action

    @ViewBuilder
    private func trailingButton(_ confirmsDeletion: Binding<Bool>) -> some View {
        switch state {
        case .notDownloaded:
            downloadButton(accessibilityLabel: String(localized: "Скачать \(companion.title)"))
        case .partial:
            downloadButton(
                accessibilityLabel: String(localized: "Докачать \(companion.title)"),
                emphasize: true
            )
        case .downloading, .queued:
            Button {
                library.cancel(.companion(companion))
            } label: {
                ModelCardActionLabel(
                    systemName: "xmark",
                    foreground: LAMColor.textSecondary,
                    iconSize: 10.5,
                    weight: .bold,
                    borderWidth: 0.75
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Отменить скачивание \(companion.title)"))
        case .downloaded:
            if isDeleting {
                ModelCardDeletingIndicator()
            } else {
                Menu {
                    ModelCardMenu(
                        confirmsDeletion: confirmsDeletion,
                        hfURL: companion.hfURL,
                        isOnDisk: isOnDisk
                    )
                } label: {
                    ModelCardActionLabel(
                        systemName: "checkmark",
                        foreground: Color.white,
                        fill: LAMColor.accent,
                        border: .clear,
                        weight: .bold
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "\(companion.title) скачана. Действия"))
            }
        }
    }

    private func downloadButton(
        accessibilityLabel: String,
        emphasize: Bool = false
    ) -> some View {
        Button {
            library.download(companion)
        } label: {
            ModelCardActionLabel(
                systemName: "arrow.down",
                foreground: emphasize ? LAMColor.accent : LAMColor.textPrimary,
                fill: emphasize ? LAMColor.wash(LAMColor.accent) : LAMColor.surfaceMuted,
                border: emphasize ? LAMColor.accent.opacity(0.45) : LAMColor.borderStrong
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    // MARK: - State

    private var state: ModelLibrary.ModelState {
        library.status(for: companion)
    }

    private var isDownloaded: Bool {
        state == .downloaded
    }

    private var isOnDisk: Bool {
        state == .downloaded || state == .partial
    }

    /// Original publisher on Hugging Face (for the avatar), so quantized
    /// `mlx-community` mirrors still show Google / Qwen instead of identical
    /// generic icons.
    private var hfAuthor: String {
        switch companion {
        case .embedding: "google"
        case .reranker: "Qwen"
        case .documentOCR: "ATH-MaaS"
        }
    }

    private var sizeLabel: String {
        switch state {
        case .downloaded, .partial:
            let measured = library.diskBytes(for: companion)
            return ByteSizeFormatter.label(measured > 0 ? measured : companion.approximateBytes)
        default:
            return "≈ " + ByteSizeFormatter.label(companion.approximateBytes)
        }
    }

    private var deletionMessage: String {
        switch companion {
        case .embedding:
            String(
                localized:
                    "Блокноты вернутся к поиску по словам и системным эмбеддингам; источники переиндексируются в фоне. Модель можно скачать снова."
            )
        case .reranker:
            String(localized: "Фрагменты будут выбираться без переранжирования. Модель можно скачать снова.")
        case .documentOCR:
            String(
                localized:
                    "Уже распознанные источники останутся как есть; новые сканы распознает системный OCR. Модель можно скачать снова."
            )
        }
    }

    private func delete() {
        isDeleting = true
        Task {
            do {
                try await library.delete(companion)
            } catch {
                library.errorMessage = error.localizedDescription
            }
            isDeleting = false
        }
    }
}

#if DEBUG
    #Preview("Дополнительные модели") {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 250), spacing: 8, alignment: .top)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(CompanionModel.allCases) { companion in
                    CompanionModelCard(
                        companion: companion,
                        library: .preview(downloaded: [])
                    )
                }
            }
            .padding(16)
        }
        .background(Color.screenBackground)
    }
#endif
