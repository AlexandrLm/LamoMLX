import Foundation

/// One machine-readable result of an eval run. Metrics are flat numbers so two
/// runs can be compared without knowing the suite's internals.
nonisolated struct EvalReport: Codable, Equatable, Sendable {
    var date: String
    var gitCommit: String
    var suite: String
    var metrics: [String: Double]
    var failures: [String]
}

/// Hosted tests run inside the sandboxed app, which has no read access to the
/// repository checkout. Fixtures therefore live as Swift strings in
/// `EvalFixtures`, and reports are written to the test's temporary directory and
/// printed as one `EVAL_REPORT <json>` log line.
nonisolated enum EvalSupport {
    static func makeReport(
        suite: String,
        metrics: [String: Double],
        failures: [String] = []
    ) -> EvalReport {
        EvalReport(
            date: ISO8601DateFormatter().string(from: Date()),
            gitCommit: ProcessInfo.processInfo.environment["LAMO_GIT_COMMIT"] ?? "unknown",
            suite: suite,
            metrics: metrics,
            failures: failures)
    }

    static func json(_ report: EvalReport) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(report),
            let value = String(data: data, encoding: .utf8)
        else { return "{}" }
        return value
    }

    /// Best-effort artifact for the developer. The authoritative copy is the
    /// printed line, because the sandbox may deny writes outside the container.
    @discardableResult
    static func write(_ report: EvalReport) -> URL? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("eval-\(report.suite).json")
        do {
            try json(report).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    /// Copy the JSON after `EVAL_REPORT` into `docs/eval/`.
    static func log(_ report: EvalReport) {
        print("EVAL_REPORT \(json(report))")
    }
}
