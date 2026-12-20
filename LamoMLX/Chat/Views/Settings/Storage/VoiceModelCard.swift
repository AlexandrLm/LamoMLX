import SwiftUI

/// Compact card for a voice-call model. The shared `ModelCard` shell keeps it
/// identical to helper models; voice models download on the first call, so
/// there is no download button — only deletion once files exist.
struct VoiceModelCard: View {
    let voice: VoiceModel
    let library: ModelLibrary

    @State private var isDeleting = false

    var body: some View {
        ModelCard(
            author: voice.publisher,
            title: voice.title,
            sizeLabel: sizeLabel,
            isDownloaded: isDownloaded,
            info: SettingsHelp(title: voice.title, text: voice.explanation),
            hfURL: voice.hfURL,
            isOnDisk: isOnDisk,
            deletionMessage: deletionMessage,
            onDelete: delete,
            subtitle: { subtitle },
            trailing: { confirmsDeletion in trailing(confirmsDeletion) }
        )
    }

    // MARK: - Subviews

    private var subtitle: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(voice.role)
                .font(LAMFont.body(11.5))
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)

            if let statusNote {
                Text(statusNote)
                    .font(.system(size: 10.5))
                    .foregroundStyle(isPartial ? LAMColor.warning : LAMColor.textTertiary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Trailing Action

    @ViewBuilder
    private func trailing(_ confirmsDeletion: Binding<Bool>) -> some View {
        switch state {
        case .downloaded:
            if isDeleting {
                ModelCardDeletingIndicator()
            } else {
                menuButton(
                    confirmsDeletion: confirmsDeletion,
                    systemName: "checkmark",
                    foreground: Color.white,
                    fill: LAMColor.accent,
                    border: .clear,
                    accessibilityLabel: String(localized: "\(voice.title) скачана. Действия")
                )
            }
        case .partial:
            if isDeleting {
                ModelCardDeletingIndicator()
            } else {
                menuButton(
                    confirmsDeletion: confirmsDeletion,
                    systemName: "exclamationmark",
                    foreground: LAMColor.warning,
                    fill: LAMColor.wash(LAMColor.warning),
                    border: LAMColor.warning.opacity(0.45),
                    accessibilityLabel: String(
                        localized: "\(voice.title) скачана не полностью. Действия")
                )
            }
        case .notDownloaded, .queued, .downloading:
            ModelCardActionLabel(
                systemName: "clock",
                foreground: LAMColor.textTertiary,
                border: LAMColor.border,
                borderWidth: 0.75
            )
            .accessibilityHidden(true)
        }
    }

    private func menuButton(
        confirmsDeletion: Binding<Bool>,
        systemName: String,
        foreground: Color,
        fill: Color,
        border: Color,
        accessibilityLabel: String
    ) -> some View {
        Menu {
            ModelCardMenu(
                confirmsDeletion: confirmsDeletion,
                hfURL: voice.hfURL,
                isOnDisk: isOnDisk
            )
        } label: {
            ModelCardActionLabel(
                systemName: systemName,
                foreground: foreground,
                fill: fill,
                border: border,
                weight: .bold
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    // MARK: - State

    private var state: ModelLibrary.ModelState {
        library.status(for: voice)
    }

    private var isDownloaded: Bool {
        state == .downloaded
    }

    private var isPartial: Bool {
        state == .partial
    }

    private var isOnDisk: Bool {
        isDownloaded || isPartial
    }

    private var statusNote: String? {
        switch state {
        case .notDownloaded:
            String(localized: "Скачается при первом звонке")
        case .partial:
            String(localized: "Скачана не полностью")
        case .downloaded, .queued, .downloading:
            nil
        }
    }

    private var sizeLabel: String {
        switch state {
        case .downloaded, .partial:
            let measured = library.diskBytes(for: voice)
            return ByteSizeFormatter.label(measured > 0 ? measured : voice.approximateBytes)
        default:
            return "≈ " + ByteSizeFormatter.label(voice.approximateBytes)
        }
    }

    private var deletionMessage: String {
        let measured = library.diskBytes(for: voice)
        let size = ByteSizeFormatter.label(measured > 0 ? measured : voice.approximateBytes)
        return String(
            localized:
                "Освободится \(size). Модель скачается заново при следующем звонке."
        )
    }

    private func delete() {
        isDeleting = true
        Task {
            do {
                try await library.delete(voice)
            } catch {
                library.errorMessage = error.localizedDescription
            }
            isDeleting = false
        }
    }
}

#if DEBUG
    #Preview("Голосовые модели") {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 250), spacing: 8, alignment: .top)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(VoiceModel.allCases) { voice in
                    VoiceModelCard(voice: voice, library: .preview(downloaded: []))
                }
            }
            .padding(16)
        }
        .background(Color.screenBackground)
    }
#endif
