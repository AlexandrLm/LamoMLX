import SwiftUI

// The settings screens are lists of parameters: rows in a white group with a
// hairline between them. The group draws the lines, a row does not know its
// neighbours.

// MARK: - Group and row

/// Rows that belong together.
struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content

    private let shape = RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id {
                        LAMDivider().padding(.leading, LAMSpace.card)
                    }
                    row
                }
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .lamSurface(shape, fill: LAMColor.surface)
    }
}

extension View {
    /// The place of a row in a group that is too long to build at once.
    func settingsGroupRow(isFirst: Bool, isLast: Bool) -> some View {
        let top = isFirst ? LAMRadius.card : 0
        let bottom = isLast ? LAMRadius.card : 0
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)

        return self
            .overlay(alignment: .top) {
                if !isFirst { LAMDivider().padding(.leading, LAMSpace.card) }
            }
            .background(LAMColor.surface, in: shape)
            .clipShape(shape)
    }
}

struct SettingsRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .padding(.vertical, 12)
            .padding(.horizontal, LAMSpace.card)
    }
}

// MARK: - Head of a screen

/// What a screen is about and its state, before the parameters.
struct SettingsHeaderRow: View {
    let title: String
    let subtitle: String
    var status: String?
    /// A filled light, or an empty ring.
    var isActive = true
    var statusHelp: SettingsHelp?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LAMAdaptiveStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(LAMFont.title)
                    .foregroundStyle(LAMColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                Text(subtitle)
                    .font(LAMFont.note)
                    .foregroundStyle(LAMColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)

            if let status {
                HStack(spacing: 6) {
                    SettingsLight(isOn: isActive)
                    Text(status)
                        .font(LAMFont.label)
                        .foregroundStyle(LAMColor.textSecondary)
                        .contentTransition(.opacity)
                    if let statusHelp { SettingsInfoButton(help: statusHelp) }
                }
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 16)
    }
}

/// The small light of a state: filled when on, a ring when off.
struct SettingsLight: View {
    let isOn: Bool
    var tint: Color = LAMColor.accent

    var body: some View {
        Circle()
            .fill(isOn ? tint : .clear)
            .strokeBorder(isOn ? .clear : LAMColor.textTertiary, lineWidth: 1)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

// MARK: - Label

/// The name of a parameter with its explanation behind the question mark.
struct SettingsRowLabel: View {
    let title: String
    var help: SettingsHelp?
    /// A live value or a consequence of the setting.
    var detail: String?
    var isEnabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title)
                    .font(LAMFont.row)
                    .foregroundStyle(isEnabled ? LAMColor.textPrimary : LAMColor.textTertiary)

                if let help { SettingsInfoButton(help: help) }
            }

            if let detail {
                Text(detail)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textTertiary)
                    .contentTransition(.opacity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Controls

struct SettingsToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var help: SettingsHelp?
    var detail: String?
    var isEnabled = true

    var body: some View {
        SettingsRow {
            HStack(spacing: 12) {
                // The explanation stays available: it says why the row is off.
                SettingsRowLabel(
                    title: title, help: help, detail: detail, isEnabled: isEnabled)

                Spacer(minLength: 0)

                Toggle(title, isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(LAMColor.accent)
                    .disabled(!isEnabled)
            }
        }
    }
}

/// A choice from a menu, with the current one on the trailing edge.
struct SettingsMenuRow<Value: Hashable, Options: View>: View {
    let title: String
    var help: SettingsHelp?
    let value: String
    var isEnabled = true
    @Binding var selection: Value
    @ViewBuilder let options: Options

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SettingsRow {
            LAMAdaptiveStack {
                SettingsRowLabel(title: title, help: help)

                Spacer(minLength: 0)

                Menu {
                    Picker(title, selection: $selection) { options }
                } label: {
                    HStack(spacing: 4) {
                        Text(value)
                            .font(LAMFont.figure)
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)

                        Image(systemName: "chevron.up.chevron.down")
                            .font(LAMFont.icon(.small, .semibold))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                .menuStyle(.button)
                .buttonStyle(.plain)
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                .accessibilityLabel(title)
                .accessibilityValue(value)
            }
            .opacity(isEnabled ? 1 : LAMOpacity.disabled)
            .disabled(!isEnabled)
        }
    }
}

/// The value. Off the recommendation it turns signal green and becomes
/// a button that puts the recommended value back.
struct SettingsValue: View {
    let text: String
    var isDefault = true
    var onReset: (() -> Void)?

    var body: some View {
        if !isDefault, let onReset {
            Button(action: onReset) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(LAMFont.icon(.small, .bold))
                        .foregroundStyle(LAMColor.accent)
                    label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.lamText)
            .help(String(localized: "Вернуть значение по умолчанию"))
            .accessibilityLabel(String(localized: "Вернуть значение по умолчанию"))
            .accessibilityValue(text)
        } else {
            label
        }
    }

    private var label: some View {
        Text(text)
            .font(LAMFont.figure)
            .foregroundStyle(isDefault ? LAMColor.textPrimary : LAMColor.accent)
            .monospacedDigit()
            .contentTransition(.numericText())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// Bare minus and plus glyphs around a value: no capsule, just the marks.
struct SettingsStepper<Value: View>: View {
    let canDecrease: Bool
    let canIncrease: Bool
    let decrease: () -> Void
    let increase: () -> Void
    @ViewBuilder let value: Value

    var body: some View {
        HStack(spacing: 4) {
            glyph("minus", enabled: canDecrease, action: decrease)
                .accessibilityLabel(String(localized: "Уменьшить"))
            value
            glyph("plus", enabled: canIncrease, action: increase)
                .accessibilityLabel(String(localized: "Увеличить"))
        }
    }

    private func glyph(_ name: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(LAMFont.icon(.medium))
                .foregroundStyle(LAMColor.textPrimary)
                .opacity(enabled ? 1 : LAMOpacity.disabled)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.lamIcon)
        .disabled(!enabled)
    }
}

// MARK: - Sections

/// The heading over a group of rows or cards.
struct SettingsSectionLabel<Trailing: View>: View {
    let title: String
    var help: SettingsHelp?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        LAMAdaptiveStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(LAMFont.heading)
                    .foregroundStyle(LAMColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let help { SettingsInfoButton(help: help) }
            }

            Spacer(minLength: 0)

            trailing
                .font(LAMFont.note)
                .foregroundStyle(LAMColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 28)
        .padding(.bottom, 10)
    }
}

extension SettingsSectionLabel where Trailing == EmptyView {
    init(title: String, help: SettingsHelp? = nil) {
        self.init(title: title, help: help) { EmptyView() }
    }
}

/// The closing line of a screen: when changes apply, where files are kept.
struct SettingsFootnote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(LAMFont.caption)
            .foregroundStyle(LAMColor.textTertiary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 320)
            .frame(maxWidth: .infinity)
            .padding(.top, 20)
    }
}

/// A few figures side by side, separated by hairlines.
struct SettingsFigures: View {
    struct Item: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    let items: [Item]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            strip
            VStack(spacing: 0) {
                ForEach(items) { item in
                    HStack {
                        SettingsRowLabel(title: item.label)
                        Spacer(minLength: 8)
                        SettingsValue(text: item.value)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private var strip: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(LAMColor.border)
                        .frame(width: LAMStroke.hairline, height: 24)
                }
                VStack(spacing: 2) {
                    SettingsValue(text: item.value)
                    Text(item.label)
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
