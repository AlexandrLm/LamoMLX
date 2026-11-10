import SwiftUI

/// Selection of the downloaded checkpoints to compare.
struct BenchmarkModelsSection: View {
    /// Downloaded checkpoints, in catalog order.
    let models: [ModelVariant]
    @Binding var selectedIDs: Set<String>
    let activeModelID: String
    /// Models that already have a saved measurement for this device.
    let measuredIDs: Set<String>
    let isRunning: Bool

    private var selectedCount: Int {
        models.filter { selectedIDs.contains($0.id) }.count
    }

    private var allSelected: Bool {
        !models.isEmpty && selectedCount == models.count
    }

    var body: some View {
        InfoCard(
            title: String(localized: "Модели"),
            icon: "cpu",
            subtitle: models.isEmpty
                ? nil
                : String(localized: "\(selectedCount) из \(models.count)"),
            footer: models.isEmpty
                ? nil
                : String(localized: "Тест запускается для выбранных скачанных моделей."),
            padding: 18,
            contentSpacing: nil
        ) {
            if models.isEmpty {
                emptyModels
            } else {
                VStack(spacing: 6) {
                    ForEach(models) { variant in
                        modelRow(variant)
                    }
                }

                if models.count > 1 {
                    Button {
                        selectedIDs = allSelected ? [] : Set(models.map(\.id))
                    } label: {
                        Label(
                            allSelected ? String(localized: "Снять выбор") : String(localized: "Выбрать все"),
                            systemImage: allSelected
                                ? "minus.square" : "checkmark.square"
                        )
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                    .disabled(isRunning)
                }
            }
        }
    }

    private var emptyModels: some View {
        BenchmarkEmptyCard(
            icon: "arrow.down.circle",
            title: String(localized: "Нет скачанных моделей"),
            message: String(localized: "Скачайте хотя бы один чекпойнт в разделе «Модели».")
        )
    }

    private func modelRow(_ variant: ModelVariant) -> some View {
        let isSelected = selectedIDs.contains(variant.id)

        return Button {
            toggle(variant)
        } label: {
            HStack(spacing: 11) {
                selectionIndicator(isSelected)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(variant.title)
                            .font(LAMFont.label(13))
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        if variant.id == activeModelID {
                            activeBadge
                        }

                        if measuredIDs.contains(variant.id) {
                            measuredBadge
                        }
                    }

                    Text(
                        "\(variant.shortTitle) · \(variant.approximateSize) · \(variant.bits)-bit"
                    )
                    .font(LAMFont.micro(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(
                    systemName: variant.supportsImages
                        ? "photo.on.rectangle.angled" : "text.alignleft"
                )
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        isSelected
                            ? LAMColor.accent.opacity(0.06) : Color.clear
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? LAMColor.accent.opacity(0.3) : LAMColor.border,
                        lineWidth: 0.75
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isRunning)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func selectionIndicator(_ isSelected: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(isSelected ? LAMColor.signal : Color.clear)

            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.clear : LAMColor.borderStrong,
                    lineWidth: 1
                )

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(LAMColor.onSignal)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }

    private var activeBadge: some View {
        Text(String(localized: "Активна"))
            .font(.system(size: 8, weight: .medium, design: .monospaced))
            .tracking(0.6)
            .textCase(.uppercase)
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
            .fixedSize()
    }

    private var measuredBadge: some View {
        Text(String(localized: "Измерена"))
            .font(.system(size: 8, weight: .medium, design: .monospaced))
            .tracking(0.6)
            .textCase(.uppercase)
            .foregroundStyle(LAMColor.accent)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(LAMColor.accent.opacity(0.4), lineWidth: 0.75))
            .fixedSize()
    }

    private func toggle(_ variant: ModelVariant) {
        if selectedIDs.contains(variant.id) {
            selectedIDs.remove(variant.id)
        } else {
            selectedIDs.insert(variant.id)
        }
    }
}
