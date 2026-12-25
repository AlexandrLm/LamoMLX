import SwiftUI

// MARK: - Quick modes

/// One-tap mode switch for the settings index: an icon in a circle, the mode
/// name and what it does now. The circle fills with the signal color when the
/// mode is on, like the switches of Control Center.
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
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(LAMFont.icon(.large))
                .foregroundStyle(isOn ? LAMColor.onSignal : LAMColor.textSecondary)
                .frame(width: 40, height: 40)
                .background(isOn ? LAMColor.signal : LAMColor.surfaceMuted, in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                label
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)

                Text(caption)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lamSurface(shape, fill: LAMColor.surface)
        .contentShape(shape)
        .lamAnimation(LAMMotion.fade, value: isOn)
    }
}

// MARK: - Rows

/// A row that opens another screen: title with a trailing value and an arrow,
/// a live detail (text, values or a meter) under it. The value lives on the
/// index so most screens never need to be opened just to check. Goes into a
/// `NavigationLink` or `Link` with `.buttonStyle(.lamRow)`.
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
            .font(LAMFont.caption)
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
    /// Insets of a tappable row, the same as `SettingsRow`, inside the area
    /// that lights up.
    func settingsLinkLabel() -> some View {
        frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .padding(.vertical, 12)
            .padding(.horizontal, LAMSpace.card)
            .contentShape(Rectangle())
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
