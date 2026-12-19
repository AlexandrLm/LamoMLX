import Foundation

/// Serializable vector layout: Float32 little-endian, `dim * 4` bytes.
nonisolated enum VectorCodec {
    static func encode(_ vector: [Float]) -> Data {
        #if _endian(little)
            return vector.withUnsafeBytes { Data($0) }
        #else
            let words = vector.map { $0.bitPattern.littleEndian }
            return words.withUnsafeBytes { Data($0) }
        #endif
    }

    static func decode(_ data: Data, dim: Int) -> [Float]? {
        guard dim > 0, data.count.isMultiple(of: 4), data.count / 4 == dim else { return nil }
        #if _endian(little)
            return Array(unsafeUninitializedCapacity: dim) { buffer, initializedCount in
                // A byte copy also works for BLOBs with unaligned storage.
                initializedCount = data.copyBytes(to: buffer) / 4
            }
        #else
            return data.withUnsafeBytes { raw -> [Float] in
                (0..<dim).map { index in
                    let bits = raw.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)
                    return Float(bitPattern: UInt32(littleEndian: bits))
                }
            }
        #endif
    }

    static func normalized(_ vector: [Float]) -> [Float]? {
        var sum: Double = 0
        for value in vector {
            guard value.isFinite else { return nil }
            sum += Double(value) * Double(value)
        }
        let length = sqrt(sum)
        guard length > 0, length.isFinite else { return nil }
        let scale = Float(1 / length)
        return vector.map { $0 * scale }
    }

    /// Mean of a set of vectors in one space. Contextual embeddings are
    /// strongly anisotropic, so retrieval subtracts this centroid before
    /// comparing them.
    static func centroid(_ vectors: [[Float]]) -> [Float]? {
        guard let first = vectors.first, !first.isEmpty else { return nil }
        var sum = [Double](repeating: 0, count: first.count)
        var count = 0
        for vector in vectors where vector.count == first.count {
            for index in vector.indices {
                sum[index] += Double(vector[index])
            }
            count += 1
        }
        guard count > 0 else { return nil }
        return sum.map { Float($0 / Double(count)) }
    }

    /// Removes the shared direction and normalizes again, which makes a fixed
    /// cosine floor meaningful for NaturalLanguage vectors.
    static func centered(_ vector: [Float], centroid: [Float]) -> [Float]? {
        guard vector.count == centroid.count else { return nil }
        return normalized(zip(vector, centroid).map { $0 - $1 })
    }

    static func cosine(_ lhs: [Float], _ rhs: [Float]) -> Float {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return 0 }
        var dot: Float = 0
        var left: Float = 0
        var right: Float = 0
        for index in lhs.indices {
            dot += lhs[index] * rhs[index]
            left += lhs[index] * lhs[index]
            right += rhs[index] * rhs[index]
        }
        let denominator = sqrt(left) * sqrt(right)
        guard denominator > 0, denominator.isFinite else { return 0 }
        return dot / denominator
    }
}

/// Stable, non-cryptographic hash of the exact text a vector was built from.
/// FNV-1a is enough here: the hash only needs to detect local text changes, not
/// resist an attacker.
nonisolated enum ContentHash {
    static func hash(_ text: String) -> String {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            value ^= UInt64(byte)
            value &*= 0x0000_0100_0000_01b3
        }
        return String(value, radix: 16)
    }
}
