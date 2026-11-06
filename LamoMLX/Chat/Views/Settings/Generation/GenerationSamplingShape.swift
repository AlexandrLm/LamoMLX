import Foundation
import CoreGraphics

/// A schematic distribution of the next-token candidates. Temperature changes
/// how flat the bars are, while top-k and top-p decide how much of the tail
/// survives. It is illustrative, not a readout from the loaded model.
struct SamplingDistribution {
    struct Bar: Identifiable {
        let id: Int
        let fraction: CGFloat
        let isRetained: Bool
    }

    let bars: [Bar]
    let retainedCount: Int
    let candidateCount: Int
    let title: String

    init(temperature: Float, topP: Float, topK: Int) {
        let count = 24
        let temp = max(Double(temperature), 0.1)
        let weights = (0..<count).map { index in
            exp(-Double(index) * 0.22 / temp)
        }
        let total = weights.reduce(0, +)
        let probabilities = weights.map { $0 / total }

        let kLimit = topK > 0 ? min(topK, count) : count
        var cumulative = 0.0
        var nucleusLimit = kLimit
        for index in 0..<kLimit {
            cumulative += probabilities[index]
            if cumulative >= Double(topP) {
                nucleusLimit = index + 1
                break
            }
        }

        let retained = max(1, min(kLimit, nucleusLimit))
        let maxProbability = probabilities.max() ?? 1

        self.bars = probabilities.enumerated().map { index, probability in
            Bar(
                id: index,
                fraction: CGFloat(probability / maxProbability),
                isRetained: index < retained
            )
        }
        self.retainedCount = retained
        self.candidateCount = count

        if temperature < 0.35 {
            self.title = String(localized: "Почти без случайности")
        } else if temperature < 0.8 {
            self.title = String(localized: "Умеренная свобода")
        } else if temperature < 1.3 {
            self.title = String(localized: "Свободный выбор")
        } else {
            self.title = String(localized: "Максимальная свобода")
        }
    }
}
