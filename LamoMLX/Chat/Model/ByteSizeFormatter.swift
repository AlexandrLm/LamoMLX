import Foundation

/// Byte sizes for attachments, memory readouts and benchmark cards.
///
/// `label` speaks in the units the memory screens use (binary MB/GB and below),
/// `file` matches Finder's decimal units for attachment sizes. Keeping both here
/// stops each view from constructing its own formatter, and it is the only
/// implementation metrics screens build on.
nonisolated enum ByteSizeFormatter {
    /// Memory sizes. `unknownWhenEmpty` keeps a missing reading from turning
    /// into a fake zero.
    static func label(
        _ bytes: Int,
        unknownWhenEmpty: Bool = false,
        locale: Locale = .current
    ) -> String {
        if unknownWhenEmpty, bytes <= 0 { return "—" }

        return Int64(max(0, bytes)).formatted(
            .byteCount(style: .memory).locale(locale)
        )
    }

    /// Attachment sizes, shown next to a file name.
    static func file(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
