import SwiftUI

@MainActor
enum MarkdownInlineCache {
    /// A structured key keeps the source string shared instead of copying it
    /// into a fresh interpolated key on every lookup. During streaming this
    /// runs for every visible paragraph on every flush.
    private struct Key: Hashable {
        let codeSize: CGFloat?
        let source: String
    }

    private static var values: [Key: AttributedString] = [:]
    private static var order: [Key] = []

    /// Inline parsing is pure for a given text and code size; during streaming
    /// the same completed blocks are rebuilt many times.
    static func attributed(_ source: String, codeSize: CGFloat?) -> AttributedString {
        let key = Key(codeSize: codeSize, source: source)
        if let cached = values[key] { return cached }

        let value = MarkdownInline.attributed(source, codeSize: codeSize)
        values[key] = value
        order.append(key)
        if order.count > 400 {
            for oldKey in order.prefix(200) {
                values[oldKey] = nil
            }
            order.removeFirst(200)
        }
        return value
    }
}
