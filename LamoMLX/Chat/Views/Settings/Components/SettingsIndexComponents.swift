import SwiftUI

// MARK: - Section label

/// Section heading of the settings index, set in the dot-matrix face. It is
/// the one place on the screen where the brand type speaks, so it stays small
/// and quiet: tertiary dots, no rule, no trailing content.
struct SettingsDotLabel: View {
    let title: String

    var body: some View {
        DotMatrixText(
            text: title,
            dotSize: 1.6,
            spacing: 0.75,
            color: LAMColor.textSecondary
        )
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }
}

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
        .buttonStyle(LAMPressableStyle(scale: 0.97, pressedOpacity: 0.9))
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
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isOn ? LAMColor.accent : LAMColor.textSecondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                label
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(caption)
                    .font(LAMFont.micro(10))
                    .tracking(0.6)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 4)

            light
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity)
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
                lineWidth: isOn ? 1 : 0.75
            )
        }
        .contentShape(shape)
        .lamAnimation(.easeOut(duration: 0.2), value: isOn)
    }

    /// Filled signal when on, an empty ring when off: the same light the
    /// wordmark and the phase line use.
    @ViewBuilder
    private var light: some View {
        if isOn {
            LAMSignalDot(diameter: 8)
        } else {
            Circle()
                .strokeBorder(LAMColor.textTertiary, lineWidth: 1)
                .frame(width: 8, height: 8)
        }
    }
}

// MARK: - Rows

/// Row of the settings index: title with a trailing value and chevron on the
/// first line, a live detail (text, values or a meter) under it. The value
/// lives on the index so most screens never need to be opened just to check.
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
                    .font(.system(.body, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)

                Spacer(minLength: 8)

                // At the largest text sizes the value would leave the title
                // three letters, so it goes to its own line.
                if !typeSize.isAccessibilitySize { styledTrailing }

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LAMColor.textTertiary)
            }

            if typeSize.isAccessibilitySize { styledTrailing }

            detail
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private var styledTrailing: some View {
        trailing
            .font(LAMFont.mono(11))
            .foregroundStyle(LAMColor.textTertiary)
            .lineLimit(1)
    }
}

extension SettingsIndexRow where Trailing == EmptyView {
    init(title: String, @ViewBuilder detail: () -> Detail) {
        self.init(title: title, trailing: { EmptyView() }, detail: detail)
    }
}

/// Secondary line of an index row: one line of quiet text.
struct SettingsIndexCaption: View {
    let text: String
    var monospaced = false

    var body: some View {
        Text(text)
            .font(monospaced ? LAMFont.mono(11) : .system(.footnote))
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
        .font(LAMFont.data(12))
        .monospacedDigit()
    }

    private func line(_ items: [Item]) -> some View {
        HStack(spacing: 7) {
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
            Circle()
                .fill(LAMColor.accent)
                .frame(width: 5, height: 5)

            Text(text)
                .font(.system(.footnote, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
        }
    }
}
