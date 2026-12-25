import SwiftUI

/// The sources under an answer: one block per source, one small button per
/// cited place. Ten citations of two documents take four lines and not ten
/// cards. The numbers look like the marks in the text.
struct NotebookCitationList: View {
    let citations: [NotebookCitation]
    let onOpen: (NotebookCitation) -> Void

    private struct Group: Identifiable {
        let id: UUID
        let title: String
        var citations: [NotebookCitation]
    }

    private var groups: [Group] {
        var groups: [Group] = []
        for citation in citations {
            if let index = groups.firstIndex(where: { $0.id == citation.sourceID }) {
                groups[index].citations.append(citation)
            } else {
                groups.append(
                    Group(
                        id: citation.sourceID, title: citation.sourceTitle, citations: [citation]))
            }
        }
        return groups
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.title)
                        .font(LAMFont.label)
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(1)
                    LAMFlow {
                        ForEach(group.citations) { citation in
                            Button {
                                onOpen(citation)
                            } label: {
                                NotebookCitationChip(citation: citation)
                            }
                            .buttonStyle(.lamCard)
                            .accessibilityLabel(
                                String(
                                    localized:
                                        "Источник \(citation.number): \(NotebookMessageView.location(citation, includeTitle: true))"
                                ))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct NotebookCitationNumber: View {
    let number: Int

    var body: some View {
        Text("\(number)")
            .font(LAMFont.badge.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(LAMColor.onAccent)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 20)
            .background(Capsule().fill(LAMColor.accent))
    }
}

private struct NotebookCitationChip: View {
    let citation: NotebookCitation

    /// The page and the last heading: the whole path is in the sheet.
    private var place: String {
        var parts: [String] = []
        if let page = citation.page { parts.append(String(localized: "стр. \(page + 1)")) }
        if let heading = citation.headingPath.droppingTitle(citation.sourceTitle)
            .components(separatedBy: " › ").last, !heading.isEmpty
        {
            parts.append(heading)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 6) {
            NotebookCitationNumber(number: citation.number)
            if !place.isEmpty {
                Text(place)
                    .font(LAMFont.note)
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: 240, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, place.isEmpty ? 6 : 12)
        .frame(minHeight: Self.height)
        .lamSurface(Capsule(), fill: LAMColor.surface)
        .contentShape(Capsule())
    }

    private static var height: CGFloat {
        #if os(iOS)
            36
        #else
            30
        #endif
    }
}
