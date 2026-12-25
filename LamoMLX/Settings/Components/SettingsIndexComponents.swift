import SwiftUI

// MARK: - Quick modes

/// One-tap mode switch for the settings index: a tile with an icon, the mode
/// name, a live caption and a signal light. The active tile fills with a
/// fading dot texture in the signal color, so "on" reads from across the
/// room without a second colour or a system switch.
struct SettingsModeToggleStyle: ToggleStyle {
    let icon: String
    let caption: String

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            SettingsModeTile(
                icon: icon,
                caption: caption,
                isOn: configuration.isOn,
                label: configuration.label
            )
        }
        .buttonStyle(.lamCard)
        .sensoryFeedback(.selection, trigger: configuration.isOn)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(
            configuration.isOn ? String(localized: "Вкл") : String(localized: "Выкл")
        )
    }
}

private struct SettingsModeTile<Label: View>: View {
    let icon: String
    let caption: String
    let isOn: Bool
    let label: Label

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(LAMFont.icon(.large))
                    .foregroundStyle(isOn ? LAMColor.accent : LAMColor.textSecondary)

                Spacer(minLength: 8)

                SettingsLight(isOn: isOn)
            }
            .frame(height: 20)

            VStack(alignment: .leading, spacing: 2) {
                label
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)

                Text(caption)
                    .lamCaption()
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .lineLimit(1)
        }
        .padding(LAMSpace.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                shape.fill(isOn ? LAMColor.wash(LAMColor.accent, 0.06) : LAMColor.surface)

                if isOn {
                    LAMDotGrid(spacing: 5, dotDiameter: 1.2)
                        .fill(LAMColor.accent.opacity(0.35))
                        .mask {
                            LinearGradient(
                                colors: [.clear, .black.opacity(0.25), .black],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        }
                        .clipShape(shape)
                        .transition(.opacity)
                }
            }
        }
        .overlay {
            shape.strokeBorder(
                isOn ? LAMColor.accent.opacity(0.85) : LAMColor.border,
                lineWidth: isOn ? LAMStroke.selected : LAMStroke.hairline
            )
        }
        .contentShape(shape)
        .lamAnimation(LAMMotion.fade, value: isOn)
    }
}

// MARK: - Rows

/// A row that opens another screen: title with a trailing value and an arrow,
/// a live detail (text, values or a meter) under it. The value lives on the
/// index so most screens never need to be opened just to check. Goes into a
/// `NavigationLink` or `Link` with `.settingsLink()`.
struct SettingsIndexRow<Trailing: View, Detail: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    private let trailing: Trailing
    private let detail: Detail

    init(
        title: String,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder detail: () -> Detail
    ) {
        self.title = title
        self.trailing = trailing()
        self.detail = detail()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(title)
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)

                Spacer(minLength: 8)

                // At the largest text sizes the value would leave the title
                // three letters, so it goes to its own line.
                if !typeSize.isAccessibilitySize { styledTrailing }

                LAMDisclosureIndicator()
            }

            if typeSize.isAccessibilitySize { styledTrailing }

            detail
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .settingsLinkLabel()
    }

    private var styledTrailing: some View {
        trailing
            .font(LAMFont.mono)
            .foregroundStyle(LAMColor.textTertiary)
            .lineLimit(1)
    }
}

extension SettingsIndexRow where Trailing == EmptyView {
    init(title: String, @ViewBuilder detail: () -> Detail) {
        self.init(title: title, trailing: { EmptyView() }, detail: detail)
    }
}

extension SettingsIndexRow where Trailing == EmptyView, Detail == EmptyView {
    init(title: String) {
        self.init(title: title, trailing: { EmptyView() }, detail: { EmptyView() })
    }
}

extension View {
    /// Insets of a tappable row. The highlight reaches past the text on both
    /// sides, so the text itself stays on the line of the other rows.
    func settingsLinkLabel() -> some View {
        frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
    }

    /// Press feedback and the hairline under a tappable row.
    func settingsLink(showsDivider: Bool = true) -> some View {
        VStack(spacing: 0) {
            buttonStyle(.lamRow(in: .rounded(LAMRadius.control)))
                .padding(.horizontal, -8)

            if showsDivider { LAMDivider() }
        }
    }
}

/// Secondary line of an index row: one line of quiet text.
struct SettingsIndexCaption: View {
    let text: String

    var body: some View {
        Text(text)
            .font(LAMFont.note)
            .foregroundStyle(LAMColor.textTertiary)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

/// Technical values as label/value pairs: the label recedes, the number
/// stays in front. Used for sampling parameters on the index.
struct SettingsValueLine: View {
    struct Item: Hashable {
        let key: String
        let value: String
    }

    let items: [Item]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(items)
            line(Array(items.dropLast()))
        }
        .font(LAMFont.data)
        .monospacedDigit()
    }

    private func line(_ items: [Item]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                if index > 0 {
                    Circle()
                        .fill(LAMColor.textTertiary)
                        .frame(width: 2, height: 2)
                }

                HStack(spacing: 4) {
                    if !item.key.isEmpty {
                        Text(item.key)
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    Text(item.value)
                        .foregroundStyle(LAMColor.textPrimary)
                }
                .fixedSize()
            }
        }
    }
}

/// Status word with a signal dot, for rows whose state is worth a glance:
/// "Custom", "Downloading".
struct SettingsSignalLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            SettingsLight(isOn: true)

            Text(text)
                .font(LAMFont.label)
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
        }
    }
}
