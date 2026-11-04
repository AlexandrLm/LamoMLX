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
        ScrollView {
            VStack(spacing: 12) {
                modelsSection
                testSection
                runSection

                if !runner.results.isEmpty {
                    resultsSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(LAMColor.background.ignoresSafeArea())
        .navigationTitle("Бенчмарк")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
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
            footer: "Тест запускается для выбранных скачанных моделей."
        ) {
            if downloadedModels.isEmpty {
                Text("Сначала скачайте хотя бы одну модель в разделе «Модели».")
                    .font(LAMFont.body(13))
                    .foregroundStyle(LAMColor.textSecondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(downloadedModels) { variant in
                        modelRow(variant)
                    }
                }

                if downloadedModels.count > 1 {
                    Button(allSelected ? "Снять выбор" : "Выбрать все") {
                        selectedIDs =
                            allSelected ? [] : Set(downloadedModels.map(\.id))
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                    .disabled(runner.isRunning)
                }
            }
        }
    }

    private func modelRow(_ variant: ModelVariant) -> some View {
        let isSelected = selectedIDs.contains(variant.id)

        return Button {
            toggle(variant)
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(isSelected ? LAMColor.signal : Color.clear)
                    .overlay(
                        Circle().strokeBorder(
                            isSelected ? Color.clear : LAMColor.borderStrong,
                            lineWidth: 1
                        )
                    )
                    .frame(width: 11, height: 11)

                VStack(alignment: .leading, spacing: 2) {
                    Text(variant.title)
                        .font(LAMFont.label(13))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text("\(variant.shortTitle) · \(variant.approximateSize)")
                        .font(LAMFont.micro(9.5))
                        .foregroundStyle(LAMColor.textTertiary)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? LAMColor.signal.opacity(0.06) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isSelected ? LAMColor.signal.opacity(0.3) : LAMColor.border,
                        lineWidth: 0.75
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(runner.isRunning)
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
            title: "Задания · \(BenchmarkSuite.cases.count)",
            icon: "list.bullet",
            footer:
                "Suite \(BenchmarkSuite.version) · temperature 0, top-k 1, контекст \(ModelCatalog.defaultContextTokens / 1024)K, до \(BenchmarkSuite.settings.maxTokens) токенов. Одинаковые задания для всех моделей."
        ) {
            VStack(spacing: 0) {
                ForEach(Array(BenchmarkSuite.cases.enumerated()), id: \.element.id) {
                    index, testCase in
                    if index > 0 {
                        LAMDivider()
                            .padding(.vertical, 9)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(testCase.title)
                                .font(LAMFont.label(12.5))
                                .foregroundStyle(LAMColor.textPrimary)

                            Spacer(minLength: 8)

                            Text(testCase.category.rawValue)
                                .font(LAMFont.micro(9))
                                .tracking(0.7)
                                .textCase(.uppercase)
                                .foregroundStyle(LAMColor.textTertiary)
                        }

                        Text(testCase.prompt)
                            .font(LAMFont.body(12))
                            .foregroundStyle(LAMColor.textSecondary)

                        Text("Проверка: \(testCase.check.expectedDescription)")
                            .font(LAMFont.mono(9.5))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                }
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
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(runner.currentModelTitle)
                            .font(LAMFont.label(13))
                            .foregroundStyle(LAMColor.textPrimary)

                        Spacer(minLength: 8)

                        Text("\(runner.completedSteps) / \(runner.totalSteps)")
                            .font(LAMFont.data(11))
                            .foregroundStyle(LAMColor.textSecondary)
                    }

                    LAMProgressBar(
                        value: runner.isLoadingModel
                            ? runner.modelLoadProgress : runner.progress
                    )

                    if runner.isLoadingModel {
                        Text("Загрузка модели… \(Int(runner.modelLoadProgress * 100))%")
                            .font(LAMFont.mono(10))
                            .foregroundStyle(LAMColor.textSecondary)
                    } else if !runner.currentCaseTitle.isEmpty {
                        Text(runner.currentCaseTitle)
                            .font(LAMFont.mono(10))
                            .foregroundStyle(LAMColor.textSecondary)
                    }
                }

                Button("Остановить") {
                    runner.stop()
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                .disabled(runner.isStopping)
            } else {
                Button {
                    startBenchmark()
                } label: {
                    Label("Запустить бенчмарк", systemImage: "play.fill")
                }
                .buttonStyle(LAMPrimaryButtonStyle())
                .disabled(selectedModels.isEmpty || model.isGenerating || model.isBusy)

                if model.isGenerating || model.isBusy {
                    Text("Дождитесь завершения текущей работы модели.")
                        .font(LAMFont.mono(10))
                        .foregroundStyle(LAMColor.textSecondary)
                }
            }
        }
    }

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

    // MARK: - Results

    private var resultsSection: some View {
        BenchmarkCard(
            title: "Результаты",
            icon: "chart.bar",
            footer:
                "Балл — количество пройденных заданий. Скорость и TTFT — средние по заданиям; раскройте «По заданиям», чтобы увидеть ответы и ошибки. Первый запуск может быть медленнее из-за прогрева MLX."
        ) {
            VStack(spacing: 0) {
                ForEach(Array(runner.results.enumerated()), id: \.element.id) {
                    index, result in
                    if index > 0 {
                        LAMDivider()
                            .padding(.vertical, 12)
                    }

                    BenchmarkResultRow(result: result)
                }

                if !runner.results.isEmpty {
                    LAMDivider()
                        .padding(.vertical, 12)

                    ShareLink(item: resultsText) {
                        Label("Поделиться результатами", systemImage: "square.and.arrow.up")
                            .font(LAMFont.label(12))
                    }
                }
            }
        }
    }
}

// MARK: - Card

private struct BenchmarkCard<Content: View>: View {
    let title: String
    let icon: String
    let footer: String?
    let content: Content

    init(
        title: String,
        icon: String,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 13) {
                CardHeader(title: title, icon: icon)
                content

                if let footer {
                    LAMDivider()
                    Text(footer)
                        .font(LAMFont.mono(9.5))
                        .foregroundStyle(LAMColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
        }
    }
}
