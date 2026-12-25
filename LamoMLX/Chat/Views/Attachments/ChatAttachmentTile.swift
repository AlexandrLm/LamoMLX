import SwiftUI

/// One attachment in the composer: a thumbnail, or a quiet file card with the
/// extension and the name. The content itself stays out of the field.
struct ChatAttachmentTile: View {
    let attachment: ChatAttachment
    var onRemove: (() -> Void)?

    private let side: CGFloat = 60
    private let shape = RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)

    var body: some View {
        ZStack(alignment: .topTrailing) {
            content
                .frame(width: side, height: side)
                .clipShape(shape)
                .overlay(shape.strokeBorder(borderColor, lineWidth: LAMStroke.hairline))
                .contentShape(shape)

            if let onRemove {
                removeButton(action: onRemove)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if let preview = attachment.displayImage {
            ZStack(alignment: .bottomLeading) {
                ChatImageView(image: preview)
                if attachment.kind == .document {
                    MediaBadge.pdf(pages: nil)
                } else if attachment.isOCRImage {
                    MediaBadge.ocr
                }
            }
        } else {
            fileCard
        }
    }

    private var fileCard: some View {
        VStack(spacing: 4) {
            Image(systemName: iconName)
                .font(LAMFont.icon(.large, .regular))
                .foregroundStyle(LAMColor.textSecondary)

            Text(attachment.extensionLabel)
                .font(LAMFont.badge)
                .foregroundStyle(LAMColor.textPrimary)

            Text(attachment.name)
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textTertiary)
                .truncationMode(.middle)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LAMColor.surfaceMuted)
    }

    private var borderColor: Color {
        attachment.kind == .image ? .white.opacity(0.14) : LAMColor.border
    }

    private var iconName: String {
        switch attachment.kind {
        case .document:
            return "doc.richtext"
        case .text:
            return isCodeFile
                ? "chevron.left.forwardslash.chevron.right" : "doc.text"
        case .image:
            return "photo"
        }
    }

    private var isCodeFile: Bool {
        ChatAttachmentPrompt.languageIdentifier(for: attachment.name) != nil
    }

    private var accessibilityLabel: String {
        switch attachment.kind {
        case .image:
            return String(localized: "Изображение: \(attachment.name)")
        case .document:
            let pages = attachment.pageCount ?? 0
            return String(
                localized: "PDF: \(attachment.name), страниц: \(pages)")
        case .text:
            return String(localized: "Файл: \(attachment.name)")
        }
    }

    // MARK: - Remove

    private func removeButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(LAMFont.icon(.small, .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(.black.opacity(0.55), in: Circle())
                .background(.ultraThinMaterial, in: Circle())
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.lamIcon)
        .accessibilityLabel(String(localized: "Удалить вложение"))
    }
}
