import Foundation

struct BenchmarkCase: Identifiable, Sendable {
    let id: String
    let title: String
    let prompt: String
    let expected: String
}

struct BenchmarkResult: Identifiable, Sendable {
    let id: UUID
    let model: ModelVariant
    let score: Int
    let caseCount: Int
    let tokensPerSecond: Double
    let timeToFirstToken: Double
    let loadSeconds: Double
    let memoryBytes: Int
    let error: String?

    init(
        model: ModelVariant,
        score: Int,
        caseCount: Int,
        tokensPerSecond: Double,
        timeToFirstToken: Double,
        loadSeconds: Double,
        memoryBytes: Int,
        error: String?
    ) {
        self.id = UUID()
        self.model = model
        self.score = score
        self.caseCount = caseCount
        self.tokensPerSecond = tokensPerSecond
        self.timeToFirstToken = timeToFirstToken
        self.loadSeconds = loadSeconds
        self.memoryBytes = memoryBytes
        self.error = error
    }
}
