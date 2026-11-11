import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct BaselineEvalTests {
    @Test func retrievalBaselineProducesReport() async throws {
        let report = try await RetrievalBaselineEval.run()
        EvalSupport.write(report)
        EvalSupport.log(report)

        #expect(report.suite == "retrieval-baseline")
        #expect(report.metrics["queries"] == 37)
        #expect(report.metrics["answered_queries"] == 29)
        #expect(report.metrics["no_answer_queries"] == 8)
        #expect(report.metrics["recall@5"] != nil)
        #expect(report.metrics["mrr"] != nil)
    }

    @Test func privacyBaselineProducesReport() async throws {
        let report = try await PrivacyBaselineEval.run()
        EvalSupport.write(report)
        EvalSupport.log(report)

        #expect(report.suite == "privacy-baseline")
        #expect(report.metrics["sensitive_cases"] == 32)
        #expect(report.metrics["safe_cases"] == 8)
        #expect(report.metrics["safe_rejected"] == 0)
    }
}
