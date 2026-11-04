import SwiftUI

/// Renders a model answer with lightweight, chat-friendly formatting.
struct FormattedText: View {
    let text: String
    var compact = false
    var isStreaming = false

    @State private var cache = MarkdownParseCache()

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 11) {
            ForEach(cache.blocks(for: text)) { block in
                MarkdownBlockView(
                    block: block,
                    compact: compact,
                    isSelectable: !isStreaming
                )
            }
        }
        .foregroundStyle(LAMColor.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
