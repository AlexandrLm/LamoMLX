import Accelerate
import Foundation

/// Brute-force cosine search over chunk vectors, kept in memory per source and
/// space. 10K chunks × 512 floats is 20 MB and one matrix-vector product, so
/// an approximate index would only add error.
actor NotebookVectorIndex {
    private struct Key: Hashable {
        let sourceID: UUID
        let spaceID: Int64
        let ownerKind: String
    }

    private struct Matrix {
        let ownerIDs: [String]
        /// Row-major, `ownerIDs.count × dim`, unit-length rows.
        let values: [Float]
        let dim: Int
    }

    private let database: NotebookDatabase
    private var cache: [Key: Matrix] = [:]

    init(database: NotebookDatabase) {
        self.database = database
    }

    func invalidate(sourceID: UUID) {
        cache = cache.filter { $0.key.sourceID != sourceID }
    }

    func invalidateAll() {
        cache.removeAll()
    }

    /// Top `limit` owners by cosine similarity across the given sources.
    func search(
        query: [Float],
        sourceIDs: [UUID],
        spaceID: Int64,
        dim: Int,
        ownerKind: String = "chunk",
        limit: Int
    ) throws -> [(ownerID: String, score: Float)] {
        guard query.count == dim, limit > 0 else { return [] }
        var hits: [(ownerID: String, score: Float)] = []
        for sourceID in sourceIDs {
            let matrix = try loadMatrix(
                Key(sourceID: sourceID, spaceID: spaceID, ownerKind: ownerKind), dim: dim)
            guard !matrix.ownerIDs.isEmpty else { continue }
            let rows = matrix.ownerIDs.count
            var scores = [Float](repeating: 0, count: rows)
            matrix.values.withUnsafeBufferPointer { a in
                query.withUnsafeBufferPointer { x in
                    scores.withUnsafeMutableBufferPointer { y in
                        vDSP_mmul(
                            a.baseAddress!, 1, x.baseAddress!, 1, y.baseAddress!, 1,
                            vDSP_Length(rows), 1, vDSP_Length(dim))
                    }
                }
            }
            for (index, score) in scores.enumerated() {
                hits.append((matrix.ownerIDs[index], score))
            }
        }
        hits.sort { $0.score > $1.score }
        return Array(hits.prefix(limit))
    }

    /// Vectors of specific owners, for MMR-style diversity and verification.
    func vectors(
        ownerIDs: Set<String>, sourceIDs: [UUID], spaceID: Int64, dim: Int,
        ownerKind: String = "chunk"
    ) throws -> [String: [Float]] {
        var result: [String: [Float]] = [:]
        for sourceID in sourceIDs {
            let matrix = try loadMatrix(
                Key(sourceID: sourceID, spaceID: spaceID, ownerKind: ownerKind), dim: dim)
            for (index, owner) in matrix.ownerIDs.enumerated() where ownerIDs.contains(owner) {
                let start = index * dim
                result[owner] = Array(matrix.values[start..<(start + dim)])
            }
        }
        return result
    }

    private func loadMatrix(_ key: Key, dim: Int) throws -> Matrix {
        if let cached = cache[key], cached.dim == dim { return cached }
        let rows = try database.fetchVectors(
            sourceIDs: [key.sourceID], spaceID: key.spaceID, ownerKind: key.ownerKind, dim: dim)
        var ids: [String] = []
        var values: [Float] = []
        ids.reserveCapacity(rows.count)
        values.reserveCapacity(rows.count * dim)
        for row in rows {
            guard let unit = VectorCodec.normalized(row.vector) else { continue }
            ids.append(row.ownerID)
            values.append(contentsOf: unit)
        }
        let matrix = Matrix(ownerIDs: ids, values: values, dim: dim)
        cache[key] = matrix
        return matrix
    }
}
