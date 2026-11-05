import Foundation
import SwiftUI

/// In-app comparison of downloaded checkpoints. Uses fixed prompts and
/// deterministic decoding so speed and memory differences are meaningful.
struct BenchmarkView: View {
    let model: ChatModel
    let library: ModelLibrary

    @State private var runner = BenchmarkRunner(
        resultStore: BenchmarkResultStore())
    @State private var selectedIDs: Set<String> = []
    /// Saved measurements are reused by default; the user can opt out when
    /// they want a fresh thermal run.
    @State private var skipMeasured = true
    @State private var showsUnloadConfirmation = false

    var body: some View {
        SettingsScreen(title: String(localized: "Бенчмарк")) {
            VStack(spacing: 12) {
                hero
                modelsSection
                testSection
                runSection
                resultsSection
            }
        }
        .task {
            library.refresh()
            if selectedIDs.isEmpty {
                selectedIDs = Set(downloadedModels.map(\.id))
            }
        }
        .onDisappear {
            // Wait for the benchmark engine to unload before the chat can
            // load another checkpoint into the same memory.
            Task { await runner.stopAndWait() }
        }
        .confirmationDialog(
            String(localized: "Выгрузить активную модель?"),
            isPresented: $showsUnloadConfirmation,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Выгрузить и начать")) {
                Task {
                    await model.releaseModel()
                    guard !model.isReady else { return }
                    runner.start(models: modelsToRun)
                }
            }
            Button(String(localized: "Отмена"), role: .cancel) {}
        } message: {
            Text(String(localized: "Это освободит память для теста. История диалога сохранится."))
        }
    }

    // MARK: - Hero

    private var hero: some View {
        SettingsHeroCard(
            eyebrow: String(localized: "Проверка"),
            title: String(localized: "Сравнение моделей"),
            summary:
                String(localized: "Одинаковые задания и жадное декодирование. Скорость, память и качество измеряются на устройстве, без сети."),
            status: runner.isRunning
                ? SettingsHeroStatus(
                    label: String(localized: "Идёт тест"),
                    tint: LAMColor.textPrimary,
                    isActive: true
                )
                : nil
        ) {
            LAMTag(text: "suite \(BenchmarkSuite.version)")
                .fixedSize()
            LAMTag(text: String(localized: "\(BenchmarkSuite.cases.count) заданий"))
                .fixedSize()
            LAMTag(text: String(localized: "\(BenchmarkSuite.speedRuns)× скорость"))
                .fixedSize()
        }
    }

    // MARK: - Models

    private var downloadedModels: [ModelVariant] {
        ModelCatalog.variants.filter { library.isDownloaded($0) }
    }

    private var selectedModels: [ModelVariant] {
        downloadedModels.filter { selectedIDs.contains($0.id) }
    }

    /// Models that actually need a run. With `skipMeasured` on, a checkpoint
    /// measured earlier on this device is not loaded again just to reproduce
    /// the same numbers.
    private var modelsToRun: [ModelVariant] {
        guard skipMeasured else { return selectedModels }
        return selectedModels.filter {
            runner.cachedResult(for: $0.id) == nil
        }
    }

    private var allSelected: Bool {
        !downloadedModels.isEmpty && selectedModels.count == downloadedModels.count
    }

    private var modelsSection: some View {
        BenchmarkCard(
            title: String(localized: "Модели"),
            icon: "cpu",
            subtitle: downloadedModels.isEmpty
                ? nil
                : String(localized: "\(selectedModels.count) из \(downloadedModels.count)"),
            footer: downloadedModels.isEmpty
                ? nil
                : String(localized: "Тест запускается для выбранных скачанных моделей.")
        ) {
            if downloadedModels.isEmpty {
                emptyModels
            } else {
                VStack(spacing: 6) {
                    ForEach(downloadedModels) { variant in
                        modelRow(variant)
                    }
                }

                if downloadedModels.count > 1 {
                    Button {
                        selectedIDs =
                            allSelected ? [] : Set(downloadedModels.map(\.id))
                    } label: {
                        Label(
                            allSelected ? String(localized: "Снять выбор") : String(localized: "Выбрать все"),
                            systemImage: allSelected
                                ? "minus.square" : "checkmark.square"
                        )
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                    .disabled(runner.isRunning)
                }
            }
        }
    }

    private var emptyModels: some View {
        HStack(spacing: 12) {
            LAMIconTile(systemName: "arrow.down.circle", side: 36)

            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "Нет скачанных моделей"))
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(String(localized: "Скачайте хотя бы один чекпойнт в разделе «Модели»."))
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LAMColor.surfaceMuted)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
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

                        if variant.id == model.variant.id {
                            activeBadge
                        }

                        if runner.cachedResult(for: variant.id) != nil {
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
        .disabled(runner.isRunning)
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

    // MARK: - Test

    private var testSection: some View {
        BenchmarkCard(
            title: String(localized: "Задания"),
            icon: "list.number",
            subtitle: String(localized: "\(BenchmarkSuite.cases.count) · одинаковы для всех"),
            footer:
                String(localized: "Suite \(BenchmarkSuite.version) · temperature 0, top-k 1, контекст \(ModelCatalog.defaultContextTokens / 1024)K. После заданий: прогрев, \(BenchmarkSuite.speedRuns) замера короткого ответа и \(BenchmarkSuite.longContextRuns) — на длинном контексте ~\(BenchmarkSuite.longContextCharacters) символов.")
        ) {
            VStack(spacing: 0) {
                ForEach(Array(BenchmarkSuite.cases.enumerated()), id: \.element.id) {
                    index, testCase in
                    if index > 0 {
                        LAMDivider()
                            .padding(.vertical, 10)
                    }

                    caseRow(index: index, testCase: testCase)
                }
            }
        }
    }

    private func caseRow(index: Int, testCase: BenchmarkCase) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(String(format: "%02d", index + 1))
                .font(LAMFont.data(10))
                .foregroundStyle(LAMColor.textTertiary)
                .frame(width: 20, alignment: .leading)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(testCase.displayTitle)
                        .font(LAMFont.label(12.5))
                        .foregroundStyle(LAMColor.textPrimary)

                    Spacer(minLength: 8)

                    Text(testCase.category.title)
                        .font(LAMFont.micro(9))
                        .tracking(0.6)
                        .textCase(.uppercase)
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                }

                Text(testCase.prompt)
                    .font(LAMFont.body(12))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 4) {
                    Image(systemName: "checkmark.seal")
                        .font(.system(size: 8, weight: .medium))

                    Text(String(localized: "Проверка: \(testCase.check.expectedDescription)"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
            }
        }
    }

    // MARK: - Run

    private var runSection: some View {
        BenchmarkCard(
            title: String(localized: "Запуск"),
            icon: "play",
            footer: model.isReady
                ? String(localized: "Перед тестом активная модель будет выгружена из памяти. Диалог сохранится.")
                : String(localized: "Модели загружаются последовательно; это может занять несколько минут.")
        ) {
            if runner.isRunning {
                runningContent
            } else {
                idleContent
            }
        }
    }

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

            Button {
                startBenchmark()
            } label: {
                Label(String(localized: "Запустить бенчмарк"), systemImage: "play.fill")
            }
            .buttonStyle(LAMPrimaryButtonStyle())
            .disabled(
                modelsToRun.isEmpty || model.isGenerating || model.isBusy
            )

            if skipMeasured, !selectedModels.isEmpty, modelsToRun.isEmpty {
                Text(
                    String(localized: "Все выбранные модели уже измерены на этом устройстве. Выключите пропуск, чтобы повторить замер.")
                )
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if model.isGenerating || model.isBusy {
                Text(String(localized: "Дождитесь завершения текущей работы модели."))
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textSecondary)
            }
        }
    }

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
                    "Загрузка модели… \(runner.modelLoadProgress.formatted(.percent.precision(.fractionLength(0))))"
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

    private var runReadyTitle: String {
        if downloadedModels.isEmpty { return String(localized: "Сначала скачайте модель") }
        if selectedModels.isEmpty { return String(localized: "Выберите хотя бы одну модель") }
        if modelsToRun.isEmpty { return String(localized: "Все выбранные уже измерены") }
        return String(localized: "Готово к запуску")
    }

    private var runReadyDetail: String {
        guard !modelsToRun.isEmpty else {
            return String(localized: "Результаты сохранены на устройстве и не требуют повторного запуска.")
        }
        return String(localized: "\(modelsToRun.count) моделей") + " · "
            + String(localized: "\(BenchmarkSuite.cases.count) заданий")
    }

    // MARK: - Results

    private var resultsText: String {
        let device = runner.results.first?.device.displayName
            ?? BenchmarkDevice.current().displayName
        var lines = [
            String(
                format: String(localized: "Бенчмарк LamoMLX · suite %@ · %@"),
                BenchmarkSuite.version,
                device
            )
        ]
        for result in runner.results {
            let stats = result.stats
            let decode = stats.decodeTokensPerSecondMedian.formatted(
                .number.precision(.fractionLength(1)))
            let decodeP90 = stats.decodeTokensPerSecondP90.formatted(
                .number.precision(.fractionLength(1)))
            let ttft = stats.timeToFirstTokenMedian.formatted(
                .number.precision(.fractionLength(2)))
            let ttftP90 = stats.timeToFirstTokenP90.formatted(
                .number.precision(.fractionLength(2)))
            lines.append(
                String(
                    format: String(
                        localized:
                            "%@: %lld/%lld · Decode %@ ток/с (p90 %@) · TTFT %@ с (p90 %@)"
                    ),
                    result.model.title,
                    Int64(result.score),
                    Int64(result.caseCount),
                    decode,
                    decodeP90,
                    ttft,
                    ttftP90
                )
            )
            lines.append(
                String(
                    format: String(
                        localized:
                            "  %@: TTFT %@ с, Decode %@ ток/с · память %@ · загрузка %@ с"
                    ),
                    String(localized: "Длинный контекст"),
                    stats.longContextTimeToFirstToken.formatted(
                        .number.precision(.fractionLength(2))),
                    stats.longContextDecodeTokensPerSecond.formatted(
                        .number.precision(.fractionLength(1))),
                    MetricsFormatter.bytes(stats.peakMemoryBytes),
                    stats.loadSeconds.formatted(.number.precision(.fractionLength(1)))
                )
            )
            if let energy = stats.energyJoules {
                lines.append(
                    String(
                        format: String(localized: "  энергия %@ Дж · разброс %@"),
                        energy.formatted(.number.precision(.fractionLength(1))),
                        stats.decodeVariability.formatted(
                            .percent.precision(.fractionLength(0)))
                    )
                )
            }
            for category in stats.categoryScores {
                lines.append(
                    "  \(category.category.title): \(category.passed)/\(category.total)"
                )
            }
            if let error = result.error {
                lines.append(String(localized: "  ошибка: \(error)"))
            }
        }
        return lines.joined(separator: "\n")
    }

    private func startBenchmark() {
        guard !modelsToRun.isEmpty else { return }
        if model.isReady {
            showsUnloadConfirmation = true
        } else {
            runner.start(models: modelsToRun)
        }
    }

    private var resultsSection: some View {
        BenchmarkCard(
            title: String(localized: "Результаты"),
            icon: "chart.bar",
            subtitle: runner.results.isEmpty
                ? nil
                : String(localized: "\(runner.results.count) моделей"),
            footer: runner.results.isEmpty
                ? nil
                : String(localized: "Балл — пройденные задания. Decode не включает prefill, TTFT — медиана и p90 по \(BenchmarkSuite.speedRuns) замерам; разброс показывает троттлинг. Результаты привязаны к устройству и версии suite и сохраняются между запусками.")
        ) {
            if runner.results.isEmpty {
                emptyResults
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(runner.results.enumerated()), id: \.element.id) {
                        index, result in
                        if index > 0 {
                            LAMDivider()
                                .padding(.vertical, 12)
                        }

                        BenchmarkResultRow(result: result)
                    }

                    LAMDivider()
                        .padding(.vertical, 12)

                    ShareLink(item: resultsText) {
                        Label(
                            String(localized: "Поделиться результатами"),
                            systemImage: "square.and.arrow.up"
                        )
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                }
            }
        }
    }

    private var emptyResults: some View {
        HStack(spacing: 12) {
            LAMIconTile(systemName: "chart.bar.xaxis", side: 36)

            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "Пока нечего сравнивать"))
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(
                    String(localized: "Запустите тест, чтобы увидеть баллы, скорость и память по каждой модели.")
                )
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LAMColor.surfaceMuted)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
        )
    }
}

// MARK: - Card

private struct BenchmarkCard<Content: View>: View {
    let title: String
    let icon: String
    let subtitle: String?
    let footer: String?
    let content: Content

    init(
        title: String,
        icon: String,
        subtitle: String? = nil,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(title: title, icon: icon, subtitle: subtitle)
                content

                if let footer {
                    VStack(alignment: .leading, spacing: 12) {
                        LAMDivider()

                        Text(footer)
                            .font(LAMFont.mono(9.5))
                            .foregroundStyle(LAMColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(18)
        }
    }
}
