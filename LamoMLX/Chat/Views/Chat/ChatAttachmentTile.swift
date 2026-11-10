import SwiftUI

/// One attachment in the composer or the transcript.
///
/// Photos render as thumbnails. A PDF uses its first rendered page as the
/// preview and keeps a small page badge. Text and code files use a quiet file
/// card with the extension, name and size — the content itself stays out of
/// the bubble.
struct ChatAttachmentTile: View {
    enum Size: Equatable {
        case compact
        case large

        var side: CGFloat {
            switch self {
            case .compact: return 60
            case .large: return 156
            }
        }

        var radius: CGFloat {
            switch self {
            case .compact: return 14
            case .large: return 12
            }
        }
    }

    let attachment: ChatAttachment
    var size: Size = .compact
    var onRemove: (() -> Void)?

    private var side: CGFloat { size.side }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            content
                .frame(width: side, height: side)
                .clipShape(
                    RoundedRectangle(cornerRadius: size.radius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: size.radius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.75)
                )
                .contentShape(
                    RoundedRectangle(cornerRadius: size.radius, style: .continuous))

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
                    pageBadge
                } else if attachment.isOCRImage {
                    ocrBadge
                }
            }
        } else {
            fileCard
        }
    }

    private var fileCard: some View {
        ZStack {
            LinearGradient(
                colors: [LAMColor.surfaceMuted, LAMColor.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: size == .compact ? 3 : 7) {
                Image(systemName: iconName)
                    .font(
                        .system(
                            size: size == .compact ? 16 : 28,
                            weight: .regular))
                    .foregroundStyle(LAMColor.textSecondary)

                Text(attachment.extensionLabel)
                    .font(
                        LAMFont.micro(size == .compact ? 8 : 13)
                    )
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                Text(attachment.name)
                    .font(size == .compact ? LAMFont.micro(7) : LAMFont.label(11))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(size == .compact ? 1 : 2)
                    .truncationMode(.middle)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, size == .compact ? 3 : 8)

                if size == .large {
                    Text(attachment.byteCaption)
                        .font(LAMFont.mono(9))
                        .foregroundStyle(LAMColor.textTertiary)

                    if attachment.isTruncated {
                        Text(String(localized: "показано начало"))
                            .font(LAMFont.micro(8))
                            .foregroundStyle(LAMColor.warning)
                            .lineLimit(1)
                    }
                }
            }
            .padding(size == .compact ? 4 : 12)
        }
    }

    private var ocrBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: "text.viewfinder")
                .font(.system(size: size == .compact ? 8 : 9, weight: .semibold))

            Text("OCR")
                .font(LAMFont.micro(size == .compact ? 8 : 9))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, size == .compact ? 5 : 7)
        .padding(.vertical, size == .compact ? 2 : 4)
        .background(.black.opacity(0.62), in: Capsule())
        .padding(size == .compact ? 4 : 7)
        .accessibilityHidden(true)
    }

    private var pageBadge: some View {
        VStack(alignment: .leading, spacing: size == .large ? 2 : 0) {
            if size == .large {
                Text(attachment.name)
                    .font(LAMFont.micro(9))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack(spacing: 4) {
                Text("PDF")
                    .font(LAMFont.micro(size == .compact ? 8 : 10))
                    .foregroundStyle(.white)
                if let pages = attachment.pageCount, size == .large {
                    Text(String(localized: "\(pages) стр."))
                        .font(LAMFont.mono(9))
                        .foregroundStyle(.white.opacity(0.82))
                }
            }
        }
        .frame(
            maxWidth: size == .large ? side - 14 : nil,
            alignment: .leading)
        .padding(.horizontal, size == .compact ? 5 : 7)
        .padding(.vertical, size == .compact ? 2 : 4)
        .background(
            LinearGradient(
                colors: [.black.opacity(0.72), .black.opacity(0.42)],
                startPoint: .bottom,
                endPoint: .top
            ),
            in: RoundedRectangle(cornerRadius: size == .compact ? 8 : 6)
        )
        .padding(size == .compact ? 4 : 7)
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
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 19, height: 19)
                .background(.black.opacity(0.55), in: Circle())
                .background(.ultraThinMaterial, in: Circle())
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(AttachmentRemoveButtonStyle())
        .accessibilityLabel(String(localized: "Удалить вложение"))
    }
}

private struct AttachmentRemoveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}
