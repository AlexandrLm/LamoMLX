import Foundation

/// JSON storage for benchmark results. The full `ModelVariant` is rebuilt from
/// the static catalog by id, so the file stays small and survives catalog
/// edits of presentation-only fields.
struct BenchmarkResultStore {
    private let fileURL: URL

    init(fileManager: FileManager = .default) {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? fileManager.temporaryDirectory
        fileURL = base.appendingPathComponent("LamoMLX", isDirectory: true)
            .appendingPathComponent("benchmarks.json")
    }

    init(directory: URL) {
        fileURL = directory.appendingPathComponent("benchmarks.json")
    }

    func load() -> [BenchmarkResult] {
        guard let data = try? Data(contentsOf: fileURL),
            let stored = try? JSONDecoder().decode([StoredResult].self, from: data)
        else { return [] }

        return stored.compactMap { item in
            // Results from another suite are not comparable.
            guard item.suiteVersion == BenchmarkSuite.version,
                let model = ModelCatalog.variants.first(where: { $0.id == item.modelID })
            else { return nil }

            return BenchmarkResult(
                model: model,
                suiteVersion: item.suiteVersion,
                score: item.score,
                caseCount: item.caseCount,
                tokensPerSecond: item.tokensPerSecond,
                timeToFirstToken: item.timeToFirstToken,
                loadSeconds: item.loadSeconds,
                memoryBytes: item.memoryBytes,
                caseResults: item.cases.compactMap(\.result),
                error: item.error
            )
        }
    }

    func save(_ results: [BenchmarkResult]) {
        let stored = results.map { result in
            StoredResult(
                modelID: result.model.id,
                suiteVersion: result.suiteVersion,
                score: result.score,
                caseCount: result.caseCount,
                tokensPerSecond: result.tokensPerSecond,
                timeToFirstToken: result.timeToFirstToken,
                loadSeconds: result.loadSeconds,
                memoryBytes: result.memoryBytes,
                cases: result.caseResults.map(StoredCase.init),
                error: result.error
            )
        }

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try JSONEncoder().encode(stored).write(to: fileURL, options: .atomic)
        } catch {
            #if DEBUG
                print("BENCHMARK: failed to save results: \(error)")
            #endif
        }
    }
}

private nonisolated struct StoredResult: Codable {
    let modelID: String
    let suiteVersion: String
    let score: Int
    let caseCount: Int
    let tokensPerSecond: Double
    let timeToFirstToken: Double
    let loadSeconds: Double
    let memoryBytes: Int
    let cases: [StoredCase]
    let error: String?
}

private nonisolated struct StoredCase: Codable {
    let id: String
    let title: String
    let category: String
    let passed: Bool
    let answer: String
    let durationSeconds: Double
    let timeToFirstToken: Double
    let tokensPerSecond: Double
    let error: String?

    init(_ result: BenchmarkCaseResult) {
        id = result.id
        title = result.title
        category = result.category.rawValue
        passed = result.passed
        answer = result.answer
        durationSeconds = result.durationSeconds
        timeToFirstToken = result.timeToFirstToken
        tokensPerSecond = result.tokensPerSecond
        error = result.error
    }

    var result: BenchmarkCaseResult? {
        guard let category = BenchmarkCategory(rawValue: category) else { return nil }
        return BenchmarkCaseResult(
            id: id,
            title: title,
            category: category,
            passed: passed,
            answer: answer,
            durationSeconds: durationSeconds,
            timeToFirstToken: timeToFirstToken,
            tokensPerSecond: tokensPerSecond,
            error: error
        )
    }
}
