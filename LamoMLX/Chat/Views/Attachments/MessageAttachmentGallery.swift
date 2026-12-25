import SwiftUI

/// Attachments in a sent user message.
///
/// A single photo keeps its own aspect ratio and gets a large preview at the
/// trailing edge of the message. Several visual attachments share an even
/// grid; text files stay compact rows, because their name and type matter more
/// than a large thumbnail.
struct MessageAttachmentGallery: View {
    let attachments: [ChatAttachment]
    let maxWidth: CGFloat

    private var width: CGFloat { max(1, maxWidth) }

    private var visualAttachments: [ChatAttachment] {
        attachments.filter { $0.displayImage != nil }
    }

    private var fileAttachments: [ChatAttachment] {
        attachments.filter { $0.displayImage == nil }
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if visualAttachments.count == 1,
                let attachment = visualAttachments.first,
                let image = attachment.displayImage
            {
                singleMedia(attachment: attachment, image: image)
            } else if !visualAttachments.isEmpty {
                mediaGrid
            }

            if !fileAttachments.isEmpty {
                VStack(spacing: 4) {
                    ForEach(fileAttachments) { attachment in
                        MessageFileAttachmentRow(attachment: attachment)
                    }
                }
                .frame(width: width)
            }
        }
        .frame(maxWidth: width, alignment: .trailing)
    }

    // MARK: - Visual

    private func singleMedia(attachment: ChatAttachment, image: ChatImage) -> some View {
        let size = mediaSize(for: image)
        let shape = RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)

        return ZStack(alignment: .bottomLeading) {
            ChatImageView(image: image)
                .frame(width: size.width, height: size.height)

            if attachment.kind == .document {
                MediaBadge.pdf(pages: attachment.pageCount)
            } else if attachment.isOCRImage {
                MediaBadge.ocr
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(attachmentAccessibilityLabel(attachment))
        .accessibilityAddTraits(.isImage)
    }

    private var mediaGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 4),
                GridItem(.flexible()),
            ],
            spacing: 4
        ) {
            ForEach(visualAttachments) { attachment in
                MessageMediaGridCell(attachment: attachment)
            }
        }
        .frame(width: width)
    }

    /// A wide photo fills the message column; a portrait one is capped by
    /// height so it does not push the question and answer off screen.
    private func mediaSize(for image: ChatImage) -> CGSize {
        let ratio = max(image.aspectRatio ?? 4.0 / 3.0, 0.05)
        let maxHeight: CGFloat = 320
        let fittedWidth = min(width, maxHeight * ratio)
        return CGSize(width: fittedWidth, height: fittedWidth / ratio)
    }
}

// MARK: - Grid cell

private struct MessageMediaGridCell: View {
    let attachment: ChatAttachment

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
    }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = attachment.displayImage {
                    ChatImageView(image: image)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if attachment.kind == .document {
                    MediaBadge.pdf(pages: nil)
                } else if attachment.isOCRImage {
                    MediaBadge.ocr
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline))
            .contentShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(attachmentAccessibilityLabel(attachment))
            .accessibilityAddTraits(.isImage)
    }
}

// MARK: - File row

private struct MessageFileAttachmentRow: View {
    let attachment: ChatAttachment

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(LAMFont.icon(.medium))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                        .fill(LAMColor.surfaceMuted))

            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.name)
                    .font(LAMFont.label)
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Text(attachment.extensionLabel)
                    Text("·")
                    Text(attachment.byteCaption)

                    if attachment.isTruncated {
                        Text("·")
                        Text(String(localized: "показано начало"))
                            .foregroundStyle(LAMColor.warning)
                    }
                }
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
            }

            Spacer(minLength: 0)

            if attachment.kind == .document,
                let pages = attachment.pageCount,
                pages > 0
            {
                Text(String(localized: "\(pages) стр."))
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textTertiary)
                    .layoutPriority(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(LAMColor.surface))
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(attachmentAccessibilityLabel(attachment))
    }

    private var iconName: String {
        switch attachment.kind {
        case .document:
            return "doc.richtext"
        case .image:
            return "photo"
        case .text:
            return ChatAttachmentPrompt.languageIdentifier(for: attachment.name) != nil
                ? "chevron.left.forwardslash.chevron.right" : "doc.text"
        }
    }
}

// MARK: - Accessibility

private func attachmentAccessibilityLabel(_ attachment: ChatAttachment) -> String {
    switch attachment.kind {
    case .image:
        return String(localized: "Изображение: \(attachment.name)")
    case .document:
        let pages = attachment.pageCount ?? 0
        return String(localized: "PDF: \(attachment.name), страниц: \(pages)")
    case .text:
        return String(localized: "Файл: \(attachment.name)")
    }
}
