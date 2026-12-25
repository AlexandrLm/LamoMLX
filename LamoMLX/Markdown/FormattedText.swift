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
                    suppressesMiniApp: suppressesMiniApp || inlineMiniApp != nil,
                    isLive: isStreaming && block.id == blocks.last?.id
                )
                .equatable()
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

#if DEBUG
#Preview("Rich answer") {
    ScrollView {
        FormattedText(
            text: """
                ## Как решить уравнение

                Нужно найти корни \\(ax^2 + bx + c = 0\\) при $a \\neq 0$.

                1. **Дискриминант**
                   - считаем $D = b^2 - 4ac$
                   - если $D < 0$, корней нет
                2. **Корни**

                   Подставляем в формулу:

                $$
                x_{1,2} = \\frac{-b \\pm \\sqrt{D}}{2a}
                $$

                > [!TIP]
                > Проверьте ответ подстановкой: H<sub>2</sub>O, угол $90^\\circ$ — это <b>просто</b> пример.

                > [!WARNING]
                > При $a = 0$ уравнение линейное.

                > Цитата со списком:
                > - первый пункт
                > - второй пункт

                Скорость света — около **300 000 км/с**, а стоит это $5 или $10.
                """
        )
        .padding()
    }
    .frame(width: 420, height: 900)
    .background(LAMColor.background)
}
#endif
