import Foundation

/// JSON storage for benchmark measurements. Records are keyed by model and by
/// device, so running an iPhone benchmark never overwrites Mac numbers and a
/// repeated run replaces only the model it measured.
nonisolated struct BenchmarkResultStore {
    private let fileURL: URL

    init(fileManager: FileManager = .default) {
        let base =
            fileManager.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first ?? fileManager.temporaryDirectory
        fileURL = base.appendingPathComponent("LamoMLX", isDirectory: true)
            .appendingPathComponent("benchmarks.json")
    }

    init(directory: URL) {
        fileURL = directory.appendingPathComponent("benchmarks.json")
    }

    /// Cached measurements for one machine and the current suite version. Old
    /// suites are ignored because their cases changed.
    func load(for device: BenchmarkDevice = .current()) -> [BenchmarkResult] {
        loadRecords()
            .compactMap(\.result)
            .filter {
                $0.suiteVersion == BenchmarkSuite.version
                    && $0.device.identifier == device.identifier
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Merges the supplied results, replacing records for the same model on the
    /// same device. Records for other devices and unselected models stay.
    func save(_ results: [BenchmarkResult]) {
        var records = loadRecords()
        let replaced = Set(results.map { "\($0.device.identifier)|\($0.model.id)" })
        records.removeAll {
            replaced.contains("\($0.device.identifier)|\($0.modelID)")
        }
        records.append(contentsOf: results.map { StoredResult($0) })
        write(records)
    }

    private func loadRecords() -> [StoredResult] {
        guard let data = try? Data(contentsOf: fileURL),
            let stored = try? JSONDecoder().decode([StoredResult].self, from: data)
        else { return [] }
        return stored
    }

    private func write(_ records: [StoredResult]) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try JSONEncoder().encode(records).write(to: fileURL, options: .atomic)
        } catch {
            #if DEBUG
                print("BENCHMARK: failed to save results: \(error)")
            #endif
        }
    }
}

/// On-disk form. The full `ModelVariant` is rebuilt from the static catalog by
/// id so presentation-only catalog edits do not invalidate measurements.
private nonisolated struct StoredResult: Codable {
    let modelID: String
    let suiteVersion: String
    let score: Int
    let caseCount: Int
    let stats: BenchmarkStats
    let cases: [BenchmarkCaseResult]
    let device: BenchmarkDevice
    let createdAt: Date
    let error: String?

    init(_ result: BenchmarkResult) {
        modelID = result.model.id
        suiteVersion = result.suiteVersion
        score = result.score
        caseCount = result.caseCount
        stats = result.stats
        cases = result.caseResults
        device = result.device
        createdAt = result.createdAt
        error = result.error
    }

    var result: BenchmarkResult? {
        guard
            let model = ModelCatalog.variants.first(where: { $0.id == modelID })
        else { return nil }
        return BenchmarkResult(
            model: model,
            suiteVersion: suiteVersion,
            score: score,
            caseCount: caseCount,
            stats: stats,
            caseResults: cases,
            device: device,
            createdAt: createdAt,
            error: error)
    }
}
