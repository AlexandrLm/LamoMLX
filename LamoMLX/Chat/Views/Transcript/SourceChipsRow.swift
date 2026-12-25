import SwiftUI

/// Compact, clickable list of pages the model used. Kept under the answer so
/// a claim can be checked without leaving the transcript.
struct SourceChipsRow: View {
    let sources: [ToolSource]

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(sources) { source in
                        if let url = URL(string: source.url) {
                            Link(destination: url) {
                                chip(for: source)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityLabel(String(localized: "Источники ответа"))
    }

    private func chip(for source: ToolSource) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "link")
                .font(LAMFont.icon(.small, .semibold))

            Text(source.title.isEmpty ? domain(for: source.url) : source.title)
                .lineLimit(1)

            Image(systemName: "arrow.up.right")
                .font(LAMFont.icon(.tiny, .bold))
                .opacity(0.65)
        }
        .font(LAMFont.caption)
        .foregroundStyle(LAMColor.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: 240)
        .floatingGlass(in: Capsule())
        .accessibilityLabel(
            String(localized: "Источник: \(source.title.isEmpty ? domain(for: source.url) : source.title)")
        )
    }

    private func domain(for url: String) -> String {
        let host = URL(string: url)?.host?.lowercased() ?? url
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
