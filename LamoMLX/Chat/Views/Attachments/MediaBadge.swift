import SwiftUI

/// What a picture stands for: a page of a PDF or a photo read as text. White
/// on a dark plate, because the picture under it can be of any colour.
struct MediaBadge: View {
    let icon: String
    let title: String
    var detail: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(LAMFont.icon(.tiny, .semibold))
            Text(title)
                .font(LAMFont.badge)
            if let detail {
                Text(detail)
                    .font(LAMFont.caption)
            }
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(.black.opacity(0.6), in: Capsule())
        .padding(4)
        .accessibilityHidden(true)
    }

    static let ocr = MediaBadge(icon: "text.viewfinder", title: "OCR")

    static func pdf(pages: Int?) -> MediaBadge {
        MediaBadge(
            icon: "doc.richtext", title: "PDF",
            detail: pages.flatMap { $0 > 0 ? String(localized: "\($0) стр.") : nil })
    }
}
