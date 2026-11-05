import SwiftUI

/// Renders a model answer with lightweight, chat-friendly formatting.
struct FormattedText: View {
    let text: String
    var compact = false
    var isStreaming = false

    @State private var cache = MarkdownParseCache()
    @State private var showsMiniApp = false

    var body: some View {
        let blocks = cache.blocks(for: text)
        let miniApp = isStreaming ? nil : MiniAppBundle(blocks: blocks)

        VStack(alignment: .leading, spacing: compact ? 8 : 11) {
            ForEach(blocks) { block in
                if let miniApp, block.id == miniApp.firstBlockID {
                    MiniAppLaunchCard(bundle: miniApp) {
                        showsMiniApp = true
                    }
                }

                MarkdownBlockView(
                    block: block,
                    compact: compact,
                    isSelectable: !isStreaming,
                    suppressesMiniApp: miniApp != nil
                )
            }
        }
        .foregroundStyle(LAMColor.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .miniAppPreview(
            isPresented: $showsMiniApp,
            page: miniApp?.page ?? ""
        )
    }
}
