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
        List {
            modelsSection
            testSection
            runSection
            if !runner.results.isEmpty {
                resultsSection
            }
        }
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
        Section {
            if downloadedModels.isEmpty {
                Text("Сначала скачайте хотя бы одну модель в разделе «Модели».")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(downloadedModels) { variant in
                    Button {
                        toggle(variant)
                    } label: {
                        HStack(spacing: 12) {
                            Image(
                                systemName: selectedIDs.contains(variant.id)
                                    ? "checkmark.circle.fill" : "circle"
                            )
                            .font(.title3)
                            .foregroundStyle(
                                selectedIDs.contains(variant.id)
                                    ? Color.accentColor : Color.secondary
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(variant.title)
                                    .foregroundStyle(.primary)
                                Text("\(variant.shortTitle) · \(variant.approximateSize)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(runner.isRunning)
                }

                if downloadedModels.count > 1 {
                    Button(allSelected ? "Снять выбор" : "Выбрать все") {
                        selectedIDs =
                            allSelected ? [] : Set(downloadedModels.map(\.id))
                    }
                    .font(.callout)
                    .disabled(runner.isRunning)
                }
            }
        } header: {
            Text("Модели")
        } footer: {
            Text("Тест запускается для выбранных скачанных моделей.")
        }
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
        Section {
            ForEach(BenchmarkSuite.cases) { testCase in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(testCase.title)
                            .font(.callout.weight(.medium))
                        Spacer(minLength: 8)
                        Text(testCase.category.rawValue)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Text(testCase.prompt)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Проверка: \(testCase.check.expectedDescription)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Задания · \(BenchmarkSuite.cases.count)")
        } footer: {
            Text(
                "Suite \(BenchmarkSuite.version) · temperature 0, top-k 1, контекст \(ModelCatalog.defaultContextTokens / 1024)K, до \(BenchmarkSuite.settings.maxTokens) токенов. Одинаковые задания для всех моделей."
            )
        }
    }

    // MARK: - Run

    private var runSection: some View {
        Section {
            if runner.isRunning {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(runner.currentModelTitle)
                            .font(.callout.weight(.medium))
                        Spacer(minLength: 8)
                        Text("\(runner.completedSteps)/\(runner.totalSteps)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }

                    ProgressView(
                        value: runner.isLoadingModel
                            ? runner.modelLoadProgress : runner.progress
                    )

                    if runner.isLoadingModel {
                        Text("Загрузка модели… \(Int(runner.modelLoadProgress * 100))%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if !runner.currentCaseTitle.isEmpty {
                        Text(runner.currentCaseTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Button("Остановить", role: .destructive) {
                    runner.stop()
                }
                .disabled(runner.isStopping)
            } else {
                Button {
                    startBenchmark()
                } label: {
                    Label("Запустить бенчмарк", systemImage: "play.fill")
                }
                .disabled(selectedModels.isEmpty || model.isGenerating || model.isBusy)

                if model.isGenerating || model.isBusy {
                    Text("Дождитесь завершения текущей работы модели.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Запуск")
        } footer: {
            if model.isReady {
                Text(
                    "Перед тестом активная модель будет выгружена из памяти. Диалог сохранится."
                )
            } else {
                Text("Модели загружаются последовательно; это может занять несколько минут.")
            }
        }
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
        Section {
            ForEach(runner.results) { result in
                BenchmarkResultRow(result: result)
            }
        } header: {
            Text("Результаты")
        } footer: {
            Text(
                "Балл — количество пройденных заданий. Скорость и TTFT — средние по заданиям; раскройте «По заданиям», чтобы увидеть ответы и ошибки. Первый запуск может быть медленнее из-за прогрева MLX."
            )
        }
    }
}
