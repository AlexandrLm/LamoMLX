import SwiftUI

/// Four ways to begin under the mark of an empty chat. Three of them put the
/// beginning of a question into the composer, the last one opens a notebook.
/// Nothing is sent: the user finishes the sentence.
struct ConversationStarters: View {
    let onDraft: (String) -> Void
    let onNewNotebook: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private static var explainPrompt: String { String(localized: "Объясни простыми словами: ") }
    private static var writePrompt: String { String(localized: "Напиши вежливое письмо: ") }
    private static var buildPrompt: String {
        String(localized: "Сделай приложение на одной HTML-странице: ")
    }

    /// The draft after a tap: the new beginning takes the place of the previous
    /// one, and what the user has typed stays.
    static func draft(_ draft: String, startingWith prompt: String) -> String {
        let previous = [explainPrompt, writePrompt, buildPrompt].first { draft.hasPrefix($0) }
        return prompt + draft.dropFirst(previous?.count ?? 0)
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 8) {
                    explain
                    write
                    build
                    ask
                }
            } else {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        explain
                        write
                    }
                    GridRow {
                        build
                        ask
                    }
                }
            }
        }
        // All four stay in sight; the text of the chat itself is not limited.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
    }

    private var explain: some View {
        StarterCard(
            title: String(localized: "Объяснить"),
            detail: String(localized: "сложную тему просто"),
            icon: "lightbulb"
        ) {
            onDraft(Self.explainPrompt)
        }
    }

    private var write: some View {
        StarterCard(
            title: String(localized: "Написать"),
            detail: String(localized: "письмо или заметку"),
            icon: "square.and.pencil"
        ) {
            onDraft(Self.writePrompt)
        }
    }

    private var build: some View {
        StarterCard(
            title: String(localized: "Собрать"),
            detail: String(localized: "мини-приложение"),
            icon: "square.grid.2x2"
        ) {
            onDraft(Self.buildPrompt)
        }
    }

    private var ask: some View {
        StarterCard(
            title: String(localized: "Спросить"),
            detail: String(localized: "по своим документам"),
            icon: "books.vertical",
            action: onNewNotebook)
    }
}

private struct StarterCard: View {
    let title: String
    let detail: String
    let icon: String
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: icon)
                        .font(LAMFont.icon(.medium))
                        .foregroundStyle(LAMColor.textSecondary)
                        .frame(height: 18)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(LAMFont.rowTitle)
                        .foregroundStyle(LAMColor.textPrimary)
                    Text(detail)
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textSecondary)
                }
                .multilineTextAlignment(.leading)
            }
            .padding(12)
            // Neighbours in a row are equally tall, whatever wraps.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .lamPanel(cornerRadius: LAMRadius.card, fill: LAMColor.surface)
        }
        .buttonStyle(.lamRow(in: .rounded(LAMRadius.card)))
        .accessibilityElement(children: .combine)
    }
}
