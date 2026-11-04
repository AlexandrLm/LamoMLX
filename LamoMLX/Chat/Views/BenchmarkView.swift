import Foundation
import SwiftUI

/// In-app comparison of downloaded checkpoints. Uses fixed prompts and
/// deterministic decoding so speed and memory differences are meaningful.
struct BenchmarkView: View {
    let model: ChatModel
    let library: ModelLibrary

    @State private var runner = BenchmarkRunner()
    @State private var selectedIDs: Set<String> = []
    @State private var showsUnloadConfirmation = false

    var body: some View {
        SettingsScreen(title: "Бенчмарк") {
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
            "Выгрузить активную модель?",
            isPresented: $showsUnloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Выгрузить и начать") {
                Task {
                    await model.releaseModel()
                    guard !model.isReady else { return }
                    runner.start(models: selectedModels)
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Это освободит память для теста. История диалога сохранится.")
        }
    }

    // MARK: - Hero

    private var hero: some View {
        SettingsHeroCard(
            eyebrow: "Проверка",
            title: "Сравнение моделей",
            summary:
                "Одинаковые задания и жадное декодирование. Скорость, память и качество измеряются на устройстве, без сети.",
            status: runner.isRunning
                ? SettingsHeroStatus(
                    label: "Идёт тест",
                    tint: LAMColor.textPrimary,
                    isActive: true
                )
                : nil
        ) {
            LAMTag(text: "suite \(BenchmarkSuite.version)")
                .fixedSize()
            LAMTag(text: "\(BenchmarkSuite.cases.count) заданий")
                .fixedSize()
            LAMTag(text: "temperature 0")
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

    private var allSelected: Bool {
        !downloadedModels.isEmpty && selectedModels.count == downloadedModels.count
    }

    private var modelsSection: some View {
        BenchmarkCard(
            title: "Модели",
            icon: "cpu",
            subtitle: downloadedModels.isEmpty
                ? nil
                : "\(selectedModels.count) из \(downloadedModels.count)",
            footer: downloadedModels.isEmpty
                ? nil
                : "Тест запускается для выбранных скачанных моделей."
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
                            allSelected ? "Снять выбор" : "Выбрать все",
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
                Text("Нет скачанных моделей")
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Text("Скачайте хотя бы один чекпойнт в разделе «Модели».")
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
                            ? LAMColor.signal.opacity(0.06) : Color.clear
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? LAMColor.signal.opacity(0.3) : LAMColor.border,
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
        Text("Активна")
            .font(.system(size: 8, weight: .medium, design: .monospaced))
            .tracking(0.6)
            .textCase(.uppercase)
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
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
            title: "Задания",
            icon: "list.number",
            subtitle: "\(BenchmarkSuite.cases.count) · одинаковы для всех",
            footer:
                "Suite \(BenchmarkSuite.version) · temperature 0, top-k 1, контекст \(ModelCatalog.defaultContextTokens / 1024)K, до \(BenchmarkSuite.settings.maxTokens) токенов."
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
                    Text(testCase.title)
                        .font(LAMFont.label(12.5))
                        .foregroundStyle(LAMColor.textPrimary)

                    Spacer(minLength: 8)

                    Text(testCase.category.rawValue)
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

                    Text("Проверка: \(testCase.check.expectedDescription)")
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
            title: "Запуск",
            icon: "play",
            footer: model.isReady
                ? "Перед тестом активная модель будет выгружена из памяти. Диалог сохранится."
                : "Модели загружаются последовательно; это может занять несколько минут."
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

            Button {
                startBenchmark()
            } label: {
                Label("Запустить бенчмарк", systemImage: "play.fill")
            }
            .buttonStyle(LAMPrimaryButtonStyle())
            .disabled(
                selectedModels.isEmpty || model.isGenerating || model.isBusy
            )

            if model.isGenerating || model.isBusy {
                Text("Дождитесь завершения текущей работы модели.")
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
                        ? "Подготовка" : runner.currentModelTitle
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

                Text("\(Int(runningProgress * 100))%")
                    .font(LAMFont.data(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .monospacedDigit()
            }

            Button(runner.isStopping ? "Останавливаем…" : "Остановить") {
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
            return "Загрузка модели… \(Int(runner.modelLoadProgress * 100))%"
        }
        return runner.currentCaseTitle.isEmpty
            ? "Подготовка к заданию…" : runner.currentCaseTitle
    }

    private var runReadyTitle: String {
        if downloadedModels.isEmpty { return "Сначала скачайте модель" }
        if selectedModels.isEmpty { return "Выберите хотя бы одну модель" }
        return "Готово к запуску"
    }

    private var runReadyDetail: String {
        guard !selectedModels.isEmpty else {
            return "\(BenchmarkSuite.cases.count) заданий, около минуты на модель."
        }
        return
            "\(MetricsFormatter.plural(selectedModels.count, one: "модель", few: "модели", many: "моделей")) · \(BenchmarkSuite.cases.count) заданий"
    }

    // MARK: - Results

    private var resultsText: String {
        var lines = ["LamoMLX benchmark · suite \(BenchmarkSuite.version)"]
        for result in runner.results {
            let speed = result.tokensPerSecond.formatted(
                .number.precision(.fractionLength(1)))
            let ttft = result.timeToFirstToken.formatted(
                .number.precision(.fractionLength(2)))
            lines.append(
                "\(result.model.title): \(result.score)/\(result.caseCount), \(speed) ток/с, TTFT \(ttft) с"
            )
            if let error = result.error {
                lines.append("  ошибка: \(error)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private func startBenchmark() {
        guard !selectedModels.isEmpty else { return }
        if model.isReady {
            showsUnloadConfirmation = true
        } else {
            runner.start(models: selectedModels)
        }
    }

    private var resultsSection: some View {
        BenchmarkCard(
            title: "Результаты",
            icon: "chart.bar",
            subtitle: runner.results.isEmpty
                ? nil
                : MetricsFormatter.plural(
                    runner.results.count,
                    one: "модель",
                    few: "модели",
                    many: "моделей"
                ),
            footer: runner.results.isEmpty
                ? nil
                : "Балл — пройденные задания. Скорость и TTFT — средние; раскройте «По заданиям», чтобы увидеть ответы и ошибки. Первый запуск может быть медленнее из-за прогрева MLX."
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
                            "Поделиться результатами",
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
                Text("Пока нечего сравнивать")
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(
                    "Запустите тест, чтобы увидеть баллы, скорость и память по каждой модели."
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
