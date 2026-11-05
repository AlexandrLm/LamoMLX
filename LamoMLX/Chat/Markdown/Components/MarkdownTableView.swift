import SwiftUI

/// Mobile-first table renderer.
///
/// A table on a phone cannot stay a real grid: six columns and long Russian
/// values force horizontal scrolling, which is the worst possible gesture
/// inside a chat. On compact widths every row becomes a card with column
/// labels; on a wide sheet the same data renders as a quiet grid. Nothing ever
/// scrolls horizontally.
struct MarkdownTableView: View {
    let table: MarkdownTable
    let compact: Bool
    let isSelectable: Bool

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var tableWidth: CGFloat = 0

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
    }

    var body: some View {
        Group {
            if prefersCards {
                cardTable
            } else {
                wideTable
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// A compact phone, a very wide table and prose-heavy cells all read
    /// better as records. A grid is only used when it can breathe.
    private var prefersCards: Bool {
        guard !table.isEmpty else { return false }
        return horizontalSizeClass == .compact
            || table.columnCount > 5
            || hasLongContent
    }

    private var hasLongContent: Bool {
        table.header.contains { $0.count > 60 }
            || table.rows.contains { row in row.contains { $0.count > 90 } }
    }

    // MARK: - Wide grid

    private var wideTable: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(table.header.indices, id: \.self) { column in
                    wideCell(
                        table.title(at: column),
                        font: headerFont,
                        alignment: table.alignment(at: column),
                        background: LAMColor.codeSurface
                    )
                }
            }

            ForEach(table.rows.indices, id: \.self) { row in
                Rectangle()
                    .fill(LAMColor.border.opacity(0.65))
                    .frame(height: 0.5)
                    .gridCellColumns(max(table.columnCount, 1))

                GridRow {
                    ForEach(table.header.indices, id: \.self) { column in
                        wideCell(
                            table.value(row: row, column: column),
                            font: bodyFont,
                            alignment: table.alignment(at: column),
                            background: row.isMultiple(of: 2)
                                ? LAMColor.surfaceMuted.opacity(0.45)
                                : Color.clear
                        )
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            tableWidth = width
        }
        .background(shape.fill(LAMColor.surface))
        .clipShape(shape)
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.75))
    }

    private func wideCell(
        _ text: String,
        font: Font,
        alignment: MarkdownTableAlignment,
        background: Color
    ) -> some View {
        Text(MarkdownInlineCache.attributed(text, codeSize: codeSize))
            .font(font)
            .foregroundStyle(LAMColor.textPrimary)
            .multilineTextAlignment(alignment.textAlignment)
            .monospacedDigit()
            .lineSpacing(compact ? 2 : 3)
            .selectableText(isSelectable)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, compact ? 6 : 8)
            .frame(width: columnWidth, alignment: alignment.frameAlignment)
            .frame(maxHeight: .infinity, alignment: .center)
            .background(background)
    }

    // MARK: - Phone cards

    private var cardTable: some View {
        VStack(spacing: 8) {
            ForEach(table.rows.indices, id: \.self) { row in
                card(row: row)
            }
        }
    }

    private func card(row: Int) -> some View {
        let firstAlignment = table.alignment(at: 0)
        let firstTitle = table.title(at: 0)

        return VStack(alignment: .leading, spacing: 6) {
            if !firstTitle.isEmpty {
                cardLabel(firstTitle)
                    .lineLimit(2)
            }

            cardValue(
                table.value(row: row, column: 0),
                font: .system(.subheadline, weight: .semibold),
                alignment: firstAlignment
            )
            .frame(maxWidth: .infinity, alignment: firstAlignment.frameAlignment)

            if table.columnCount > 1 {
                LAMDivider()
                    .padding(.vertical, 1)

                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                    ForEach(1..<table.columnCount, id: \.self) { column in
                        GridRow(alignment: .firstTextBaseline) {
                            cardLabel(table.title(at: column))
                                .lineLimit(2)
                                .gridColumnAlignment(.leading)

                            cardValue(
                                table.value(row: row, column: column),
                                font: .system(.footnote),
                                alignment: table.alignment(at: column)
                            )
                            .frame(
                                maxWidth: .infinity,
                                alignment: table.alignment(at: column).frameAlignment
                            )
                            .gridColumnAlignment(
                                table.alignment(at: column).horizontalAlignment
                            )
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(LAMColor.surfaceMuted.opacity(0.45)))
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.75))
        .accessibilityElement(children: .combine)
    }

    private func cardLabel(_ text: String) -> some View {
        Text(MarkdownInlineCache.attributed(text, codeSize: codeSize))
            .font(.system(.caption2, design: .monospaced, weight: .medium))
            .tracking(0.7)
            .textCase(.uppercase)
            .foregroundStyle(LAMColor.textTertiary)
    }

    private func cardValue(
        _ text: String,
        font: Font,
        alignment: MarkdownTableAlignment
    ) -> some View {
        Text(
            MarkdownInlineCache.attributed(
                text.isEmpty ? "—" : text,
                codeSize: codeSize
            )
        )
        .font(font)
        .foregroundStyle(LAMColor.textPrimary)
        .multilineTextAlignment(alignment.textAlignment)
        .monospacedDigit()
        .lineSpacing(compact ? 2 : 3)
        .selectableText(isSelectable)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Typography

    private var headerFont: Font {
        .system(.caption, design: .monospaced, weight: .semibold)
    }

    private var bodyFont: Font {
        compact ? .footnote : .callout
    }

    private var codeSize: CGFloat {
        compact ? 12 : 13
    }

    /// Equal columns make the wide table fill its container instead of
    /// huddling on the left. Zero until the first measurement.
    private var columnWidth: CGFloat? {
        guard table.columnCount > 0, tableWidth > 0 else { return nil }
        return tableWidth / CGFloat(table.columnCount)
    }
}

// MARK: - Alignment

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

    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}
