import SwiftUI

struct MemoryKindBadge: View {
    let kind: MemoryKind

    var body: some View {
        Text(kind == .semantic ? String(localized: "факт") : String(localized: "событие"))
            .font(LAMFont.micro(9))
            .tracking(0.8)
            .textCase(.uppercase)
            .foregroundStyle(kind == .semantic ? LAMColor.textSecondary : LAMColor.warning)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(LAMColor.surfaceMuted, in: Capsule())
            .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
    }
}

struct MemoryItemRow: View {
    let item: MemoryItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            LAMIconTile(systemName: item.kind == .semantic ? "brain" : "clock.arrow.circlepath", side: 34)

            VStack(alignment: .leading, spacing: 7) {
                Text(item.text)
                    .font(LAMFont.body(14))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 8) {
                    MemoryKindBadge(kind: item.kind)

                    Text(
                        String(localized: "важность \(item.importance.formatted(.number.precision(.fractionLength(1))))")
                    )
                    .font(LAMFont.micro(9))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)

                    Text(dateLabel)
                        .font(LAMFont.micro(9))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)

                    if item.userPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(LAMColor.accent)
                            .accessibilityLabel(String(localized: "Закреплено"))
                    }
                    if item.needsReview {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(LAMColor.warning)
                            .accessibilityLabel(String(localized: "Проверить"))
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The year only matters once the memory is no longer from the current one;
    /// printing it always would crowd the metadata line.
    private var dateLabel: String {
        if Calendar.current.isDate(item.updatedAt, equalTo: .now, toGranularity: .year) {
            return item.updatedAt.formatted(.dateTime.day().month(.abbreviated))
        }
        return item.updatedAt.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

struct MemoryEmptyState: View {
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            LAMIconTile(systemName: "brain", side: 44)
                .accessibilityHidden(true)
            Text(title)
                .font(LAMFont.label(15))
                .foregroundStyle(LAMColor.textPrimary)
            Text(message)
                .font(LAMFont.mono(10.5))
                .foregroundStyle(LAMColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 24)
    }
}
