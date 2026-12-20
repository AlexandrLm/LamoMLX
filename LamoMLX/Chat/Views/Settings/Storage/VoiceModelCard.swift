import SwiftUI

/// Compact App Store–style card for a voice-call model, matching
/// `CompanionModelCard`: Hugging Face publisher avatar, title with a size chip
/// over the role, and one trailing status. Voice models download on the first
/// call, so there is no download button — only deletion once files exist.
struct VoiceModelCard: View {
    let voice: VoiceModel
    let library: ModelLibrary

    @State private var confirmsDeletion = false
    @State private var isDeleting = false

    var body: some View {
        CardSurface {
            HStack(alignment: .center, spacing: 10) {
                HFAvatarBadge(author: voice.publisher, side: 32)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(voice.title)
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        sizeChip

                        SettingsInfoButton(
                            help: SettingsHelp(
                                title: voice.title,
                                text: voice.explanation
                            ),
                            side: 13
                        )
                    }

                    subtitle
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                trailing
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
            String(localized: "Удалить \(voice.title)?"),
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

    // MARK: - Trailing Action

    @ViewBuilder
    private var trailing: some View {
        switch state {
        case .downloaded:
            if isDeleting {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
            } else {
                menuButton(
                    systemName: "checkmark",
                    foreground: Color.white,
                    fill: LAMColor.accent,
                    border: .clear,
                    accessibilityLabel: String(localized: "\(voice.title) скачана. Действия")
                )
            }
        case .partial:
            if isDeleting {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
            } else {
                menuButton(
                    systemName: "exclamationmark",
                    foreground: LAMColor.warning,
                    fill: LAMColor.wash(LAMColor.warning),
                    border: LAMColor.warning.opacity(0.45),
                    accessibilityLabel: String(
                        localized: "\(voice.title) скачана не полностью. Действия")
                )
            }
        case .notDownloaded, .queued, .downloading:
            Image(systemName: "clock")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(LAMColor.textTertiary)
                .frame(width: 28, height: 28)
                .background(LAMColor.surfaceMuted, in: Circle())
                .overlay(Circle().strokeBorder(LAMColor.border, lineWidth: 0.75))
                .accessibilityHidden(true)
        }
    }

    private func menuButton(
        systemName: String,
        foreground: Color,
        fill: Color,
        border: Color,
        accessibilityLabel: String
    ) -> some View {
        Menu {
            menu
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(foreground)
                .frame(width: 28, height: 28)
                .background(fill, in: Circle())
                .overlay(Circle().strokeBorder(border, lineWidth: 0.9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    // MARK: - Menu

    @ViewBuilder
    private var menu: some View {
        Link(destination: voice.hfURL) {
            Label(String(localized: "Открыть на Hugging Face"), systemImage: "arrow.up.right")
        }
        if isOnDisk {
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
