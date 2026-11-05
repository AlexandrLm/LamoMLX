import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

/// Renders one parsed block. The layout is deliberately quiet: hierarchy comes
/// from font weight, spacing and a few subtle surfaces instead of borders and
/// saturated colors everywhere. The signal accent is reserved for the quote
/// bar; lists, tables and code rely on weight and neutral surfaces.
struct MarkdownBlockView: View {
    let block: MarkdownBlock
    let compact: Bool
    let isSelectable: Bool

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
            CodeBlockView(
                language: language,
                code: code,
                compact: compact,
                isSelectable: isSelectable
            )

        case .table(let header, let alignments, let rows):
            table(header: header, alignments: alignments, rows: rows)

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

    private var tableFont: Font {
        compact ? .footnote : .callout
    }

    private var tableHeaderFont: Font {
        compact ? .footnote.weight(.semibold) : .callout.weight(.semibold)
    }

    private var tableCodeSize: CGFloat {
        compact ? 12.5 : 13.5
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

    /// Линия, мягко растворяющаяся к краям.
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
            bullet(depth: item.depth)
                .frame(width: 12, height: 12)
                .alignmentGuide(.firstTextBaseline) { d in
                    d.height / 2 + bulletLift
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

    /// Нарисованные маркеры вместо символов шрифта: ровные, одного размера
    /// в любом шрифте. Уровень вложенности — заливка, кольцо, квадрат.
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

            // Без курсива: у кириллицы он синтезируется и выглядит грубо.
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

    // MARK: - Tables

    private func table(
        header: [String],
        alignments: [MarkdownTableAlignment],
        rows: [[String]]
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(header.indices, id: \.self) { column in
                        tableCell(
                            header[column],
                            font: tableHeaderFont,
                            alignment: alignment(column, in: alignments),
                            background: LAMColor.codeSurface
                        )
                    }
                }

                ForEach(rows.indices, id: \.self) { row in
                    Rectangle()
                        .fill(LAMColor.border.opacity(0.6))
                        .frame(height: 0.5)
                        .gridCellColumns(max(header.count, 1))

                    GridRow {
                        ForEach(header.indices, id: \.self) { column in
                            tableCell(
                                column < rows[row].count ? rows[row][column] : "",
                                font: tableFont,
                                alignment: alignment(column, in: alignments),
                                background: row.isMultiple(of: 2)
                                    ? Color.clear : LAMColor.surfaceMuted.opacity(0.5)
                            )
                        }
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(shape.fill(LAMColor.background))
        .clipShape(shape)
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.75))
    }

    private func tableCell(
        _ text: String,
        font: Font,
        alignment: MarkdownTableAlignment,
        background: Color
    ) -> some View {
        Text(MarkdownInlineCache.attributed(text, codeSize: tableCodeSize))
            .font(font)
            .foregroundStyle(LAMColor.textPrimary)
            .multilineTextAlignment(alignment.textAlignment)
            .lineSpacing(compact ? 2 : 3)
            .selectableText(isSelectable)
            .fixedSize(horizontal: false, vertical: true)
            // Длинные ячейки переносятся, а не растягивают таблицу бесконечно.
            .frame(minWidth: 64, maxWidth: 280, alignment: alignment.frameAlignment)
            .padding(.horizontal, 12)
            .padding(.vertical, compact ? 7 : 9)
            .frame(maxHeight: .infinity, alignment: .center)
            .background(background)
    }

    private func alignment(
        _ column: Int,
        in alignments: [MarkdownTableAlignment]
    ) -> MarkdownTableAlignment {
        column < alignments.count ? alignments[column] : .leading
    }
}

// MARK: - Code block

/// Блок кода: значок и название языка, подсветка синтаксиса, кнопка
/// копирования с подтверждением, номера строк для длинных фрагментов.
/// Горизонтальная прокрутка вместо переноса, чтобы отступы сохранялись.
private struct CodeBlockView: View {
    let language: String?
    let code: String
    let compact: Bool
    let isSelectable: Bool

    private let lineNumberThreshold = 6

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
    }

    private var normalizedLanguage: String? {
        guard let value = language?.trimmingCharacters(in: .whitespaces), !value.isEmpty
        else { return nil }
        return value
    }

    /// The label shown in the header: `js` becomes `JAVASCRIPT`, `py` becomes
    /// `PYTHON`, so streamed answers do not look like raw fences.
    private var displayLanguage: String? {
        guard let value = normalizedLanguage else { return nil }
        switch value.lowercased() {
        case "js", "javascript", "jsx", "node", "nodejs": return "JavaScript"
        case "ts", "typescript", "tsx": return "TypeScript"
        case "py", "python", "python3": return "Python"
        case "sh", "bash", "zsh", "shell", "console", "terminal": return "Bash"
        case "json", "jsonc": return "JSON"
        case "yml", "yaml": return "YAML"
        case "html", "xml", "svg": return value.uppercased()
        case "css", "scss", "sass", "less": return value.uppercased()
        case "sql": return "SQL"
        case "swift": return "Swift"
        case "md", "markdown": return "Markdown"
        case "text", "txt", "plain": return "Text"
        default: return value
        }
    }

    private var lineCount: Int {
        let trimmed = code.hasSuffix("\n") ? String(code.dropLast()) : code
        return trimmed.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    private var lineNumbers: String {
        (1 ... lineCount).map(String.init).joined(separator: "\n")
    }

    private var codeFont: Font {
        .system(size: compact ? 12.5 : 13.5, design: .monospaced)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            Rectangle()
                .fill(LAMColor.border.opacity(0.7))
                .frame(height: 0.5)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    if lineCount >= lineNumberThreshold {
                        Text(lineNumbers)
                            .font(codeFont)
                            .lineSpacing(3.5)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(LAMColor.textTertiary)
                            .textSelection(.disabled)
                            .accessibilityHidden(true)
                    }

                    Text(
                        code.isEmpty
                            ? AttributedString(" ")
                            : MarkdownHighlightCache.attributed(
                                code, language: normalizedLanguage)
                    )
                    .font(codeFont)
                    .lineSpacing(3.5)
                    .foregroundStyle(LAMColor.textPrimary)
                    .selectableText(isSelectable)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(LAMColor.codeSurface)
        .clipShape(shape)
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: 0.75))
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))

            Text((displayLanguage ?? "CODE").uppercased())
                .font(LAMFont.micro(9.5))
                .tracking(0.9)

            Spacer(minLength: 8)

            // Пока ответ стримится, копировать рано: код ещё дописывается.
            if isSelectable {
                CopyButton(text: code)
                    .transition(.opacity)
            }
        }
        .foregroundStyle(LAMColor.textSecondary)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 5)
        .frame(minHeight: 32)
        .background(LAMColor.surfaceMuted.opacity(0.5))
        .animation(.easeOut(duration: 0.2), value: isSelectable)
    }

    /// Значок по языку; для остальных — фигурные скобки.
    private var symbol: String {
        switch normalizedLanguage?.lowercased() {
        case "bash", "sh", "zsh", "shell", "console", "terminal":
            return "terminal"
        case "html", "xml", "svg", "jsx", "tsx":
            return "chevron.left.forwardslash.chevron.right"
        case "swift":
            return "swift"
        case "json", "yaml", "yml", "toml", "csv", "text", "txt", "markdown", "md":
            return "doc.text"
        case "sql":
            return "cylinder.split.1x2"
        default:
            return "curlybraces"
        }
    }
}

// MARK: - Copy button

private struct CopyButton: View {
    let text: String

    @State private var copied = false

    var body: some View {
        Button {
            copy()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))

                Text(copied ? String(localized: "Скопировано") : String(localized: "Копировать"))
                    .font(LAMFont.micro(9.5))
                    .tracking(0.4)
                    .contentTransition(.opacity)
            }
            .foregroundStyle(copied ? LAMColor.accent : LAMColor.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: copied)
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
        .accessibilityLabel(copied ? String(localized: "Код скопирован") : String(localized: "Копировать код"))
    }

    private func copy() {
        #if canImport(UIKit)
            UIPasteboard.general.string = text
        #elseif canImport(AppKit)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #endif

        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
    }
}

// MARK: - Helpers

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
