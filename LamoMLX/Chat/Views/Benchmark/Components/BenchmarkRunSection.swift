import SwiftUI

/// Start/stop controls and the live progress of a run. The runner is observed
/// directly; everything the view needs to decide on its own is passed in.
struct BenchmarkRunSection: View {
    let runner: BenchmarkRunner

    @Binding var skipMeasured: Bool

    let downloadedCount: Int
    let selectedCount: Int
    let modelsToRunCount: Int

    let isModelReady: Bool
    let isModelGenerating: Bool
    let isModelBusy: Bool

    let onStart: () -> Void

    var body: some View {
        InfoCard(
            title: String(localized: "Запуск"),
            icon: "play",
            footer: isModelReady
                ? String(localized: "Перед тестом активная модель будет выгружена из памяти. Диалог сохранится.")
                : String(localized: "Модели загружаются последовательно; это может занять несколько минут."),
            padding: 18,
            contentSpacing: nil
        ) {
            if runner.isRunning {
                runningContent
            } else {
                idleContent
            }
        }
    }

    // MARK: - Idle

    private var idleContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                LAMIconTile(systemName: "play.fill", side: 36)

                VStack(alignment: .leading, spacing: 3) {
                    Text(runReadyTitle)
                        .font(.system(.footnote, weight: .medium))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(runReadyDetail)
                        .font(LAMFont.mono(10))
                        .foregroundStyle(LAMColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            Toggle(isOn: $skipMeasured) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Не повторять уже измеренные"))
                        .font(LAMFont.label(12))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(String(localized: "Сохранённые результаты подставятся в сравнение."))
                        .font(LAMFont.mono(9.5))
                        .foregroundStyle(LAMColor.textTertiary)
                }
            }
            .tint(LAMColor.accent)
            .disabled(runner.isRunning)

            Button(action: onStart) {
                Label(String(localized: "Запустить бенчмарк"), systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(LAMPrimaryButtonStyle())
            .disabled(
                modelsToRunCount == 0 || isModelGenerating || isModelBusy
            )

            if skipMeasured, selectedCount > 0, modelsToRunCount == 0 {
                Text(
                    String(localized: "Все выбранные модели уже измерены на этом устройстве. Выключите пропуск, чтобы повторить замер.")
                )
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if isModelGenerating || isModelBusy {
                Text(String(localized: "Дождитесь завершения текущей работы модели."))
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textSecondary)
            }
        }
    }

    private var runReadyTitle: String {
        if downloadedCount == 0 { return String(localized: "Сначала скачайте модель") }
        if selectedCount == 0 { return String(localized: "Выберите хотя бы одну модель") }
        if modelsToRunCount == 0 { return String(localized: "Все выбранные уже измерены") }
        return String(localized: "Готово к запуску")
    }

    private var runReadyDetail: String {
        guard modelsToRunCount > 0 else {
            return String(localized: "Результаты сохранены на устройстве и не требуют повторного запуска.")
        }
        return String(localized: "\(modelsToRunCount) моделей") + " · "
            + String(localized: "\(BenchmarkSuite.cases.count) заданий")
    }

    // MARK: - Running

    private var runningContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                LAMActivityDots(dotCount: 4, diameter: 3)

                Text(
                    runner.currentModelTitle.isEmpty
                        ? String(localized: "Подготовка") : runner.currentModelTitle
                )
                .font(LAMFont.label(13))
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(1)

                Spacer(minLength: 8)

                Text("\(runner.completedSteps) / \(runner.totalSteps)")
                    .font(LAMFont.data(11))
                    .foregroundStyle(LAMColor.textSecondary)
                    .monospacedDigit()
            }

            LAMProgressBar(value: runningProgress)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(runningStatus)
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 8)

                Text(
                    runningProgress,
                    format: .percent.precision(.fractionLength(0)))
                    .font(LAMFont.data(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .monospacedDigit()
            }

            Button(runner.isStopping ? String(localized: "Останавливаем…") : String(localized: "Остановить")) {
                runner.stop()
            }
            .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            .disabled(runner.isStopping)
        }
    }

    private var runningProgress: Double {
        runner.isLoadingModel ? runner.modelLoadProgress : runner.progress
    }

    private var runningStatus: String {
        if runner.isLoadingModel {
            return String(
                localized:
                    "Загрузка модели… \(LAMFormat.percent(runner.modelLoadProgress))"
            )
        }
        if runner.currentCaseTitle.isEmpty {
            return runner.currentStage.isEmpty
                ? String(localized: "Подготовка к заданию…") : runner.currentStage
        }
        return runner.currentStage.isEmpty
            ? runner.currentCaseTitle
            : "\(runner.currentStage) · \(runner.currentCaseTitle)"
    }
}
