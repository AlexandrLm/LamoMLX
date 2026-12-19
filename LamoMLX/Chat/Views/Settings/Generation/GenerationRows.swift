import SwiftUI

// MARK: - Row

/// One line of the generation screen: no card, a hairline under it. Every
/// control on the screen is one of these, so the page reads as a single list.
struct GenerationRow<Content: View>: View {
    var showsDivider = true
    private let content: Content

    init(showsDivider: Bool = true, @ViewBuilder content: () -> Content) {
        self.showsDivider = showsDivider
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(minHeight: 30)
                .padding(.vertical, 11)

            if showsDivider {
                LAMDivider()
            }
        }
    }
}

// MARK: - Label

/// Row title that opens its explanation when tapped. The screen carries no
/// question-mark buttons; the label itself is the way in.
struct GenerationLabel: View {
    let title: String
    var help: SettingsHelp?
    /// Quiet variant for status words that sit on the trailing edge.
    var isSecondary = false

    @State private var showsHelp = false

    var body: some View {
        if let help {
            Button {
                showsHelp.toggle()
            } label: {
                text
            }
            .buttonStyle(.plain)
            .accessibilityHint(String(localized: "Пояснение к настройке"))
            .popover(isPresented: $showsHelp, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(help.title)
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(help.text)
                        .font(.system(.footnote))
                        .foregroundStyle(LAMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(width: 280, alignment: .leading)
                #if os(iOS)
                    .presentationCompactAdaptation(.popover)
                #endif
            }
        } else {
            text
        }
    }

    private var text: some View {
        Text(title)
            .font(isSecondary ? .system(.footnote, weight: .medium) : .system(.callout))
            .foregroundStyle(isSecondary ? LAMColor.textSecondary : LAMColor.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .contentShape(Rectangle())
    }
}

// MARK: - Value

/// Monospaced value. Off the recommendation it turns signal green and becomes
/// a button that puts the recommended value back.
struct GenerationValue: View {
    let text: String
    var isDefault = true
    var onReset: (() -> Void)?

    var body: some View {
        if !isDefault, let onReset {
            Button(action: onReset) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 9, weight: .bold))
                    label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Вернуть значение по умолчанию"))
            .accessibilityValue(text)
        } else {
            label
        }
    }

    private var label: some View {
        Text(text)
            .font(.system(.callout, design: .monospaced, weight: .medium))
            .foregroundStyle(isDefault ? LAMColor.textPrimary : LAMColor.accent)
            .monospacedDigit()
            .contentTransition(.numericText())
            .lineLimit(1)
    }
}

// MARK: - Stepper

/// Bare minus and plus glyphs around a value: no capsule, just the marks.
struct GenerationStepper<Value: View>: View {
    let canDecrease: Bool
    let canIncrease: Bool
    let decrease: () -> Void
    let increase: () -> Void
    private let value: Value

    init(
        canDecrease: Bool,
        canIncrease: Bool,
        decrease: @escaping () -> Void,
        increase: @escaping () -> Void,
        @ViewBuilder value: () -> Value
    ) {
        self.canDecrease = canDecrease
        self.canIncrease = canIncrease
        self.decrease = decrease
        self.increase = increase
        self.value = value()
    }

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
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(enabled ? LAMColor.textPrimary : LAMColor.textTertiary.opacity(0.5))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(LAMPressableStyle(shape: .circle, highlight: LAMColor.surfaceMuted, scale: 0.9))
        .disabled(!enabled)
    }
}

// MARK: - Section label

/// Dot-matrix section heading with optional trailing content on the same
/// baseline, flush with the rows.
struct GenerationSectionLabel<Trailing: View>: View {
    let title: String
    private let trailing: Trailing

    init(title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 8) {
                DotMatrixText(
                    text: title,
                    dotSize: 1.6,
                    spacing: 0.75,
                    color: LAMColor.textSecondary
                )
                .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 8)

                trailing
            }
            .padding(.top, 26)
            .padding(.bottom, 10)

            LAMDivider()
        }
    }
}

extension GenerationSectionLabel where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

// MARK: - Sampling histogram

/// The candidate distribution drawn in dots: one column per candidate token,
/// as tall as its probability. Kept candidates glow, the cut tail fades.
/// Illustrative, from `SamplingDistribution`, not a readout of the model.
struct SamplingDotHistogram: View {
    let distribution: SamplingDistribution

    private static let rows = 7
    private static let dot: CGFloat = 2.4
    private static let gap: CGFloat = 1.5

    var body: some View {
        let pitch = Self.dot + Self.gap
        let width = CGFloat(distribution.bars.count) * pitch - Self.gap
        let height = CGFloat(Self.rows) * pitch - Self.gap

        Canvas { canvas, size in
            var kept = Path()
            var cut = Path()

            for (column, bar) in distribution.bars.enumerated() {
                let filled = max(1, Int((bar.fraction * CGFloat(Self.rows)).rounded()))
                for row in 0..<filled {
                    let rect = CGRect(
                        x: CGFloat(column) * pitch,
                        y: size.height - CGFloat(row + 1) * pitch + Self.gap,
                        width: Self.dot,
                        height: Self.dot
                    )
                    if bar.isRetained { kept.addEllipse(in: rect) } else { cut.addEllipse(in: rect) }
                }
            }

            canvas.fill(cut, with: .color(LAMColor.textTertiary.opacity(0.6)))
            canvas.fill(kept, with: .color(LAMColor.accent))
        }
        .frame(width: width, height: height)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Форма выборки"))
        .accessibilityValue(
            String(
                localized:
                    "\(distribution.title). \(distribution.retainedCount) из \(distribution.candidateCount) вариантов проходят фильтры."
            )
        )
    }
}
