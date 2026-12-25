import SwiftUI

/// The top of a notebook: its name in the display face and its documents on a
/// shelf. It stays above the conversation, a scroll away.
struct NotebookCover: View {
    let notebooks: NotebookController
    /// `nil` where the list of sources is already next to the chat.
    let onShowSources: (() -> Void)?
    let onOpenSource: (NotebookSource) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let title = notebooks.current?.title {
                NotebookTitle(text: title)
            }
            if let onShowSources, !notebooks.sources.isEmpty {
                shelf(onShowSources)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shelf(_ onShowSources: @escaping () -> Void) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(notebooks.sources) { source in
                    Button {
                        onOpenSource(source)
                    } label: {
                        NotebookSourceCover(source: source)
                    }
                    .buttonStyle(.lamCard)
                }
                addButton(onShowSources)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .scrollIndicators(.hidden)
        // The shelf runs to the edges of the screen, the first cover stands
        // under the title.
        .scrollClipDisabled()
    }

    private func addButton(_ action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)
        return Button(action: action) {
            Image(systemName: "plus")
                .font(LAMFont.icon(.large))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 64)
                .frame(maxHeight: .infinity)
                .overlay {
                    shape.strokeBorder(
                        LAMColor.borderStrong,
                        style: StrokeStyle(lineWidth: LAMStroke.selected, lineCap: .round, dash: [0.1, 5]))
                }
                .contentShape(shape)
        }
        .buttonStyle(.lamCard)
        .accessibilityLabel(String(localized: "Добавить источник"))
    }
}

/// Short names are drawn in dots, as large as they fit. Long ones and those
/// with characters the display face lacks are ordinary text.
struct NotebookTitle: View {
    let text: String

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize || !DotMatrixFont.canDraw(text) {
                plain
            } else {
                ViewThatFits(in: .horizontal) {
                    DotMatrixText(text: text, dotSize: 2.7, spacing: 1)
                    DotMatrixText(text: text, dotSize: 2.1, spacing: 0.8)
                    DotMatrixText(text: text, dotSize: 1.7, spacing: 0.65)
                    plain
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isHeader)
    }

    private var plain: some View {
        Text(text)
            .font(LAMFont.largeTitle)
            .foregroundStyle(LAMColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A document standing on the shelf.
struct NotebookSourceCover: View {
    let source: NotebookSource

    private let shape = RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            DotMatrixIcon(name: source.format.icon)
                .padding(.bottom, 14)
            Text(source.title)
                .font(LAMFont.label)
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if source.status.isProcessing {
                LAMProgressBar(value: max(0.02, min(source.progress, 1)), label: source.statusText)
            } else {
                Text(source.statusText)
                    .font(LAMFont.caption)
                    .foregroundStyle(
                        source.status == .failed ? LAMColor.danger : LAMColor.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(width: 136, alignment: .leading)
        .frame(minHeight: 128, maxHeight: .infinity, alignment: .topLeading)
        .lamSurface(shape, fill: LAMColor.surface)
        .contentShape(shape)
        // A source that answers do not use steps back.
        .opacity(source.isSelected ? 1 : LAMOpacity.disabled)
        .accessibilityElement(children: .combine)
        .accessibilityValue(source.isSelected ? "" : String(localized: "не используется в ответах"))
    }
}
