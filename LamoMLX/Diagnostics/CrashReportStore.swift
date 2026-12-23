import Foundation
import MetricKit
import Observation

/// Keeps the crash reports that the system hands to the app. Nothing is sent
/// anywhere: the user can share a report from Settings → About.
@MainActor
@Observable
final class CrashReportStore {
    static let shared = CrashReportStore()
    nonisolated static let limit = 5

    /// Newest first.
    private(set) var reports: [URL] = []

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private var listener: Task<Void, Never>?

    init(directory: URL? = nil) {
        self.directory =
            directory
            ?? URL.applicationSupportDirectory
            .appending(path: "LamoMLX/CrashReports", directoryHint: .isDirectory)
        reports = Self.files(in: self.directory)
    }

    /// MetricKit delivers a crash the next time the app runs.
    func start() {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            let manager = MetricManager()
            for await report in manager.diagnosticReports {
                switch report.result {
                case .crash, .memoryException: self?.save(report)
                default: break
                }
            }
        }
    }

    private func save(_ report: DiagnosticReport) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            store(try encoder.encode(report))
        } catch {
            AppLog.app.error("Crash report not encoded: \(error, privacy: .public)")
        }
    }

    func store(_ data: Data, date: Date = Date()) {
        // Colons are not welcome in file names on a Mac.
        let stamp = date.formatted(.iso8601).replacingOccurrences(of: ":", with: "-")
        let url = directory.appending(path: "lam-crash-\(stamp).json")
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            for old in Self.files(in: directory).dropFirst(Self.limit) {
                try FileManager.default.removeItem(at: old)
            }
        } catch {
            AppLog.app.error("Crash report not saved: \(error, privacy: .public)")
        }
        reports = Self.files(in: directory)
    }

    func removeAll() {
        for url in reports { try? FileManager.default.removeItem(at: url) }
        reports = Self.files(in: directory)
    }

    /// The names sort by date.
    nonisolated private static func files(in directory: URL) -> [URL] {
        let files =
            (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
