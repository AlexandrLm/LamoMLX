import Foundation

/// Reciprocal rank fusion. `k` dampens the contribution of low ranks; a
/// candidate missing from one list simply gets no points from it.
nonisolated enum RankFusion {
    static let defaultK = 60

    static func fuse<ID: Hashable>(_ rankings: [[ID]], k: Int = defaultK) -> [ID: Double] {
        var scores: [ID: Double] = [:]
        for ranking in rankings {
            for (index, id) in ranking.enumerated() {
                scores[id, default: 0] += 1 / Double(k + index + 1)
            }
        }
        return scores
    }
}
