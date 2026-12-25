import Foundation

/// Byte sizes. Everything on a disk or in a download is counted the way iOS
/// Settings and Finder count it, in decimal units (`file`); memory is counted in
/// binary units (`label`). A model has one size on every screen because of this.
nonisolated enum ByteSizeFormatter {
    /// Memory sizes. `unknownWhenEmpty` keeps a missing reading from turning
    /// into a fake zero.
    static func label(
        _ bytes: Int,
        unknownWhenEmpty: Bool = false,
        locale: Locale = .interface
    ) -> String {
        if unknownWhenEmpty, bytes <= 0 { return "—" }

        return format(bytes, style: .memory, locale: locale)
    }

    /// Files, downloads and free space.
    static func file(_ bytes: Int, locale: Locale = .interface) -> String {
        format(bytes, style: .file, locale: locale)
    }

    /// A size known before the download.
    static func approximate(_ bytes: Int, locale: Locale = .interface) -> String {
        "≈\u{00A0}" + file(bytes, locale: locale)
    }

    /// The number and its unit stay on one line.
    private static func format(
        _ bytes: Int, style: ByteCountFormatStyle.Style, locale: Locale
    ) -> String {
        Int64(max(0, bytes)).formatted(.byteCount(style: style).locale(locale))
            .replacingOccurrences(of: " ", with: "\u{00A0}")
    }
}
