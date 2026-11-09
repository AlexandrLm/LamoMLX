import Foundation

/// Stable, non-cryptographic hash of the exact text a vector was built from.
/// FNV-1a is enough here: the hash only needs to detect local text changes, not
/// resist an attacker. Keeping it independent of CryptoKit avoids pulling a
/// dependency into the storage layer.
nonisolated enum MemoryContentHash {
    static func hash(_ text: String) -> String {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            value ^= UInt64(byte)
            value &*= 0x0000_0100_0000_01b3
        }
        return String(value, radix: 16)
    }
}
