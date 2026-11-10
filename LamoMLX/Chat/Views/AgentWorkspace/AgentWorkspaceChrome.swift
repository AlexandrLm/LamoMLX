import SwiftUI

/// The quiet caption row that opens a workspace pane. It reuses the
/// `CardSectionLabel` vocabulary from settings and metrics, so the workspace
/// reads as another part of the app rather than its own screen.
struct AgentSectionHeader<Accessory: View>: View {
    let title: String
    let count: Int?
    private let accessory: Accessory

    init(
        title: String,
        count: Int? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.count = count
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 7) {
            CardSectionLabel(title: title)

            if let count {
                LAMBadge(
                    text: "\(count)",
                    tint: LAMColor.textTertiary,
                    fill: .solid(LAMColor.surfaceMuted),
                    borderTint: .clear,
                    size: .compact,
                    uppercase: false,
                    tracking: 0
                )
                .monospacedDigit()
                .accessibilityHidden(true)
            }

            Spacer(minLength: 8)

            accessory
        }
    }
}

extension AgentSectionHeader where Accessory == EmptyView {
    init(title: String, count: Int? = nil) {
        self.init(title: title, count: count) { EmptyView() }
    }
}

/// Centered placeholder shared by the tree, changes and run panes. The icon
/// sits on the same muted plate the rest of the app uses for quiet surfaces.
struct AgentEmptyPane: View {
    let icon: String
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                    .fill(LAMColor.surfaceMuted)

                RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                    .strokeBorder(LAMColor.border, lineWidth: 0.75)

                Image(systemName: icon)
                    .font(.system(size: 19, weight: .light))
                    .foregroundStyle(LAMColor.textSecondary)
            }
            .frame(width: 46, height: 46)

            VStack(spacing: 3) {
                Text(title)
                    .font(LAMFont.label(12))
                    .foregroundStyle(LAMColor.textPrimary)

                if let subtitle {
                    Text(subtitle)
                        .font(LAMFont.mono(9))
                        .foregroundStyle(LAMColor.textTertiary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
