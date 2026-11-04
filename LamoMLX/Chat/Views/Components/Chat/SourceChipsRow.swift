import SwiftUI

/// Compact, clickable list of pages the model used. Kept under the answer so
/// a claim can be checked without leaving the transcript.
struct SourceChipsRow: View {
    let sources: [ToolSource]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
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
            .padding(.vertical, 1)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityLabel(String(localized: "Источники ответа"))
    }

    private func chip(for source: ToolSource) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "link")
                .font(.system(size: 9, weight: .semibold))

            Text(source.title.isEmpty ? domain(for: source.url) : source.title)
                .lineLimit(1)

            Image(systemName: "arrow.up.right")
                .font(.system(size: 8, weight: .bold))
                .opacity(0.65)
        }
        .font(LAMFont.mono(9.5))
        .foregroundStyle(LAMColor.textSecondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(LAMColor.surfaceMuted.opacity(0.5))
        )
        .overlay(
            Capsule()
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
        )
        .frame(maxWidth: 240)
        .accessibilityLabel(
            String(localized: "Источник: \(source.title.isEmpty ? domain(for: source.url) : source.title)")
        )
    }

    private func domain(for url: String) -> String {
        let host = URL(string: url)?.host?.lowercased() ?? url
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
