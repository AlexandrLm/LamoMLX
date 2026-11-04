import SwiftUI

/// "Model is busy" notice shared by the library grid and the model screen.
struct ModelBusyBanner: View {
    let model: ChatModel

    var body: some View {
        bannerChrome {
            HStack(spacing: 9) {
                LAMActivityDots(active: true)

                Text(label)
                    .font(LAMFont.mono(10.5))
                    .foregroundStyle(LAMColor.textSecondary)
            }
        }
    }

    private var label: String {
        if model.isSwitchingVariant {
            return "Переключаю модель…"
        }
        if model.isLoadingConversation {
            return "Открываю чат…"
        }
        if model.settingsApplyTask != nil {
            return "Применяю настройки…"
        }
        if case .downloading = model.phase {
            return "Скачивание модели…"
        }
        if case .loading = model.phase {
            return "Загрузка модели в память…"
        }
        return "Подготовка модели…"
    }
}

/// Active download with progress and a cancel action.
struct ModelDownloadBanner: View {
    let variant: ModelVariant
    let library: ModelLibrary

    var body: some View {
        bannerChrome {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 9) {
                    LAMActivityDots(active: true)

                    Text("Скачивается \(variant.title)")
                        .font(LAMFont.label(11.5))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: 8)

                    if let progress {
                        Text("\(Int(progress * 100))%")
                            .font(LAMFont.data(11))
                            .foregroundStyle(LAMColor.textSecondary)
                            .monospacedDigit()
                    }

                    Button("Отменить") {
                        library.cancelDownload()
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                }

                if let progress {
                    LAMProgressBar(value: progress)
                }

                Text(
                    "\(variant.approximateSize) · загрузка продолжится, если закрыть экран"
                )
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var progress: Double? {
        if case .downloading(let value) = library.status(for: variant) {
            return value
        }
        return nil
    }
}

private func bannerChrome<Content: View>(
    @ViewBuilder content: () -> Content
) -> some View {
    content()
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LAMColor.surfaceMuted)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
        )
}
