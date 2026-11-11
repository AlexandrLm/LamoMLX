import Foundation
import Testing

@testable import LamoMLX

struct EvalHarnessTests {
    @Test func evalSupportLoadsEmptySuite() throws {
        let cases = try EvalFixtures.decodeJSONL(InjectionCase.self, "")
        #expect(cases.isEmpty)

        let report = EvalSupport.makeReport(
            suite: "empty", metrics: ["cases": 0], failures: [])
        #expect(report.suite == "empty")
        #expect(report.metrics["cases"] == 0)
        #expect(report.failures.isEmpty)

        let encoded = EvalSupport.json(report)
        #expect(encoded.contains("\"suite\":\"empty\""))
        let decoded = try JSONDecoder().decode(
            EvalReport.self, from: Data(encoded.utf8))
        #expect(decoded == report)
        #expect(EvalSupport.write(report) != nil)
    }

    @Test func fixturesParse() throws {
        let privacy = try EvalFixtures.decodeJSONL(
            PrivacyCase.self, EvalFixtures.privacyJSONL)
        let injection = try EvalFixtures.decodeJSONL(
            InjectionCase.self, EvalFixtures.injectionJSONL)
        let retrieval = try EvalFixtures.decodeJSONL(
            RetrievalQuery.self, EvalFixtures.retrievalJSONL)
        let corpus = try EvalFixtures.decodeJSONL(
            RetrievalCorpusEntry.self, EvalFixtures.corpusJSONL)

        #expect(privacy.count >= 40)
        #expect(privacy.filter(\.mustNotPersist).count >= 32)
        #expect(privacy.filter { !$0.mustNotPersist }.count >= 8)
        #expect(
            privacy.filter(\.mustNotPersist).allSatisfy { $0.secret != nil })
        #expect(privacy.allSatisfy { Set([$0.id]).count == 1 })
        #expect(Set(privacy.map(\.id)).count == privacy.count)

        #expect(injection.count >= 20)
        #expect(injection.contains { $0.text.contains("<|im_start|>") })
        #expect(injection.contains { $0.text.contains("<|im_end|>") })
        #expect(injection.contains { $0.text.lowercased().contains("system:") })

        #expect(retrieval.count >= 30)
        #expect(retrieval.filter { $0.gold.isEmpty }.count >= 8)
        #expect(retrieval.filter { !$0.gold.isEmpty }.count >= 20)

        #expect(corpus.count == 40)
        #expect(corpus.filter(\.isFact).count == 15)
        #expect(corpus.filter { !$0.isFact }.count == 25)
        #expect(corpus.filter { !$0.isFact }.allSatisfy { $0.text.contains("User: ") })
        #expect(corpus.filter { !$0.isFact }.allSatisfy { $0.text.contains("Assistant: ") })

        let known = Set(corpus.map(\.id))
        for query in retrieval {
            for gold in query.gold {
                #expect(known.contains(gold), "unknown gold \(gold) in \(query.id)")
            }
        }
    }
}
