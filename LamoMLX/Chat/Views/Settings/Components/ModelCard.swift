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
                    HStack(alignment: .center, spacing: 6) {
                        Text(title)
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        sizeChip

                        SettingsInfoButton(help: info, side: 13)
                    }

                    subtitle
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                trailing($confirmsDeletion)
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
    var iconSize: CGFloat = 11.5
    var weight: Font.Weight = .semibold
    var borderWidth: CGFloat = 0.9

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: iconSize, weight: weight))
            .foregroundStyle(foreground)
            .frame(width: 28, height: 28)
            .background(fill, in: Circle())
            .overlay(Circle().strokeBorder(border, lineWidth: borderWidth))
    }
}

/// Trailing spinner shown while a model card's files are being removed.
struct ModelCardDeletingIndicator: View {
    var body: some View {
        ProgressView()
            .controlSize(.small)
            .frame(width: 28, height: 28)
    }
}
