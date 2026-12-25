import SwiftUI

/// Shared shell for compact App Store–style model cards: Hugging Face
/// publisher avatar on the left, title paired with an inline size chip and
/// info button over a subtitle in the middle, and one circular status/action
/// element on the right. Helper models and voice-call models both use it so
/// storage looks the same wherever a model appears.
struct ModelCard<Subtitle: View, Trailing: View>: View {
    let author: String
    let title: String
    let sizeLabel: String
    let isDownloaded: Bool
    let info: SettingsHelp
    let hfURL: URL
    let isOnDisk: Bool
    let deletionMessage: String
    let onDelete: () -> Void
    private let subtitle: Subtitle
    private let trailing: (Binding<Bool>) -> Trailing

    @State private var confirmsDeletion = false
    @Environment(\.dynamicTypeSize) private var typeSize

    init(
        author: String,
        title: String,
        sizeLabel: String,
        isDownloaded: Bool,
        info: SettingsHelp,
        hfURL: URL,
        isOnDisk: Bool,
        deletionMessage: String,
        onDelete: @escaping () -> Void,
        @ViewBuilder subtitle: () -> Subtitle,
        @ViewBuilder trailing: @escaping (Binding<Bool>) -> Trailing
    ) {
        self.author = author
        self.title = title
        self.sizeLabel = sizeLabel
        self.isDownloaded = isDownloaded
        self.info = info
        self.hfURL = hfURL
        self.isOnDisk = isOnDisk
        self.deletionMessage = deletionMessage
        self.onDelete = onDelete
        self.subtitle = subtitle()
        self.trailing = trailing
    }

    var body: some View {
        CardSurface {
            HStack(alignment: .center, spacing: 10) {
                HFAvatarBadge(author: author, side: 32)

                VStack(alignment: .leading, spacing: 2) {
                    LAMAdaptiveStack(spacing: 6) {
                        Text(title)
                            .font(LAMFont.rowTitle)
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                            .minimumScaleFactor(0.85)

                        sizeChip

                        SettingsInfoButton(help: info)
                    }

                    subtitle
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                trailing($confirmsDeletion)
            }
            .padding(LAMSpace.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isDownloaded ? LAMColor.accent.opacity(0.045) : Color.clear)
        }
        .contentShape(RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
                .strokeBorder(
                    isDownloaded ? LAMColor.accent.opacity(0.45) : Color.clear,
                    lineWidth: LAMStroke.selected
                )
        )
        .contextMenu {
            ModelCardMenu(
                confirmsDeletion: $confirmsDeletion,
                hfURL: hfURL,
                isOnDisk: isOnDisk
            )
        }
        .confirmationDialog(
            String(localized: "Удалить \(title)?"),
            isPresented: $confirmsDeletion,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Удалить"), role: .destructive) { onDelete() }
            Button(String(localized: "Отмена"), role: .cancel) {}
        } message: {
            Text(deletionMessage)
        }
        .accessibilityElement(children: .contain)
    }

    private var sizeChip: some View {
        LAMBadge(text: sizeLabel, uppercase: false)
    }
}

/// Menu shown from a model card's circular action button and context menu.
/// Opens the publisher page and deletes the files when there are any.
struct ModelCardMenu: View {
    @Binding var confirmsDeletion: Bool
    let hfURL: URL
    let isOnDisk: Bool

    var body: some View {
        Link(destination: hfURL) {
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
}

/// Circular trailing control used on model cards.
struct ModelCardActionLabel: View {
    let systemName: String
    var foreground: Color = LAMColor.textPrimary
    var fill: Color = LAMColor.surfaceMuted
    var border: Color = LAMColor.border

    var body: some View {
        Image(systemName: systemName)
            .font(LAMFont.icon(.regular, .semibold))
            .foregroundStyle(foreground)
            .frame(width: 36, height: 36)
            .lamSurface(Circle(), fill: fill, border: border)
    }
}

/// Trailing spinner shown while a model card's files are being removed.
struct ModelCardDeletingIndicator: View {
    var body: some View {
        LAMActivityDots(dotCount: 3, diameter: 2.5, spacing: 2.5, active: true)
            .frame(width: 36, height: 36)
    }
}
