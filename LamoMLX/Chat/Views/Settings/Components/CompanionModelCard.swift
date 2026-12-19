import SwiftUI

/// Compact App Store–style row card for an optional helper model: Hugging Face
/// publisher avatar on the left, title paired with an inline size chip over a
/// one-line purpose in the middle, and a single circular status/action button
/// on the right. Download, cancel and delete match `CompanionModelRow`, so the
/// state stays consistent everywhere.
struct CompanionModelCard: View {
    let companion: CompanionModel
    let library: ModelLibrary

    @State private var confirmsDeletion = false
    @State private var isDeleting = false

    var body: some View {
        CardSurface {
            HStack(alignment: .center, spacing: 10) {
                HFAvatarBadge(author: hfAuthor, side: 32)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(companion.title)
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        sizeChip

                        SettingsInfoButton(
                            help: SettingsHelp(
                                title: companion.title,
                                text: companion.explanation
                            ),
                            side: 13
                        )
                    }

                    subtitleOrProgress
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                trailingButton
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isDownloaded ? LAMColor.accent.opacity(0.045) : Color.clear)
        }
        .contentShape(RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
                .strokeBorder(
                    isDownloaded ? LAMColor.accent.opacity(0.45) : Color.clear,
                    lineWidth: 1.25
                )
        )
        .contextMenu { menu }
        .confirmationDialog(
            String(localized: "Удалить \(companion.title)?"),
            isPresented: $confirmsDeletion,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Удалить"), role: .destructive) { delete() }
            Button(String(localized: "Отмена"), role: .cancel) {}
        } message: {
            Text(deletionMessage)
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Subviews

    private var sizeChip: some View {
        Text(sizeLabel)
            .font(LAMFont.mono(9.5))
            .foregroundStyle(isDownloaded ? LAMColor.textPrimary : LAMColor.textSecondary)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(
                    isDownloaded ? LAMColor.wash(LAMColor.accent) : LAMColor.surfaceMuted
                )
            )
            .overlay(
                Capsule().strokeBorder(
                    isDownloaded ? LAMColor.accent.opacity(0.28) : LAMColor.border,
                    lineWidth: 0.75
                )
            )
            .fixedSize()
    }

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
    private var trailingButton: some View {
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
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(LAMColor.surfaceMuted, in: Circle())
                    .overlay(Circle().strokeBorder(LAMColor.border, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Отменить скачивание \(companion.title)"))
        case .downloaded:
            if isDeleting {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
            } else {
                Menu {
                    menu
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 28, height: 28)
                        .background(LAMColor.accent, in: Circle())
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
            Image(systemName: "arrow.down")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(emphasize ? LAMColor.accent : LAMColor.textPrimary)
                .frame(width: 28, height: 28)
                .background(
                    emphasize ? LAMColor.wash(LAMColor.accent) : LAMColor.surfaceMuted,
                    in: Circle()
                )
                .overlay(
                    Circle().strokeBorder(
                        emphasize ? LAMColor.accent.opacity(0.45) : LAMColor.borderStrong,
                        lineWidth: 0.9
                    )
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    // MARK: - Menu

    @ViewBuilder
    private var menu: some View {
        Link(destination: companion.hfURL) {
            Label(String(localized: "Открыть на Hugging Face"), systemImage: "arrow.up.right")
        }
        if state == .downloaded || state == .partial {
            Divider()
            Button(role: .destructive) {
                confirmsDeletion = true
            } label: {
                Label(String(localized: "Удалить"), systemImage: "trash")
            }
        }
    }

    // MARK: - State

    private var state: ModelLibrary.ModelState {
        library.status(for: companion)
    }

    private var isDownloaded: Bool {
        state == .downloaded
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
