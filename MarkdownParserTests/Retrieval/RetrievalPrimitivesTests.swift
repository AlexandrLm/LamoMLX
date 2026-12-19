import Foundation
import Testing

@testable import LamoMLX

struct RetrievalPrimitivesTests {
    @Test func vectorCodecRoundTripsFloat32() throws {
        let vector: [Float] = [0.25, -1.5, 3, 0]
        let data = VectorCodec.encode(vector)
        #expect(data.count == vector.count * 4)
        #expect(VectorCodec.decode(data, dim: vector.count) == vector)
        #expect(VectorCodec.decode(data, dim: 3) == nil)
    }

    @Test func normalizationRejectsZeroAndNonFiniteVectors() throws {
        let unit = try #require(VectorCodec.normalized([3, 4]))
        #expect(abs(unit[0] - 0.6) < 0.0001)
        #expect(abs(unit[1] - 0.8) < 0.0001)
        #expect(VectorCodec.normalized([0, 0]) == nil)
        #expect(VectorCodec.normalized([.nan, 1]) == nil)
        #expect(VectorCodec.cosine([1, 0], [0, 1]) == 0)
        #expect(VectorCodec.cosine([1, 0], [1]) == 0)
    }

    @Test func contentHashIsStableAndSensitive() {
        #expect(ContentHash.hash("текст") == ContentHash.hash("текст"))
        #expect(ContentHash.hash("текст") != ContentHash.hash("текст."))
    }

    @Test func rankFusionRewardsAgreementBetweenLists() {
        let scores = RankFusion.fuse([["a", "b", "c"], ["b", "d"]])
        let ranked = scores.sorted { $0.value > $1.value }.map(\.key)
        #expect(ranked.first == "b")
        #expect(scores["d"] != nil)
        #expect(scores["missing"] == nil)
    }

    @Test func coverageCountsStemsAndIgnoresStopwords() {
        let query = TextTokens.informativeStems("Как работает квантизация весов?")
        #expect(query == TextTokens.informativeStems("работает квантизация весов"))
        #expect(TextTokens.coverage(of: query, in: "Квантизацию весов делают до 4 бит") > 0.6)
        #expect(TextTokens.coverage(of: query, in: "Погода в Москве") == 0)
        #expect(TextTokens.coverage(of: [], in: "что угодно") == 0)
    }
}
