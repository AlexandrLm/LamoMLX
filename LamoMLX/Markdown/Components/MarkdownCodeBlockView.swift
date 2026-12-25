import SwiftUI

/// Code block: language badge, syntax highlighting, copy confirmation and line
/// numbers for long fragments. It scrolls horizontally instead of wrapping so
/// indentation is preserved.
struct MarkdownCodeBlockView: View {
    let language: String?
    /// A project-relative path shown in the header when the model edited a
    /// file of a virtual mini app.
    let filePath: String?
    let code: String
    let compact: Bool
    let isSelectable: Bool
    var isMiniAppPart = false

    @State private var showsMiniApp = false

    private let lineNumberThreshold = 6

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
    }

    private var normalizedLanguage: String? {
        guard let value = language?.trimmingCharacters(in: .whitespaces), !value.isEmpty
        else { return nil }
        return value
    }

    /// The label shown in the header: `js` becomes `JavaScript`, so streamed
    /// answers do not look like raw fences.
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
        LAMFont.code
    }

    /// An HTML page can be launched as a small app, but only after the fence
    /// is complete and the answer has stopped streaming.
    private var isMiniApp: Bool {
        isSelectable
            && !isMiniAppPart
            && MiniAppDocument.isRunnable(
                language: normalizedLanguage,
                code: code)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            Rectangle()
                .fill(LAMColor.border.opacity(0.7))
                .frame(height: 0.5)

            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    if lineCount >= lineNumberThreshold {
                        Text(lineNumbers)
                            .font(codeFont)
                            .lineSpacing(3)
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
                    .lineSpacing(3)
                    .foregroundStyle(LAMColor.textPrimary)
                    .selectableText(isSelectable)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(LAMColor.codeSurface)
        .clipShape(shape)
        .overlay(shape.strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline))
        .miniAppPreview(
            isPresented: $showsMiniApp,
            page: isMiniApp ? MiniAppDocument.page(from: code) : "")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(LAMFont.icon(.small, .semibold))

            if let filePath, !filePath.isEmpty {
                Text(verbatim: filePath)
                    .font(LAMFont.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)

                if let displayLanguage {
                    Text(verbatim: displayLanguage)
                        .lamCaption()
                        .foregroundStyle(LAMColor.textTertiary)
                }
            } else {
                Text(verbatim: displayLanguage ?? "CODE")
                    .lamCaption()
            }

            Spacer(minLength: 8)

            if isMiniApp {
                runButton
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }

            // While an answer streams, copying is premature: code is still
            // being appended.
            if isSelectable {
                CopyButton(text: code)
                    .transition(.opacity)
            }
        }
        .foregroundStyle(LAMColor.textSecondary)
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .frame(minHeight: 32)
        .background(LAMColor.surfaceMuted.opacity(0.5))
        .lamAnimation(LAMMotion.fade, value: isSelectable)
        .lamAnimation(LAMMotion.fade, value: isMiniApp)
    }

    private var runButton: some View {
        Button {
            showsMiniApp = true
        } label: {
            Label(String(localized: "Запустить"), systemImage: "play.fill")
        }
        .buttonStyle(LAMPrimaryButtonStyle(size: .compact))
        .help(String(localized: "Запустить мини-приложение"))
        .accessibilityLabel(String(localized: "Запустить мини-приложение"))
    }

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
            HStack(spacing: 6) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(LAMFont.icon(.small, .semibold))
                    .contentTransition(.symbolEffect(.replace))

                Text(copied ? String(localized: "Скопировано") : String(localized: "Копировать"))
                    .font(LAMFont.label)
                    .contentTransition(.opacity)
            }
            .foregroundStyle(copied ? LAMColor.accent : LAMColor.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lamAnimation(LAMMotion.move, value: copied)
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
        .accessibilityLabel(copied ? String(localized: "Код скопирован") : String(localized: "Копировать код"))
    }

    private func copy() {
        Clipboard.copy(text)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
    }
}
