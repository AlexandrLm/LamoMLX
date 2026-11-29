import Foundation

@testable import LamoMLX

/// Runs the v2 ranking at each candidate lexical-coverage threshold. The
/// selected value is the highest recall that keeps the false-positive rate on
/// unanswerable queries at or below 10 %.
@MainActor
enum ThresholdSweepEval {
    static let thresholds: [Double] = [0.3, 0.4, 0.5, 0.6, 0.7]

    static func run() async throws -> EvalReport {
        var metrics: [String: Double] = [:]
        var selected: (threshold: Double, recall: Double)?

        for threshold in thresholds {
            var config = MemoryRankingConfig()
            config.lexCoverThreshold = threshold
            let report = try await RetrievalBaselineEval.run(
                useFTS2: true,
                useRankingV2: true,
                rankingConfig: config,
                suite: "threshold-\(threshold)")
            let key = String(format: "t%.1f", threshold)
            let precision = report.metrics["precision@5"] ?? 0
            let recall = report.metrics["recall@5"] ?? 0
            let falsePositive =
                report.metrics["false_positive_rate_on_no_answer"] ?? 1
            metrics["\(key).precision@5"] = precision
            metrics["\(key).recall@5"] = recall
            metrics["\(key).mrr"] = report.metrics["mrr"]
            metrics["\(key).false_positive_rate_on_no_answer"] = falsePositive

            if falsePositive <= 0.10,
                selected == nil || recall > (selected?.recall ?? 0)
            {
                selected = (threshold, recall)
            }
        }

        if let selected {
            metrics["selected_threshold"] = selected.threshold
        }
        return EvalSupport.makeReport(
            suite: "threshold-sweep", metrics: metrics)
    }
}
