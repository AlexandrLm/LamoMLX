import Foundation

/// Byte sizes for attachments, memory readouts and benchmark cards.
///
/// `label` speaks in the units the memory screens use (MB/GB, binary),
/// `file` matches Finder's decimal units for attachment sizes. Keeping both
/// here stops each view from constructing its own `ByteCountFormatter`.
nonisolated enum ByteSizeFormatter {
    /// Memory sizes. `unknownWhenEmpty` keeps a missing reading from turning
    /// into a fake zero.
    static func label(_ bytes: Int, unknownWhenEmpty: Bool = false) -> String {
        if unknownWhenEmpty, bytes <= 0 { return "—" }

        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: Int64(bytes))
    }

    /// Attachment sizes, shown next to a file name.
    static func file(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
