import Foundation
import SwiftUI

/// In-app comparison of downloaded checkpoints. Uses fixed prompts and
/// deterministic decoding so speed and memory differences are meaningful.
///
/// The screen owns the selection and the runner; each section is a separate
/// view that receives only what it shows.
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
            VStack(spacing: 14) {
                hero

                BenchmarkModelsSection(
                    models: downloadedModels,
                    selectedIDs: $selectedIDs,
                    activeModelID: model.variant.id,
                    measuredIDs: measuredIDs,
                    isRunning: runner.isRunning)

                BenchmarkTestSection()

                BenchmarkRunSection(
                    runner: runner,
                    skipMeasured: $skipMeasured,
                    downloadedCount: downloadedModels.count,
                    selectedCount: selectedModels.count,
                    modelsToRunCount: modelsToRun.count,
                    isModelReady: model.isReady,
                    isModelGenerating: model.isGenerating,
                    isModelBusy: model.isBusy,
                    onStart: startBenchmark)

                BenchmarkResultsSection(results: runner.results)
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

    // MARK: - Selection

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

    private var measuredIDs: Set<String> {
        Set(
            downloadedModels
                .filter { runner.cachedResult(for: $0.id) != nil }
                .map(\.id)
        )
    }

    private func startBenchmark() {
        guard !modelsToRun.isEmpty else { return }
        if model.isReady {
            showsUnloadConfirmation = true
        } else {
            runner.start(models: modelsToRun)
        }
    }

    // MARK: - Hero

    private var hero: some View {
        SettingsHeroCard(
            eyebrow: String(localized: "Проверка"),
            icon: "chart.bar.xaxis",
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
}
