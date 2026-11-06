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
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        return ZStack(alignment: .bottomLeading) {
            ChatImageView(image: image)
                .frame(width: size.width, height: size.height)

            if attachment.kind == .document {
                MessagePDFBadge(attachment: attachment)
            } else if attachment.isOCRImage {
                MessageOCRBadge()
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.75))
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
        RoundedRectangle(cornerRadius: 12, style: .continuous)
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
                    MessagePDFBadge(attachment: attachment, compact: true)
                } else if attachment.isOCRImage {
                    MessageOCRBadge(compact: true)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.75))
            .contentShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(attachmentAccessibilityLabel(attachment))
            .accessibilityAddTraits(.isImage)
    }
}

// MARK: - OCR badge

/// Marks a photo that a text model read through OCR. The image is visible in
/// the transcript, but the model only received the recognized text.
private struct MessageOCRBadge: View {
    var compact = false

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "text.viewfinder")
                .font(.system(size: compact ? 8 : 9, weight: .semibold))

            Text("OCR")
                .font(LAMFont.micro(compact ? 8 : 9))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 3 : 5)
        .background(.black.opacity(0.58), in: Capsule())
        .padding(compact ? 6 : 8)
        .accessibilityHidden(true)
    }
}

// MARK: - PDF badge

private struct MessagePDFBadge: View {
    let attachment: ChatAttachment
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "doc.richtext")
                .font(.system(size: compact ? 8 : 9, weight: .semibold))

            Text("PDF")
                .font(LAMFont.micro(compact ? 8 : 9))

            if !compact, let pages = attachment.pageCount, pages > 0 {
                Text(String(localized: "\(pages) стр."))
                    .font(LAMFont.mono(9))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 3 : 5)
        .background(.black.opacity(0.58), in: Capsule())
        .padding(compact ? 6 : 8)
        .accessibilityHidden(true)
    }
}

// MARK: - File row

private struct MessageFileAttachmentRow: View {
    let attachment: ChatAttachment

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LAMColor.surfaceMuted))

            VStack(alignment: .leading, spacing: 3) {
                Text(attachment.name)
                    .font(LAMFont.label(12))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 5) {
                    Text(attachment.extensionLabel)
                    Text("·")
                    Text(attachment.byteCaption)

                    if attachment.isTruncated {
                        Text("·")
                        Text(String(localized: "показано начало"))
                            .foregroundStyle(LAMColor.warning)
                    }
                }
                .font(LAMFont.mono(9))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
            }

            Spacer(minLength: 0)

            if attachment.kind == .document,
                let pages = attachment.pageCount,
                pages > 0
            {
                Text(String(localized: "\(pages) стр."))
                    .font(LAMFont.mono(9))
                    .foregroundStyle(LAMColor.textTertiary)
                    .layoutPriority(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(LAMColor.surface))
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.75))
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
