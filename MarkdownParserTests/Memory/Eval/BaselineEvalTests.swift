import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct BaselineEvalTests {
    @Test func ftsV1RetrievalProducesReport() async throws {
        let report = try await RetrievalBaselineEval.run(
            useFTS2: false, useRankingV2: false, suite: "retrieval-fts-v1")
        EvalSupport.write(report)
        EvalSupport.log(report)

        #expect(report.suite == "retrieval-fts-v1")
        #expect(report.metrics["queries"] == 37)
        #expect(report.metrics["answered_queries"] == 29)
        #expect(report.metrics["no_answer_queries"] == 8)
        #expect(report.metrics["recall@5"] != nil)
        #expect(report.metrics["mrr"] != nil)
    }

    @Test func ftsV2RetrievalProducesReport() async throws {
        let report = try await RetrievalBaselineEval.run(
            useFTS2: true, useRankingV2: false, suite: "retrieval-fts-v2")
        EvalSupport.write(report)
        EvalSupport.log(report)

        #expect(report.suite == "retrieval-fts-v2")
        let recall = try #require(report.metrics["recall@5"])
        let morphology = try #require(report.metrics["morphology_recall"])
        // Baseline recall is 0.862; the stemmed mirrors may not regress more
        // than two points.
        #expect(recall >= 25.0 / 29 - 0.02)
        #expect(report.metrics["morphology_queries"] == 6)
        #expect(morphology == 1)
    }

    @Test func thresholdSweepProducesTable() async throws {
        let report = try await ThresholdSweepEval.run()
        EvalSupport.write(report)
        EvalSupport.log(report)

        #expect(report.suite == "threshold-sweep")
        for threshold in ThresholdSweepEval.thresholds {
            let key = String(format: "t%.1f", threshold)
            #expect(report.metrics["\(key).recall@5"] != nil)
            #expect(report.metrics["\(key).precision@5"] != nil)
            #expect(
                report.metrics["\(key).false_positive_rate_on_no_answer"] != nil)
        }
    }

    @Test func phase1PrivacyProducesReport() async throws {
        let report = try await PrivacyBaselineEval.run()
        EvalSupport.write(report)
        EvalSupport.log(report)

        #expect(report.suite == "privacy-phase1")
        #expect(report.metrics["sensitive_cases"] == 32)
        #expect(report.metrics["safe_cases"] == 8)
        #expect(report.metrics["chunk_leak"] == 0)
        #expect(report.metrics["fact_filter_miss"] == 0)
        #expect(report.metrics["safe_rejected"] == 0)
    }
}
