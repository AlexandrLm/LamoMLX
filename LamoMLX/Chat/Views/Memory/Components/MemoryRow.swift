import SwiftUI

struct MemoryKindBadge: View {
    let kind: MemoryKind

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(kind == .semantic ? LAMColor.accent : LAMColor.warning)
                .frame(width: 4, height: 4)

            Text(kind == .semantic ? String(localized: "факт") : String(localized: "событие"))
                .font(LAMFont.micro(9))
                .tracking(0.8)
                .textCase(.uppercase)
        }
        .foregroundStyle(kind == .semantic ? LAMColor.textSecondary : LAMColor.warning)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(LAMColor.surfaceMuted, in: Capsule())
        .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct MemoryItemRow: View {
    let item: MemoryItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            LAMIconTile(
                systemName: item.kind == .semantic ? "brain" : "clock.arrow.circlepath",
                side: 34
            )

            VStack(alignment: .leading, spacing: 8) {
                Text(item.text)
                    .font(LAMFont.body(14))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineSpacing(2)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                metadata
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(LAMColor.textTertiary)
                .frame(width: 24, height: 24)
                .background(LAMColor.surfaceMuted, in: Circle())
                .padding(.top, 5)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Metadata

    /// One line when the width allows it, two balanced lines on narrow screens
    /// and at larger Dynamic Type sizes.
    private var metadata: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                MemoryKindBadge(kind: item.kind)
                importanceLabel
                dateLabelView
                flags
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    MemoryKindBadge(kind: item.kind)
                    flags
                }

                HStack(spacing: 8) {
                    importanceLabel
                    dateLabelView
                }
            }
        }
    }

    private var importanceLabel: some View {
        Text(
            String(
                localized:
                    "важность \(item.importance.formatted(.number.precision(.fractionLength(1))))"
            )
        )
        .font(LAMFont.micro(9))
        .foregroundStyle(LAMColor.textTertiary)
        .lineLimit(1)
    }

    private var dateLabelView: some View {
        Text(dateLabel)
            .font(LAMFont.micro(9))
            .foregroundStyle(LAMColor.textTertiary)
            .lineLimit(1)
    }

    @ViewBuilder
    private var flags: some View {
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
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(LAMColor.surfaceMuted)
                    .frame(width: 68, height: 68)

                Circle()
                    .strokeBorder(LAMColor.border, lineWidth: 0.75)
                    .frame(width: 68, height: 68)

                Image(systemName: "brain")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(LAMColor.textSecondary)
            }
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(title)
                    .font(.system(.headline))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(message)
                    .font(.system(.footnote))
                    .foregroundStyle(LAMColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
    }
}
