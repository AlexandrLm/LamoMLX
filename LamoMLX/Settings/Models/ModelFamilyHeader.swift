import SwiftUI

/// Who a model is, on top of its page: the avatar, the name, what it is for and
/// one line of facts.
struct ModelFamilyHeader: View {
    let family: ModelFamily
    let facts: [String]
    let isInUse: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ZStack(alignment: .leading) {
            // Signature faint dot grid behind the model identity.
            LAMDotField(spacing: 18, dotDiameter: 1.35)
                .frame(height: 84)
                .opacity(0.65)
                .padding(.horizontal, -16)
                .padding(.vertical, -12)

            HStack(alignment: .center, spacing: 12) {
                HFAvatarBadge(author: family.author, side: 54)

                VStack(alignment: .leading, spacing: 2) {
                    Text(typeSize.isAccessibilitySize ? family.title : family.nameParts.name)
                        .font(LAMFont.title)
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                        .accessibilityLabel(family.title)

                    Text(family.tagline)
                        .font(LAMFont.note)
                        .foregroundStyle(LAMColor.textSecondary)

                    Text(facts.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textTertiary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

                if !typeSize.isAccessibilitySize, let size = family.nameParts.size {
                    ModelSizeMark(
                        size: size, color: isInUse ? LAMColor.accent : LAMColor.textPrimary)
                }
            }
            .padding(.vertical, 6)
        }
    }
}
