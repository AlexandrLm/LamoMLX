import SwiftUI

struct MarkdownBlockView: View {
    let block: MarkdownBlock
    let compact: Bool
    let isSelectable: Bool

    var body: some View {
        switch block.kind {
        case .paragraph(let text):
            inline(text, font: compact ? .callout : .body)

        case .heading(let level, let text):
            inline(text, font: headingFont(level))
                .padding(.top, 2)

        case .bulletList(let items):
            list(items, ordered: false)

        case .numberedList(let items):
            list(items, ordered: true)

        case .quote(let text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.accentColor.opacity(0.45))
                    .frame(width: 3)
                inline(text, font: .callout)
                    .foregroundStyle(.secondary)
            }

        case .code(let language, let code):
            codeBlock(language: language, code: code)

        case .table(let header, let rows):
            table(header: header, rows: rows)

        case .rule:
            Divider()
        }
    }

    private func inline(_ text: String, font: Font) -> some View {
        Text(MarkdownInline.attributed(text))
            .font(font)
            .lineSpacing(compact ? 2 : 4)
            .selectableText(isSelectable)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title3.bold()
        case 2: .headline
        default: .subheadline.bold()
        }
    }

    private func list(_ items: [MarkdownBlock.Item], ordered: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(ordered ? "\((item.number ?? (index + 1)))." : "•")
                        .font(.callout.weight(ordered ? .semibold : .regular))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(minWidth: ordered ? 20 : 10, alignment: .trailing)

                    inline(item.text, font: compact ? .callout : .body)
                }
                .padding(.leading, CGFloat(item.depth) * 16)
            }
        }
    }

    private func table(header: [String], rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    ForEach(header.indices, id: \.self) { column in
                        Text(MarkdownInline.attributed(header[column]))
                            .font((compact ? Font.callout : .body).weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .selectableText(isSelectable)
                    }
                }

                Divider()
                    .gridCellColumns(max(header.count, 1))

                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(header.indices, id: \.self) { column in
                            Text(
                                MarkdownInline.attributed(
                                    column < rows[row].count ? rows[row][column] : ""))
                                .font(compact ? .callout : .body)
                                .fixedSize(horizontal: false, vertical: true)
                                .selectableText(isSelectable)
                        }
                    }
                }
            }
            .padding(10)
        }
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07))
        )
    }

    private func codeBlock(language: String?, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "curlybraces")
                    .font(.system(size: 10, weight: .semibold))
                Text(language?.uppercased() ?? "CODE")
                    .font(.caption2.weight(.semibold))
                    .tracking(0.6)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.04))

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code.isEmpty ? " " : code)
                    .font(.system(size: 13, design: .monospaced))
                    .lineSpacing(3)
                    .selectableText(isSelectable)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(12)
            }
        }
        .background(Color.primary.opacity(0.055))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07))
        )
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
