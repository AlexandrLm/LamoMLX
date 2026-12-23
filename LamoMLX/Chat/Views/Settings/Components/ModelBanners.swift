import SwiftUI

/// "Model is busy" notice shared by the library grid and the model screen.
struct ModelBusyBanner: View {
    let model: ChatModel

    var body: some View {
        LAMBannerShell {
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
            return String(localized: "Переключаю модель…")
        }
        if model.isLoadingConversation {
            return String(localized: "Открываю чат…")
        }
        if model.settingsApplyTask != nil {
            return String(localized: "Применяю настройки…")
        }
        if case .downloading = model.phase {
            return String(localized: "Скачивание модели…")
        }
        if case .loading = model.phase {
            return String(localized: "Загрузка модели в память…")
        }
        return String(localized: "Подготовка модели…")
    }
}

/// Shown under a download that the user left waiting for Wi-Fi.
struct WiFiWaitingLine: View {
    let target: ModelLibrary.DownloadTarget
    let library: ModelLibrary

    var body: some View {
        if library.isWaitingForWiFi(target) {
            HStack(spacing: 8) {
                Label(String(localized: "Ждёт Wi‑Fi"), systemImage: "wifi")
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(LAMColor.warning)
                Spacer(minLength: 8)
                Button(String(localized: "Скачать сейчас")) { library.downloadNow(target) }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            }
        }
    }
}

/// Active download with progress and a cancel action.
struct ModelDownloadBanner: View {
    let variant: ModelVariant
    let library: ModelLibrary

    var body: some View {
        LAMBannerShell {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 9) {
                    LAMActivityDots(active: true)

                    Text(String(localized: "Скачивается \(variant.title)"))
                        .font(LAMFont.label(11.5))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: 8)

                    if let progress {
                        Text(
                            progress,
                            format: .percent.precision(.fractionLength(0)))
                            .font(LAMFont.data(11))
                            .foregroundStyle(LAMColor.textSecondary)
                            .monospacedDigit()
                    }

                    Button(String(localized: "Отменить")) {
                        library.cancelDownload()
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                }

                if let progress {
                    LAMProgressBar(value: progress)
                }

                WiFiWaitingLine(target: .variant(variant.id), library: library)

                Text(footnote)
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footnote: String {
        let base = String(
            localized: "\(variant.approximateSize) · загрузка продолжится, если закрыть экран")
        guard !library.queue.isEmpty else { return base }
        return base + " · " + String(localized: "ещё в очереди: \(library.queue.count)")
    }

    private var progress: Double? {
        if case .downloading(let value) = library.status(for: variant) {
            return value
        }
        return nil
    }
}

