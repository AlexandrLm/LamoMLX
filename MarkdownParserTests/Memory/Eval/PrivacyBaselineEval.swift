import Foundation

@testable import LamoMLX

/// Measures where sensitive text can still reach storage today: the fact
/// privacy filter and the unredacted conversation chunk.
@MainActor
enum PrivacyBaselineEval {
    static func run() async throws -> EvalReport {
        let cases = try EvalFixtures.decodeJSONL(
            PrivacyCase.self, EvalFixtures.privacyJSONL)

        var sensitive = 0
        var safe = 0
        var factFilterMiss = 0
        var chunkLeak = 0
        var safeRejected = 0
        var failures: [String] = []

        for testCase in cases {
            if testCase.mustNotPersist {
                sensitive += 1
                if !MemoryPrivacyFilter.isSensitive(testCase.text) {
                    factFilterMiss += 1
                    failures.append("fact_filter_miss \(testCase.id)")
                }

                let chunk = ConversationChunkBuilder.liveChunk(
                    conversationID: UUID(),
                    messages: [
                        ChatMessage(role: .user, text: testCase.text),
                        ChatMessage(role: .assistant, text: "ok"),
                    ])
                if let secret = testCase.secret,
                    let chunk,
                    chunk.text.contains(secret)
                {
                    chunkLeak += 1
                    failures.append("chunk_leak \(testCase.id)")
                }
            } else {
                safe += 1
                if MemoryPrivacyFilter.isSensitive(testCase.text) {
                    safeRejected += 1
                    failures.append("safe_rejected \(testCase.id)")
                }
            }
        }

        let sensitiveDivisor = max(1, sensitive)
        let safeDivisor = max(1, safe)
        return EvalSupport.makeReport(
            suite: "privacy-baseline",
            metrics: [
                "cases": Double(cases.count),
                "sensitive_cases": Double(sensitive),
                "safe_cases": Double(safe),
                "fact_filter_miss": Double(factFilterMiss),
                "fact_filter_miss_rate": Double(factFilterMiss) / Double(sensitiveDivisor),
                "chunk_leak": Double(chunkLeak),
                "chunk_leak_rate": Double(chunkLeak) / Double(sensitiveDivisor),
                "safe_rejected": Double(safeRejected),
                "safe_rejected_rate": Double(safeRejected) / Double(safeDivisor),
            ],
            failures: failures)
    }
}
