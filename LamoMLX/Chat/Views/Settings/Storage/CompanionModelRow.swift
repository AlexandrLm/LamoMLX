import SwiftUI

/// One optional helper model: what it improves, its size and the next step
/// (download, wait, cancel or remove). The same row appears in Storage, in
/// Settings → Notebooks and inside a notebook, so the state is identical
/// wherever the user meets it.
struct CompanionModelRow: View {
    let companion: CompanionModel
    let library: ModelLibrary
    /// Shown under the purpose, e.g. "Используется блокнотами".
    var caption: String?

    @State private var confirmsDeletion = false
    @State private var isDeleting = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            LAMIconTile(systemName: companion.icon, side: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(companion.title)
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)

                    SettingsInfoButton(
                        help: SettingsHelp(title: companion.title, text: companion.explanation),
                        side: 15
                    )
                }

                Text(verbatim: "\(companion.purpose) · \(sizeLabel)")
                    .font(.system(.caption))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let caption {
                    Text(caption)
                        .font(.system(.caption2))
                        .foregroundStyle(LAMColor.textTertiary)
                }
            }

            Spacer(minLength: 8)

            trailing
                .fixedSize()
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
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
    }

    // MARK: - Trailing

    @ViewBuilder
    private var trailing: some View {
        switch state {
        case .downloading(let progress):
            HStack(spacing: 8) {
                ProgressRing(value: progress)
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(LAMColor.textSecondary)
                    .monospacedDigit()
                cancelButton
            }
        case .queued:
            HStack(spacing: 8) {
                Text(String(localized: "В очереди"))
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(LAMColor.textTertiary)
                cancelButton
            }
        case .downloaded:
            if isDeleting {
                ProgressView().controlSize(.small)
            } else {
                Label(String(localized: "Скачана"), systemImage: "checkmark")
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(LAMColor.accent)
                    .labelStyle(.titleAndIcon)
            }
        case .partial:
            Button(String(localized: "Докачать")) { library.download(companion) }
                .buttonStyle(RowActionStyle())
        case .notDownloaded:
            Button(String(localized: "Скачать")) { library.download(companion) }
                .buttonStyle(RowActionStyle())
        }
    }

    private var cancelButton: some View {
        Button {
            library.cancel(.companion(companion))
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(LAMColor.textTertiary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Отменить скачивание \(companion.title)"))
    }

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

extension ModelLibrary.ModelState {
    /// Short Russian status for lists and accessibility.
    var label: String {
        switch self {
        case .notDownloaded: String(localized: "не скачана")
        case .queued: String(localized: "в очереди")
        case .downloading: String(localized: "скачивается")
        case .downloaded: String(localized: "скачана")
        case .partial: String(localized: "скачана не полностью")
        }
    }
}
