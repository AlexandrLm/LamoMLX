import SwiftUI

/// Renders a model answer with lightweight, chat-friendly formatting.
struct FormattedText: View {
    let text: String
    var compact = false
    var isStreaming = false
    /// A persistent project bar owns the launch action in a chat with a virtual
    /// mini-app folder. Inline cards and per-block buttons would duplicate it.
    var suppressesMiniApp = false

    @State private var cache = MarkdownParseCache()
    @State private var showsMiniApp = false

    var body: some View {
        let blocks = cache.blocks(for: text)
        let inlineMiniApp: MiniAppBundle? =
            isStreaming || suppressesMiniApp
            ? nil : MiniAppBundle(blocks: blocks)

        VStack(alignment: .leading, spacing: compact ? 8 : 11) {
            ForEach(blocks) { block in
                if let inlineMiniApp, block.id == inlineMiniApp.firstBlockID {
                    MiniAppLaunchCard(bundle: inlineMiniApp) {
                        showsMiniApp = true
                    }
                }

                MarkdownBlockView(
                    block: block,
                    compact: compact,
                    isSelectable: !isStreaming,
                    suppressesMiniApp: suppressesMiniApp || inlineMiniApp != nil
                )
            }
        }
        .foregroundStyle(LAMColor.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .miniAppPreview(
            isPresented: $showsMiniApp,
            page: inlineMiniApp?.page ?? ""
        )
    }
}
