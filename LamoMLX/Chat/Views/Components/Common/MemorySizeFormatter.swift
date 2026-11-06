import Foundation

/// Memory sizes in the units used by the settings and benchmark screens.
/// `unknownWhenEmpty` keeps a missing reading from turning into a fake zero.
enum MemorySizeFormatter {
    static func label(_ bytes: Int, unknownWhenEmpty: Bool = false) -> String {
        if unknownWhenEmpty, bytes <= 0 { return "—" }

        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: Int64(bytes))
    }
}
