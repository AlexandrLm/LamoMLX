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
    /// The last block of a streaming answer: unclosed `**`, backticks and
    /// half-written links are completed so they never flash as raw syntax.
    var isLive = false
    /// Text color of prose; quotes render their nested blocks muted.
    var textColor: Color = LAMColor.textPrimary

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
            list(items)

        case .numberedList(let items):
            list(items)

        case .quote(let text):
            quote(text)

        case .callout(let kind, let title, let text):
            callout(kind, title: title, text: text)

        case .math(let latex):
            math(latex)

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
        color: Color? = nil
    ) -> some View {
        // The growing end of an answer is different on every update: caching it
        // would only push finished paragraphs out of the cache.
        let content =
            isLive
            ? MarkdownInline.attributed(
                MarkdownInlineSource.closingOpenDelimiters(text), codeSize: codeSize)
            : MarkdownInlineCache.attributed(text, codeSize: codeSize)
        return Text(content)
            .font(font)
            .foregroundStyle(color ?? textColor)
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

    private func list(_ items: [MarkdownBlock.Item]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // Nested lists may mix kinds, so the item decides.
                    listMarker(item: item, ordered: item.number != nil, index: index)

                    inline(
                        item.text,
                        font: bodyFont,
                        codeSize: bodyCodeSize,
                        color: item.checked == true ? LAMColor.textSecondary : nil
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
            Text(verbatim: "\(item.number ?? (index + 1)).")
                .font(bodyFont.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(LAMColor.textSecondary)
                .frame(minWidth: compact ? 18 : 22, alignment: .trailing)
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
            .font(LAMFont.icon(.regular))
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
            nested(text, color: LAMColor.textSecondary)
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 8 : 10)
        .background(
            RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                .fill(LAMColor.accent.opacity(0.06))
        )
    }

    /// Quote and callout bodies are Markdown of their own: a single paragraph
    /// stays one `Text`, anything richer renders as nested blocks.
    @ViewBuilder
    private func nested(_ text: String, color: Color) -> some View {
        let blocks = MarkdownNestedCache.blocks(for: text)
        if blocks.count == 1, case .paragraph(let paragraph) = blocks[0].kind {
            inline(paragraph, font: nestedFont, codeSize: nestedCodeSize, color: color)
        } else {
            VStack(alignment: .leading, spacing: compact ? 6 : 8) {
                ForEach(blocks) { block in
                    MarkdownBlockView(
                        block: block,
                        compact: true,
                        isSelectable: isSelectable,
                        suppressesMiniApp: true,
                        isLive: isLive && block.id == blocks.last?.id,
                        textColor: color
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var nestedFont: Font { LAMFont.body }

    private var nestedCodeSize: CGFloat { compact ? 13 : 14 }

    // MARK: - Callout

    private func callout(_ kind: MarkdownCallout, title: String?, text: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
        let tint = kind.tint

        return VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            HStack(spacing: 8) {
                Image(systemName: kind.symbol)
                    .font(LAMFont.icon(.regular, .semibold))
                    .accessibilityHidden(true)

                Text(MarkdownInlineCache.attributed(title ?? kind.title, codeSize: nestedCodeSize))
                    .font(LAMFont.rowTitle)
            }
            .foregroundStyle(tint)
            .accessibilityAddTraits(.isHeader)

            if !text.isEmpty {
                nested(text, color: LAMColor.textPrimary)
            }
        }
        .padding(.leading, compact ? 13 : 15)
        .padding(.trailing, compact ? 10 : 12)
        .padding(.vertical, compact ? 9 : 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(tint.opacity(0.08)))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(tint)
                .frame(width: 3)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(tint.opacity(0.22), lineWidth: LAMStroke.hairline))
        .accessibilityElement(children: .contain)
    }

    // MARK: - Math

    /// Display math is centered like in a textbook. A formula wider than the
    /// column scrolls on its own instead of wrapping mid-expression.
    private func math(_ latex: String) -> some View {
        let rendered = MarkdownMath.render(latex)
        let formula = Text(verbatim: rendered)
            .font(.system(compact ? .callout : .title3, design: .serif))
            .foregroundStyle(textColor)
            .multilineTextAlignment(.center)
            .lineSpacing(5)
            .selectableText(isSelectable)
            .fixedSize()
            .padding(.vertical, compact ? 4 : 6)

        return ViewThatFits(in: .horizontal) {
            formula
                .frame(maxWidth: .infinity)

            ScrollView(.horizontal) {
                formula.padding(.horizontal, 2)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .accessibilityLabel(Text(verbatim: rendered))
    }
}

// MARK: - Callout style

private extension MarkdownCallout {
    var title: String {
        switch self {
        case .note: return String(localized: "Примечание")
        case .tip: return String(localized: "Совет")
        case .important: return String(localized: "Важно")
        case .warning: return String(localized: "Внимание")
        case .caution: return String(localized: "Осторожно")
        }
    }

    var symbol: String {
        switch self {
        case .note: return "info.circle.fill"
        case .tip: return "lightbulb.fill"
        case .important: return "exclamationmark.bubble.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .caution: return "exclamationmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .note: return LAMColor.textSecondary
        case .tip, .important: return LAMColor.accent
        case .warning: return LAMColor.warning
        case .caution: return LAMColor.danger
        }
    }
}

// MARK: - Nested parse cache

/// Quote and callout bodies are reparsed on every render; during streaming
/// that is every flush, so completed bodies are memoized.
@MainActor
enum MarkdownNestedCache {
    private static var values: [String: [MarkdownBlock]] = [:]
    private static var order: [String] = []

    static func blocks(for source: String) -> [MarkdownBlock] {
        if let cached = values[source] { return cached }

        let blocks = MarkdownParser.parse(source)
        values[source] = blocks
        order.append(source)
        if order.count > 120 {
            for key in order.prefix(60) {
                values[key] = nil
            }
            order.removeFirst(60)
        }
        return blocks
    }
}

/// Finished blocks of a streaming answer stay as they are: only the last one
/// is evaluated again.
extension MarkdownBlockView: Equatable {
    static func == (lhs: MarkdownBlockView, rhs: MarkdownBlockView) -> Bool {
        lhs.block == rhs.block
            && lhs.compact == rhs.compact
            && lhs.isSelectable == rhs.isSelectable
            && lhs.suppressesMiniApp == rhs.suppressesMiniApp
            && lhs.isLive == rhs.isLive
            && lhs.textColor == rhs.textColor
    }
}
