import SwiftUI

/// Renders one parsed block. The layout is deliberately quiet: hierarchy comes
/// from font weight, spacing and a few subtle surfaces instead of borders and
/// saturated colors everywhere.
struct MarkdownBlockView: View {
    let block: MarkdownBlock
    let compact: Bool
    let isSelectable: Bool

    var body: some View {
        switch block.kind {
        case .paragraph(let text):
            inline(text, font: bodyFont, codeSize: bodyCodeSize)

        case .heading(let level, let text):
            inline(text, font: headingFont(level), codeSize: headingCodeSize(level))
                .padding(.top, headingTopPadding(level))

        case .bulletList(let items):
            list(items, ordered: false)

        case .numberedList(let items):
            list(items, ordered: true)

        case .quote(let text):
            quote(text)

        case .code(let language, let code):
            codeBlock(language: language, code: code)

        case .table(let header, let alignments, let rows):
            table(header: header, alignments: alignments, rows: rows)

        case .rule:
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
                .padding(.vertical, 4)
        }
    }

    // MARK: - Typography

    private var bodyFont: Font {
        compact ? .callout : .body
    }

    private var bodyCodeSize: CGFloat {
        compact ? 13.5 : 15
    }

    private var tableFont: Font {
        compact ? .footnote : .callout
    }

    private var tableHeaderFont: Font {
        compact ? .footnote.weight(.semibold) : .callout.weight(.semibold)
    }

    private var tableCodeSize: CGFloat {
        compact ? 12.5 : 13.5
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title3.weight(.bold)
        case 2: return .headline
        case 3: return .subheadline.weight(.semibold)
        default: return .footnote.weight(.semibold)
        }
    }

    private func headingCodeSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return 17
        case 2: return 16
        default: return 14
        }
    }

    private func headingTopPadding(_ level: Int) -> CGFloat {
        switch level {
        case 1: return 8
        case 2: return 6
        default: return 3
        }
    }

    private func inline(
        _ text: String,
        font: Font,
        codeSize: CGFloat? = nil,
        color: Color = .primary
    ) -> some View {
        Text(MarkdownInline.attributed(text, codeSize: codeSize))
            .font(font)
            .foregroundStyle(color)
            .lineSpacing(compact ? 2.5 : 4)
            .selectableText(isSelectable)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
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
                        codeSize: bodyCodeSize
                    )
                }
                .padding(.leading, CGFloat(item.depth) * (compact ? 14 : 18))
                .padding(.vertical, compact ? 0 : 1)
            }
        }
    }

    private func listMarker(
        item: MarkdownBlock.Item,
        ordered: Bool,
        index: Int
    ) -> some View {
        Text(markerText(item: item, ordered: ordered, index: index))
            .font(ordered ? .callout.weight(.medium) : .callout)
            .monospacedDigit()
            .foregroundStyle(
                ordered ? Color.secondary : Color.accentColor.opacity(0.75)
            )
            .frame(
                width: ordered ? 26 : 12,
                alignment: ordered ? .trailing : .center
            )
    }

    private func markerText(
        item: MarkdownBlock.Item,
        ordered: Bool,
        index: Int
    ) -> String {
        if ordered {
            return "\(item.number ?? (index + 1))."
        }

        switch item.depth {
        case 0: return "•"
        case 1: return "◦"
        case 2: return "▪"
        default: return "·"
        }
    }

    // MARK: - Quote

    private func quote(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.accentColor.opacity(0.55))
                .frame(width: 3)

            inline(
                text,
                font: .callout.italic(),
                codeSize: compact ? 13 : 14,
                color: .secondary
            )
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 8 : 10)
        .background(
            Color.primary.opacity(0.03),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }

    // MARK: - Code

    private func codeBlock(language: String?, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "curlybraces")
                    .font(.system(size: 10, weight: .semibold))

                Text(
                    language.flatMap { $0.isEmpty ? nil : $0 }?.uppercased()
                        ?? "CODE"
                )
                .font(.caption2.weight(.semibold))
                .tracking(0.7)

                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.045))

            Divider()
                .opacity(0.45)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code.isEmpty ? " " : code)
                    .font(
                        .system(
                            size: compact ? 12.5 : 13.5,
                            design: .monospaced
                        )
                    )
                    .lineSpacing(3.5)
                    .selectableText(isSelectable)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
        }
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07))
        )
    }

    // MARK: - Tables

    private func table(
        header: [String],
        alignments: [MarkdownTableAlignment],
        rows: [[String]]
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(header.indices, id: \.self) { column in
                        tableCell(
                            header[column],
                            font: tableHeaderFont,
                            alignment: alignment(column, in: alignments),
                            background: Color.accentColor.opacity(0.065)
                        )
                    }
                }

                Divider()
                    .gridCellColumns(max(header.count, 1))

                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(header.indices, id: \.self) { column in
                            tableCell(
                                column < rows[row].count ? rows[row][column] : "",
                                font: tableFont,
                                alignment: alignment(column, in: alignments),
                                background: row.isMultiple(of: 2)
                                    ? Color.primary.opacity(0.022) : Color.clear
                            )
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .background(
            Color.primary.opacity(0.02),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07))
        )
    }

    private func tableCell(
        _ text: String,
        font: Font,
        alignment: MarkdownTableAlignment,
        background: Color
    ) -> some View {
        Text(MarkdownInline.attributed(text, codeSize: tableCodeSize))
            .font(font)
            .multilineTextAlignment(alignment.textAlignment)
            .lineSpacing(compact ? 2 : 3)
            .frame(minWidth: 64, alignment: alignment.frameAlignment)
            .padding(.horizontal, 12)
            .padding(.vertical, compact ? 7 : 9)
            .background(background)
            .selectableText(isSelectable)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func alignment(
        _ column: Int,
        in alignments: [MarkdownTableAlignment]
    ) -> MarkdownTableAlignment {
        column < alignments.count ? alignments[column] : .leading
    }
}

private extension MarkdownTableAlignment {
    var textAlignment: TextAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

private extension View {
    /// Selection is costly on views that change on every token, so it is only
    /// enabled once a message has finished streaming.
    @ViewBuilder
    func selectableText(_ isSelectable: Bool) -> some View {
        if isSelectable {
            textSelection(.enabled)
        } else {
            textSelection(.disabled)
        }
    }
}
