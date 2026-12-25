import SwiftUI

/// One place to take an attachment from: a dot pictogram, a name and what is
/// inside. At the largest text sizes the tile lies down into a row.
struct AttachmentSourceTile: View {
    let icon: DotMatrixIcon.Name
    let title: String
    let subtitle: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    private let shape = RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)

    var body: some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(spacing: 16))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))

        Button(action: action) {
            layout {
                DotMatrixIcon(name: icon)
                    .frame(width: 36, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(LAMFont.rowTitle)
                        .foregroundStyle(LAMColor.textPrimary)
                    Text(subtitle)
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textSecondary)
                }
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .lamSurface(shape, fill: LAMColor.surface)
            .contentShape(shape)
        }
        .buttonStyle(.lamCard)
        .opacity(isEnabled ? 1 : LAMOpacity.disabled)
        .accessibilityElement(children: .combine)
    }
}
