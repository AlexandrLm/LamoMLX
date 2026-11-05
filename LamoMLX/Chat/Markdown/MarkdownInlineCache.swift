import SwiftUI

@MainActor
enum MarkdownInlineCache {
    private static var values: [String: AttributedString] = [:]
    private static var order: [String] = []

    /// Inline parsing is pure for a given text and code size; during streaming
    /// the same completed blocks are rebuilt many times.
    static func attributed(_ source: String, codeSize: CGFloat?) -> AttributedString {
        let key = "\(codeSize ?? -1)|\(source)"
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
