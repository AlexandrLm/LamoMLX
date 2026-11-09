import SwiftUI

/// Renders one parsed block. The layout is deliberately quiet: hierarchy comes
/// from font weight, spacing and a few subtle surfaces instead of borders and
/// saturated colors everywhere. The signal accent is reserved for the quote
/// bar; lists and code rely on weight and neutral surfaces.
struct MarkdownBlockView: View {
    let block: MarkdownBlock
    let compact: Bool
    let isSelectable: Bool
    /// A multi-file mini app owns the run action at message level; individual
    /// HTML blocks must not launch an app without their CSS and JavaScript.
    var suppressesMiniApp = false

    /// How far a bullet sits above the text baseline; scales with Dynamic Type.
    @ScaledMetric(relativeTo: .body) private var bulletLift: CGFloat = 5.5

    var body: some View {
        switch block.kind {
        case .paragraph(let text):
            inline(text, font: bodyFont, codeSize: bodyCodeSize)

        case .heading(let level, let text):
            inline(text, font: headingFont(level), codeSize: headingCodeSize(level))
                .padding(.top, headingTopPadding(level))
                .accessibilityAddTraits(.isHeader)

        case .bulletList(let items):
            list(items, ordered: false)

        case .numberedList(let items):
            list(items, ordered: true)

        case .quote(let text):
            quote(text)

        case .code(let language, let code):
            MarkdownCodeBlockView(
                language: language,
                filePath: block.filePath,
                code: code,
                compact: compact,
                isSelectable: isSelectable,
                isMiniAppPart: suppressesMiniApp
            )

        case .table(let table):
            MarkdownTableView(
                table: table,
                compact: compact,
                isSelectable: isSelectable
            )

        case .rule:
            rule
        }
    }

    // MARK: - Typography

    private var bodyFont: Font {
        compact ? .callout : .body
    }

    private var bodyCodeSize: CGFloat {
        compact ? 13.5 : 15
    }

    /// Headings are sized relative to the body text so they never end up
    /// smaller than the paragraph they introduce.
    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return compact ? .headline : .title2.weight(.bold)
        case 2: return compact ? .subheadline.weight(.semibold) : .title3.weight(.semibold)
        case 3: return compact ? .callout.weight(.semibold) : .headline
        default: return compact ? .footnote.weight(.semibold) : .body.weight(.semibold)
        }
    }

    private func headingCodeSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return compact ? 14 : 18
        case 2: return compact ? 13.5 : 16.5
        case 3: return compact ? 13 : 15
        default: return compact ? 12.5 : 14
        }
    }

    private func headingTopPadding(_ level: Int) -> CGFloat {
        switch level {
        case 1: return compact ? 8 : 12
        case 2: return compact ? 5 : 8
        case 3: return compact ? 2 : 4
        default: return compact ? 1 : 2
        }
    }

    private func inline(
        _ text: String,
        font: Font,
        codeSize: CGFloat? = nil,
        color: Color = LAMColor.textPrimary
    ) -> some View {
        Text(MarkdownInlineCache.attributed(text, codeSize: codeSize))
            .font(font)
            .foregroundStyle(color)
            .lineSpacing(compact ? 2.5 : 4)
            .selectableText(isSelectable)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Rule

    /// A line that fades toward both edges instead of ending abruptly.
    private var rule: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [.clear, LAMColor.border, LAMColor.border, .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 1)
            .padding(.vertical, 8)
            .accessibilityHidden(true)
    }

    // MARK: - Lists

    private func list(_ items: [MarkdownBlock.Item], ordered: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    listMarker(item: item, ordered: ordered, index: index)

                    inline(
                        item.text,
                        font: bodyFont,
                        codeSize: bodyCodeSize,
                        color: item.checked == true
                            ? LAMColor.textSecondary : LAMColor.textPrimary
                    )
                }
                .padding(.leading, CGFloat(item.depth) * (compact ? 14 : 18))
                .padding(.vertical, compact ? 0 : 1)
            }
        }
    }

    @ViewBuilder
    private func listMarker(
        item: MarkdownBlock.Item,
        ordered: Bool,
        index: Int
    ) -> some View {
        if let checked = item.checked {
            checkbox(checked: checked)
        } else if ordered {
            Text("\(item.number ?? (index + 1)).")
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(LAMColor.textSecondary)
                .frame(minWidth: 22, alignment: .trailing)
        } else {
            // `alignmentGuide` runs in a Sendable closure, so read the
            // main-actor property first and capture the value.
            let lift = bulletLift
            bullet(depth: item.depth)
                .frame(width: 12, height: 12)
                .alignmentGuide(.firstTextBaseline) { d in
                    d.height / 2 + lift
                }
        }
    }

    /// Task items use the system checkbox instead of a bullet or a number, the
    /// same way chat models expect `- [ ]` to read.
    private func checkbox(checked: Bool) -> some View {
        Image(systemName: checked ? "checkmark.square.fill" : "square")
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundStyle(checked ? LAMColor.textPrimary : LAMColor.textTertiary)
            .frame(width: 15, alignment: .center)
            .alignmentGuide(.firstTextBaseline) { d in
                d[.bottom] - (compact ? 2.5 : 3)
            }
            .accessibilityLabel(
                checked ? String(localized: "Выполнено") : String(localized: "Не выполнено")
            )
    }

    /// Drawn markers instead of font glyphs: even size in every typeface.
    /// Depth is encoded by fill, ring and square.
    @ViewBuilder
    private func bullet(depth: Int) -> some View {
        switch depth {
        case 0:
            Circle()
                .fill(LAMColor.textSecondary)
                .frame(width: 5, height: 5)
        case 1:
            Circle()
                .strokeBorder(LAMColor.textTertiary, lineWidth: 1.2)
                .frame(width: 6, height: 6)
        default:
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(LAMColor.textTertiary)
                .frame(width: 4.5, height: 4.5)
        }
    }

    // MARK: - Quote

    private func quote(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [LAMColor.accent.opacity(0.85), LAMColor.accent.opacity(0.3)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 3)

            // No italics: Cyrillic is synthesized and looks coarse.
            inline(
                text,
                font: .callout,
                codeSize: compact ? 13 : 14,
                color: LAMColor.textSecondary
            )
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 8 : 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LAMColor.accent.opacity(0.06))
        )
    }
}
