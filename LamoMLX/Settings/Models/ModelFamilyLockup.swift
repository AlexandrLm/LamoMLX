import SwiftUI

/// How a model signs itself in every list: the publisher's avatar, the name,
/// one line under it and the size in large dots, which is what sets apart
/// models with the same name.
struct ModelFamilyLockup: View {
    enum Presence {
        case inUse
        case downloaded
        case available

        var sizeColor: Color {
            switch self {
            case .inUse: LAMColor.accent
            case .downloaded: LAMColor.textPrimary
            case .available: LAMColor.textTertiary
            }
        }
    }

    let family: ModelFamily
    let detail: String
    let presence: Presence
    var avatarSide: CGFloat = 44

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            HFAvatarBadge(author: family.author, side: avatarSide)

            VStack(alignment: .leading, spacing: 2) {
                Text(showsSizeMark ? family.nameParts.name : family.title)
                    .font(LAMFont.heading)
                    .foregroundStyle(LAMColor.textPrimary)

                Text(detail)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textSecondary)
            }
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)

            Spacer(minLength: 0)

            if showsSizeMark, let size = family.nameParts.size {
                ModelSizeMark(size: size, color: presence.sizeColor)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(family.title), \(detail)"))
    }

    /// Dots do not grow with the text, so the largest sizes keep the whole name.
    private var showsSizeMark: Bool { !typeSize.isAccessibilitySize }
}

/// "4B" in large dots.
struct ModelSizeMark: View {
    let size: String
    var color: Color = LAMColor.textPrimary

    var body: some View {
        DotMatrixText(text: size, dotSize: 2.7, spacing: 0.9, color: color)
            .accessibilityHidden(true)
    }
}
