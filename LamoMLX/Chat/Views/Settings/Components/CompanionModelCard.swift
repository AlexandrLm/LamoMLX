import SwiftUI

/// One optional helper model drawn as a model library card: identity and
/// purpose on top, size and the next step at the bottom. Download, cancel
/// and delete match `CompanionModelRow`, so the state is the same wherever
/// the model appears.
struct CompanionModelCard: View {
    let companion: CompanionModel
    let library: ModelLibrary

    @State private var confirmsDeletion = false
    @State private var isDeleting = false

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 8) {
                header

                Text(companion.purpose)
                    .font(LAMFont.body(12.5))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                bottomRow
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .contentShape(RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous))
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

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            LAMIconTile(systemName: companion.icon, side: 34)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(companion.title)
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    SettingsInfoButton(
                        help: SettingsHelp(
                            title: companion.title,
                            text: companion.explanation
                        ),
                        side: 15
                    )
                }

                Text(companion.usedBy)
                    .font(LAMFont.micro(9))
                    .tracking(0.8)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            trailingBadge
        }
    }

    @ViewBuilder
    private var trailingBadge: some View {
        switch state {
        case .downloaded:
            LAMBadge(
                text: String(localized: "Скачана"),
                tint: LAMColor.textPrimary,
                fill: .tinted(LAMColor.accent),
                borderTint: LAMColor.accent.opacity(0.35),
                leading: .dot(LAMColor.accent),
                size: .compact
            )
        case .queued:
            LAMBadge(
                text: String(localized: "В очереди"),
                tint: LAMColor.textSecondary,
                fill: .solid(LAMColor.surfaceMuted),
                size: .compact
            )
        case .notDownloaded, .partial, .downloading:
            EmptyView()
        }
    }

    // MARK: - Footer

    @ViewBuilder
    private var bottomRow: some View {
        if case .downloading(let progress) = state {
            HStack(spacing: 8) {
                LAMProgressBar(value: progress)

                Text(
                    progress,
                    format: .percent.precision(.fractionLength(0))
                )
                .font(LAMFont.data(10))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()

                cancelButton
            }
            .padding(.top, 2)
            .padding(.bottom, 2)
        } else {
            HStack(spacing: 8) {
                Text(sizeLabel)
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                trailingAction
            }
            .padding(.top, 2)
            .frame(minHeight: 26)
        }
    }

    @ViewBuilder
    private var trailingAction: some View {
        switch state {
        case .queued:
            cancelButton
        case .downloaded:
            if isDeleting {
                ProgressView().controlSize(.small)
            }
        case .partial:
            Button(String(localized: "Докачать")) { library.download(companion) }
                .buttonStyle(RowActionStyle())
        case .notDownloaded:
            Button(String(localized: "Скачать")) { library.download(companion) }
                .buttonStyle(RowActionStyle())
        case .downloading:
            EmptyView()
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
                columns: [GridItem(.adaptive(minimum: 250), spacing: 10, alignment: .top)],
                alignment: .leading,
                spacing: 10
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
